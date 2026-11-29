// ignore_for_file: avoid_print -- progress output is the point of this recording
// Records what a real robot advertises (rosapi topics, action servers, nodes, services, distribution) into
// test/fixtures/robots/<NAME>.json. test/robot_support_test.dart then checks, without a robot, what the app
// decides from it: a new ROS distribution gets its own recording and its own expectations.
//
// With the TurtleBot3 + Nav2 simulation running (scripts/dev-env/sim_live_test.sh starts it):
//   flutter test tool/record_robot_support_test.dart --dart-define=NAME=tb3_nav2_jazzy [--dart-define=HOST=..]
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_support.dart';
import 'package:ros_tester/ros_connection.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');
const name = String.fromEnvironment('NAME');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('record the robot\'s discovery snapshot', () async {
    expect(name, isNotEmpty, reason: 'pass --dart-define=NAME=<robot>_<distro>');
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final caps = await RobotCapabilities.discover(c);
    expect(caps.topics, isNotNull, reason: 'rosapi did not answer');
    final sorted = [
      for (var i = 0; i < caps.topicNames.length; i++) (caps.topicNames[i], '${(caps.topics!['types'] as List)[i]}'),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final snapshot = {
      'distro': caps.distro,
      'topics': [for (final t in sorted) t.$1],
      'types': [for (final t in sorted) t.$2],
      'actionServers': [...caps.actionServers]..sort(),
      'nodes': [...caps.nodes]..sort(),
      'services': [...caps.services]..sort(),
    };
    final file = File('test/fixtures/robots/$name.json');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(snapshot)}\n');
    print('wrote ${file.path}: ${sorted.length} topics, ${caps.actionServers.length} actions, '
        '${caps.services.length} services, distro ${caps.distro}');
    print(const JsonEncoder.withIndent('  ').convert(RobotSupport.from(caps).toJson()));
  });
}
