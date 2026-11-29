import 'dart:async';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../app_language.dart';
import '../mjpeg.dart';
import '../robot_profile.dart';
import '../ros_connection.dart';
import '../ros_image.dart';

/// The driving screen's picture: a ROS image topic (on its own connection, so frames never hold up
/// commands), an RTSP stream (libmpv) or MJPEG over HTTP (web_video_server). Listeners hear about every
/// new frame and change of state. Driving never depends on it.
class CameraFeed extends ChangeNotifier {
  CameraFeed({required this.connectionFactory, required this.ip, required this.port});

  /// Opens the image topic's own connection.
  final RosConnection Function(String, String) connectionFactory;
  final String ip, port;

  /// The latest decoded frame (ROS topic or MJPEG); null before the first one.
  ui.Image? image;
  /// Why there is no picture, when something said so.
  String? error;
  /// No picture arrived for a while after connecting.
  bool slow = false;
  /// Shown over the picture, e.g. that a raw stream was slowed down to what the link can carry.
  String? note;
  /// The RTSP video while that is the source.
  VideoController? rtspVideo;

  RosConnection? _imageChannel;
  StreamSubscription<Map<String, dynamic>>? _imageSubscription;
  bool _decoding = false;
  bool _rawRateChecked = false;
  int _generation = 0;
  MjpegStream? _mjpeg;
  Player? _rtspPlayer;
  final _rtspSubscriptions = <StreamSubscription<dynamic>>[];
  Timer? _slowTimer;
  bool _disposed = false;

  bool _current(int generation) => !_disposed && generation == _generation;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// Shows [decoded] as the new frame (the previous one is released after the next frame is drawn).
  void _show(ui.Image decoded, int generation) {
    _decoding = false;
    if (!_current(generation)) {
      decoded.dispose();
      return;
    }
    final previous = image;
    image = decoded;
    error = null;
    _changed();
    WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
  }

  void _fail(String message, int generation) {
    if (!_current(generation)) return;
    error = message;
    _changed();
  }

  /// Connects to [p]'s camera, closing whatever was shown before.
  void connect(RobotProfile p) {
    final generation = ++_generation;
    slow = false;
    _slowTimer?.cancel();
    if (p.cameraSource != CameraSource.none) {
      _slowTimer = Timer(const Duration(seconds: 8), () {
        if (_current(generation) && image == null) {
          slow = true;
          _changed();
        }
      });
    }
    _close();
    final previousImage = image;
    image = null;
    error = null;
    WidgetsBinding.instance.addPostFrameCallback((_) => previousImage?.dispose());
    if (p.cameraSource == CameraSource.rtsp && p.rtspUrl.isNotEmpty) {
      _openRtsp(p.rtspUrl, generation);
    } else if (p.cameraSource == CameraSource.mjpeg && p.mjpegUrl.isNotEmpty) {
      _openMjpeg(p.mjpegUrl, generation);
    } else if (p.cameraSource == CameraSource.rosImage) {
      _subscribeImage(p.cameraTopic, generation);
    }
    _changed();
  }

  /// RTSP over TCP (robust through Wi-Fi/NAT) with mpv's low-latency profile; errors go to [error].
  void _openRtsp(String url, int generation) {
    final player = Player();
    _rtspPlayer = player;
    // Android: decode with MediaCodec straight into the video surface (no mpv OpenGL context; that
    // context could not be created on the emulator, and MediaCodec also saves battery on phones).
    rtspVideo = VideoController(player, configuration: const VideoControllerConfiguration(
        vo: 'mediacodec_embed', hwdec: 'mediacodec'));
    final native = player.platform;
    if (native is NativePlayer) {
      // Low latency without mpv's "low-latency" profile: that profile skips stream probing, so the
      // decoder is configured as 0x0 and Android's MediaCodec refuses it (black video).
      for (final (key, value) in [('rtsp-transport', 'tcp'), ('cache', 'no'), ('demuxer-lavf-o', 'fflags=+nobuffer'),
          ('video-latency-hacks', 'yes')]) {
        // Called dynamically: the web build's NativePlayer stub has no setProperty (and is never used there).
        unawaited(((native as dynamic).setProperty(key, value) as Future<void>).catchError((Object _) {}));
      }
    }
    _rtspSubscriptions
      // mpv also reports harmless messages (e.g. "Cannot seek in this stream") as errors: only surface
      // them while no picture has arrived yet.
      ..add(player.stream.error.listen((e) {
        if ((player.state.width ?? 0) == 0) _fail('RTSP: $e', generation);
      }))
      ..add(player.stream.width.listen((w) {
        if (_current(generation) && (w ?? 0) > 0) {
          error = null;
          _changed();
        }
      }));
    unawaited(player.open(Media(url)).catchError((Object e) => _fail('RTSP: $e', generation)));
  }

