// ignore_for_file: avoid_print -- the measurement is the output
// What each topic costs on the wire over rosbridge, subscribed the way the app subscribes it: the given
// throttle, and PNG compression for grids (maps, costmaps) as RosBridgeConnection asks for them. One
// WebSocket per topic, counting the raw frames. Remote access is metered, so this tells what a screen
// costs while it is open.
//   flutter test tool/measure_topic_bytes_test.dart [--dart-define=HOST=..] [--dart-define=SECONDS=10]
//       [--dart-define=TOPICS=/tf:0,/odom:100,/map:3000,/scan:200]   (topic:throttle_ms)
import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/ros_connection.dart' show compressesWell;
import 'package:web_socket_channel/web_socket_channel.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');
const seconds = int.fromEnvironment('SECONDS', defaultValue: 10);
const topics = String.fromEnvironment('TOPICS', defaultValue: '/tf:0,/tf_static:0,/odom:100,/map:3000,/scan:200');
/// Ask for PNG compression on every topic (to see what it would save), not only on grids.
const pngAll = bool.fromEnvironment('PNG_ALL');

void main() {
  test('bytes per second per topic', timeout: const Timeout(Duration(seconds: seconds + 30)), () async {
    final wanted = {for (final t in topics.split(',')) t.split(':')[0]: int.parse(t.split(':')[1])};
    final bytes = <String, int>{}, count = <String, int>{}, compressed = <String, bool>{};
    final sockets = <WebSocketChannel>[], subs = <StreamSubscription<dynamic>>[];
    for (final e in wanted.entries) {
      final ws = WebSocketChannel.connect(Uri.parse('ws://$host:$port'));
      await ws.ready;
      sockets.add(ws);
      bytes[e.key] = 0;
      count[e.key] = 0;
      final message = {'op': 'subscribe', 'id': 'measure', 'topic': e.key, if (e.value > 0) 'throttle_rate': e.value};
      compressed[e.key] = pngAll || compressesWell(message);
      subs.add(ws.stream.listen((f) {
        bytes[e.key] = bytes[e.key]! + (f is String ? utf8.encode(f).length : (f as List).length);
        count[e.key] = count[e.key]! + 1;
      }));
      ws.sink.add(jsonEncode({...message, if (compressed[e.key]!) 'compression': 'png'}));
    }
    await Future<void>.delayed(const Duration(seconds: seconds));
    for (final s in subs) {
      await s.cancel();
    }
    for (final ws in sockets) {
      await ws.sink.close();
    }
    var total = 0;
    for (final t in wanted.keys) {
      total += bytes[t]!;
      print('${t.padRight(28)} ${(count[t]! / seconds).toStringAsFixed(1).padLeft(6)} msg/s '
          '${(bytes[t]! / seconds / 1024).toStringAsFixed(1).padLeft(8)} KB/s${compressed[t]! ? '  (png)' : ''}');
    }
    final perSecond = total / seconds;
    print('total ${(perSecond / 1024).toStringAsFixed(1)} KB/s = ${(perSecond * 3600 / 1e6).toStringAsFixed(0)} MB per hour '
        '(remote counts x2.4: ${(perSecond * 3600 * 2.4 / 1e6).toStringAsFixed(0)} MB per hour)');
  });
}
