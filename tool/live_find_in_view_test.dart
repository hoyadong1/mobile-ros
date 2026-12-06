// ignore_for_file: avoid_print -- progress output is the point of this manual check
// "What do you see / where is it?" with a real model: the online assistant asked about the TurtleBot3
// world's gray cylinders calls find_in_view, Gemini Robotics-ER points at each one in the picture, and the
// depth camera says how far and where on the map. Nothing moves.
//   python tool/agent_proxy.py --provider gemini --key-file <key file> --host 127.0.0.1 --port 8787 --token t1
//   DISTRO=humble WSL_DISTRO=Ubuntu-22.04 DEFINES="--dart-define=PROXY_TOKEN=t1" \
//     bash scripts/dev-env/sim_live_test.sh tool/live_find_in_view_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ros_tester/agent/agent.dart';
import 'package:ros_tester/agent/cloud_backend.dart';
import 'package:ros_tester/navigation_goal.dart' show RosVersion;
import 'package:ros_tester/robot_profile.dart';
import 'package:ros_tester/robot_session.dart';
import 'package:ros_tester/ros_connection.dart';

const host = String.fromEnvironment('ROBOT_HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('ROBOT_PORT', defaultValue: '9090');
const proxy = String.fromEnvironment('PROXY', defaultValue: 'http://127.0.0.1:8787/v1/plan');
const token = String.fromEnvironment('PROXY_TOKEN');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every HTTP request with 400; this test talks to the real proxy.
  HttpOverrides.global = null;

  test('live: "how many cylinders do you see?" points at each with Gemini Robotics-ER and measures them',
      timeout: const Timeout(Duration(minutes: 4)), () async {
    // ignore: invalid_use_of_visible_for_testing_member -- no plugin in a flutter test run
    SharedPreferences.setMockInitialValues({});
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final session = RobotSession(connection: c, ip: host, port: port);
    addTearDown(session.dispose);
    await session.prepare();
    session.drive.configure(session.drive.profile!.copyWith(cameraSource: CameraSource.rosImage,
        cameraTopic: '/intel_realsense_r200_depth/image_raw'), RosVersion.ros2);
    final cloud = CloudBackend(endpoint: Uri.parse(proxy), token: token);
    final agent = RobotAgent.forSession(session, cloud);
    addTearDown(agent.dispose);
    agent.tools!
      ..pointer = cloud.point
      ..pointerAll = cloud.pointAll;
    await agent.tools!.refresh(force: true);
    expect(agent.manifest().skill('find_in_view'), isNotNull);

    final watch = Stopwatch()..start();
    final run = await agent.handle('카메라에 회색 원기둥이 몇 개 보여? 각각 얼마나 떨어져 있어?');
    print('answered in ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s');
    for (final e in agent.log.entries) {
      print('  ${e.kind.name}${e.ok == null ? '' : e.ok! ? ' ok' : ' FAILED'}: ${e.text}');
    }
    for (final r in run.results) {
      print('result: ${r.ok} ${r.message} ${r.data}');
    }
    print('answer: ${run.replies.join(' ')}');
    final found = run.results.where((r) => r.data['count'] is int).toList();
    expect(found, isNotEmpty, reason: 'the model used find_in_view');
    expect(found.first.data['count'], greaterThan(0), reason: 'the cylinders are in front of the robot');
    final items = (found.first.data['items'] as List).cast<Map>();
    expect(items.any((i) => i['distance_m'] is double), isTrue, reason: 'the depth camera measured at least one');
    expect(run.replies.join(' '), isNotEmpty);
  });
}