  /// MJPEG over HTTP (web_video_server): frames are decoded like CompressedImage; a frame that arrives
  /// while the previous one is still decoding is dropped, so latency never builds up.
  void _openMjpeg(String url, int generation) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      error = appStrings.cameraBadMjpegUrl(url);
      return;
    }
    _mjpeg = MjpegStream(uri, onFrame: (jpeg) {
      if (!_current(generation) || _decoding) return;
      _decoding = true;
      decodeCompressedImage({'format': 'jpeg', 'data': jpeg}).then((decoded) => _show(decoded, generation),
          onError: (Object e) { _decoding = false; });
    }, onError: (e) => _fail(appStrings.cameraRetrying('MJPEG: $e'), generation))..start();
  }

  Future<void> _subscribeImage(String topic, int generation) async {
    try {
      final client = connectionFactory(ip, port);
      _imageChannel = client;
      _imageSubscription = client.messages.listen((event) {
        if (_current(generation) && event['level'] == 'error') {
          _fail('${event['msg']}', generation);
          return;
        }
        if (!_current(generation) || _decoding || event['topic'] != topic) return;
        final msg = event['msg'];
        if (msg is! Map) return;
        if (!_rawRateChecked) {
          _rawRateChecked = true;
          if (!isCompressedImage(msg)) _limitRawRate(client, topic, msg);
        }
        try {
          _decoding = true; // drop frames that arrive while one is still decoding
          if (isCompressedImage(msg)) {
            // sensor_msgs/CompressedImage (JPEG/PNG): ~30x less bandwidth than raw over rosbridge.
            decodeCompressedImage(msg).then((decoded) => _show(decoded, generation), onError: (Object e) {
              _decoding = false;
              _fail('$e', generation);
            });
          } else {
            final frame = decodeRosImage(msg);
            ui.decodeImageFromPixels(frame.pixels, frame.width, frame.height, ui.PixelFormat.rgba8888,
                (decoded) => _show(decoded, generation));
          }
        } catch (e) {
          _decoding = false;
          _fail('$e', generation);
        }
      }, onDone: () {
        if (_current(generation)) {
          error = client.lastError;
          _changed();
        }
      });
      await client.ready;
      if (!_current(generation)) {
        client.close();
        return;
      }
      _rawRateChecked = false;
      note = null;
      _changed();
      client.send({'op': 'subscribe', 'id': _subscriptionId, 'topic': topic, 'throttle_rate': 100, 'queue_length': 1});
    } catch (e) {
      _fail('$e', generation);
    }
  }

  static const _subscriptionId = 'mobile_ros_camera';
  /// What rosbridge's JSON can carry to a phone without frames queueing up (base64 text per second).
  static const _rawBudgetBytesPerSecond = 1500000;

  /// Uncompressed images are large in rosbridge's JSON (640x480 RGB is ~1.2 MB per frame as base64). If
  /// the phone cannot parse them as fast as they arrive, rosbridge queues them and the picture falls
  /// further and further behind the robot. Sizing the throttle from the first frame keeps it live.
  void _limitRawRate(RosConnection client, String topic, Map msg) {
    final data = msg['data'];
    final bytes = data is String ? data.length : data is List ? data.length : 0;
    final interval = (bytes * 1000 / _rawBudgetBytesPerSecond).round().clamp(100, 2000);
    if (interval <= 100) return;
    try {
      client.send({'op': 'unsubscribe', 'id': _subscriptionId, 'topic': topic});
      client.send({'op': 'subscribe', 'id': _subscriptionId, 'topic': topic, 'throttle_rate': interval, 'queue_length': 1});
    } catch (_) {}
    note = appStrings.uncompressedCamera((1000 / interval).toStringAsFixed(1));
    _changed();
  }

  void _close() {
    _imageSubscription?.cancel();
    _imageSubscription = null;
    _imageChannel?.close();
    _imageChannel = null;
    for (final s in _rtspSubscriptions) {
      s.cancel();
    }
    _rtspSubscriptions.clear();
    final player = _rtspPlayer;
    _rtspPlayer = null;
    rtspVideo = null;
    if (player != null) unawaited(player.dispose().catchError((Object _) {}));
    _mjpeg?.stop();
    _mjpeg = null;
  }

  @override
  void dispose() {
    _disposed = true;
    ++_generation;
    _slowTimer?.cancel();
    image?.dispose();
    _close();
    super.dispose();
  }
}
