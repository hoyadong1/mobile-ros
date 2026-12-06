import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_language.dart';
import 'control/camera_feed.dart';
import 'robot_capabilities.dart';
import 'robot_profile.dart';
import 'ros_client.dart';
import 'ros_connection.dart';
import 'sensors.dart';

/// The cameras worth showing, the robot's chosen one first: compressed colour streams, and raw ones that have
/// no compressed twin; depth images are left out (they are not for people to look at).
List<String> cameraTopics(RobotCapabilities caps, {String? preferred}) {
  final compressed = caps.topicsOfType('sensor_msgs/CompressedImage');
  final raw = caps.topicsOfType('sensor_msgs/Image');
  bool depth(String t) => t.toLowerCase().contains('depth');
  final all = <String>{
    if (preferred != null && preferred.isNotEmpty) preferred,
    for (final t in compressed) if (!depth(t)) t,
    for (final t in raw) if (!depth(t) && !compressed.contains('$t/compressed')) t,
  };
  return all.toList();
}

/// At a glance while the robot drives itself (the map screen's corner): battery, speed, the nearest obstacle,
/// and a small camera picture. A tap makes the picture bigger; a sideways swipe goes to the next camera; it can
/// be closed down to a camera button. Only what this robot has is shown.
class MapGlance extends StatefulWidget {
  const MapGlance({super.key, required this.connection, required this.ip, required this.port,
    required this.connectionFactory, required this.capabilities, this.profile, this.namespace = ''});

  final RosConnection connection;
  final String ip, port;
  final RosConnection Function(String, String) connectionFactory;
  final Future<RobotCapabilities> Function() capabilities;
  /// The robot's driving profile: its chosen camera (topic, MJPEG or RTSP) comes first.
  final RobotProfile? profile;
  final String namespace;

  @override
  State<MapGlance> createState() => MapGlanceState();
}

class MapGlanceState extends State<MapGlance> {
  static const _openKey = 'map_camera_open';

  late final RosClient _ros = RosClient(widget.connection);
  final _subs = <StreamSubscription<Map<String, dynamic>>>[];
  late final CameraFeed _feed = CameraFeed(connectionFactory: widget.connectionFactory, ip: widget.ip, port: widget.port)
    ..addListener(_changed);

  String? battery, speed, nearest;
  bool batteryLow = false, obstacleClose = false;
  List<String> cameras = const [];
  int camera = 0;
  bool open = true, big = false;
  bool _disposed = false;

