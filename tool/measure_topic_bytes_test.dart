// ignore_for_file: avoid_print -- the measurement is the output
// How many bytes per second each topic costs over rosbridge, subscribed the way the app subscribes it.
// Remote access is metered, so this tells what a screen costs while it is open (or covered).
//   flutter test tool/measure_topic_bytes_test.dart [--dart-define=HOST=..] [--dart-define=SECONDS=10]
//       [--dart-define=TOPICS=/tf:0,/odom:100,/map:3000,/scan:200]   (topic:throttle_ms)
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/ros_connection.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');
const seconds = int.fromEnvironment('SECONDS', defaultValue: 10);
const topics = String.fromEnvironment('TOPICS', defaultValue: '/tf:0,/tf_static:0,/odom:100,/map:3000,/scan:200');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('bytes per second per topic', () async {
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final wanted = {for (final t in topics.split(',')) t.split(':')[0]: int.parse(t.split(':')[1])};
    final bytes = {for (final t in wanted.keys) t: 0}, count = {for (final t in wanted.keys) t: 0};
    c.messages.listen((e) {
      final t = e['topic'];
      if (e['op'] != 'publish' || !bytes.containsKey(t)) return;
      bytes[t] = bytes[t]! + utf8.encode(jsonEncode(e)).length;
      count[t] = count[t]! + 1;
    });
    for (final e in wanted.entries) {
      c.send({'op': 'subscribe', 'id': 'measure_${e.key}', 'topic': e.key, if (e.value > 0) 'throttle_rate': e.value});
    }
    await Future<void>.delayed(const Duration(seconds: seconds));
    var total = 0;
    for (final t in wanted.keys) {
      total += bytes[t]!;
      print('${t.padRight(28)} ${(count[t]! / seconds).toStringAsFixed(1).padLeft(6)} msg/s '
          '${(bytes[t]! / seconds / 1024).toStringAsFixed(1).padLeft(8)} KB/s');
    }
    final perSecond = total / seconds;
    print('total ${(perSecond / 1024).toStringAsFixed(1)} KB/s = ${(perSecond * 3600 / 1e6).toStringAsFixed(0)} MB per hour '
        '(remote counts x2.4: ${(perSecond * 3600 * 2.4 / 1e6).toStringAsFixed(0)} MB per hour)');
  });
}