  void _changed() { if (mounted) setState(() {}); }

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      open = prefs.getBool(_openKey) ?? true;
    } catch (_) {}
    final RobotCapabilities caps;
    try {
      caps = await widget.capabilities();
    } catch (_) {
      return;
    }
    if (_disposed) return;
    final batteryTopic = caps.topicsOfType('sensor_msgs/BatteryState').firstOrNull;
    final odom = await caps.pick('nav_msgs/Odometry', 'odom');
    final scan = await caps.pick('sensor_msgs/LaserScan', 'scan');
    if (_disposed) return;
    if (batteryTopic != null) {
      _subs.add(_ros.subscribe(batteryTopic, throttleRate: 2000).listen((m) {
        final s = decodeSensor(SensorKind.battery, m);
        battery = s.headline;
        batteryLow = s.warning != null;
        _changed();
      }, onError: (_) {}));
    }
    if (odom != null) {
      _subs.add(_ros.subscribe(odom, throttleRate: 500).listen((m) {
        final v = ((m['twist'] as Map?)?['twist'] as Map?)?['linear'] as Map?;
        final x = (v?['x'] as num?)?.toDouble() ?? 0, y = (v?['y'] as num?)?.toDouble() ?? 0;
        speed = '${math.sqrt(x * x + y * y).toStringAsFixed(2)} m/s';
        _changed();
      }, onError: (_) {}));
    }
    if (scan != null) {
      _subs.add(_ros.subscribe(scan, throttleRate: 500).listen((m) {
        final lo = (m['range_min'] as num?)?.toDouble() ?? 0, hi = (m['range_max'] as num?)?.toDouble() ?? double.infinity;
        var best = double.infinity;
        for (final r in (m['ranges'] as List? ?? const [])) {
          if (r is num && r.isFinite && r > lo && r < hi && r < best) best = r.toDouble();
        }
        nearest = best.isFinite ? '${best.toStringAsFixed(2)} m' : null;
        obstacleClose = best < 0.4;
        _changed();
      }, onError: (_) {}));
    }
    final p = widget.profile;
    final preferred = p?.cameraSource == CameraSource.rosImage ? p!.cameraTopic : null;
    final found = cameraTopics(caps, preferred: preferred);
    // An MJPEG or RTSP camera set up for driving is the first one; then the robot's own image topics.
    final external = p != null && (p.cameraSource == CameraSource.mjpeg || p.cameraSource == CameraSource.rtsp);
    cameras = [if (external) '', ...found];
    if (cameras.isNotEmpty && open) _show();
    _changed();
  }

  void _show() {
    final p = widget.profile ?? RobotProfile.defaults(DriveType.differential);
    final t = cameras[camera];
    _feed.connect(t.isEmpty ? p : p.copyWith(cameraSource: CameraSource.rosImage, cameraTopic: t));
  }

  void _next(int step) {
    if (cameras.length < 2) return;
    setState(() => camera = (camera + step) % cameras.length);
    _show();
  }

  Future<void> _setOpen(bool value) async {
    setState(() => open = value);
    if (value) {
      _show();
    } else {
      _feed.connect((widget.profile ?? RobotProfile.defaults(DriveType.differential))
          .copyWith(cameraSource: CameraSource.none));
    }
    try {
      (await SharedPreferences.getInstance()).setBool(_openKey, value);
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      s.cancel();
    }
    _feed.removeListener(_changed);
    _feed.dispose();
    _ros.dispose();
    super.dispose();
  }

  Widget _chip(IconData icon, String value, {bool warn = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(12)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: warn ? const Color(0xFFFFB74D) : Colors.white70),
          const SizedBox(width: 4),
          Text(value, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
              color: warn ? const Color(0xFFFFB74D) : Colors.white)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final chips = [
      if (battery != null) Semantics(label: s.glanceBattery, child: _chip(Icons.battery_std, battery!, warn: batteryLow)),
      if (speed != null) Semantics(label: s.glanceSpeed, child: _chip(Icons.speed, speed!)),
      if (nearest != null) Semantics(label: s.glanceNearest, child: _chip(Icons.sensors, nearest!, warn: obstacleClose)),
    ];
    final wide = MediaQuery.sizeOf(context).shortestSide >= 600;
    final w = (big ? (wide ? 420.0 : 280.0) : (wide ? 220.0 : 150.0)), h = w * 9 / 16;
    final image = _feed.image;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (chips.isNotEmpty) Wrap(spacing: 6, runSpacing: 6, children: chips),
      if (cameras.isNotEmpty) ...[
        const SizedBox(height: 8),
        if (!open)
          Material(color: Colors.black.withValues(alpha: 0.6), shape: const CircleBorder(),
            child: IconButton(key: const Key('glance-camera-open'), tooltip: s.glanceShowCamera,
                icon: const Icon(Icons.videocam_outlined, color: Colors.white), onPressed: () => _setOpen(true)))
        else
          GestureDetector(
            key: const Key('glance-camera'),
            onTap: () => setState(() => big = !big),
            onHorizontalDragEnd: (d) => _next((d.primaryVelocity ?? 0) < 0 ? 1 : cameras.length - 1),
            child: AnimatedContainer(duration: const Duration(milliseconds: 160), width: w, height: h,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white24)),
              child: Stack(children: [
                Positioned.fill(child: image == null
                    ? const Center(child: SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white54)))
                    : RawImage(key: const Key('glance-camera-image'), image: image, fit: BoxFit.cover)),
                if (cameras.length > 1) Positioned(left: 0, right: 0, bottom: 4, child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [for (var i = 0; i < cameras.length; i++) Container(width: 6, height: 6,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(shape: BoxShape.circle,
                        color: i == camera ? Colors.white : Colors.white38))])),
                Positioned(top: 0, right: 0, child: IconButton(key: const Key('glance-camera-close'),
                  tooltip: s.glanceHideCamera, visualDensity: VisualDensity.compact, iconSize: 16,
                  style: IconButton.styleFrom(backgroundColor: Colors.black54),
                  icon: const Icon(Icons.close, color: Colors.white70), onPressed: () => _setOpen(false))),
              ]),
            ),
          ),
      ],
    ]);
  }
}
