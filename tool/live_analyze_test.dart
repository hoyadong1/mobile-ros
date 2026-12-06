// ignore_for_file: avoid_print -- progress output is the point of this manual check
// "Why did it fail?" with a real model: a TurtleBot3 + Nav2 simulation is sent somewhere it cannot reach
// (outside the map), the trip fails, and the online assistant is asked to look into it. It must call
// analyze_problems (logs, navigation lines, health reports, the recorder's events) and answer from them.
//   python tool/agent_proxy.py --provider gemini --key-file <key file> --host 127.0.0.1 --port 8787 --token t1
//   DISTRO=jazzy DEFINES="--dart-define=PROXY_TOKEN=t1" bash scripts/dev-env/sim_live_test.sh tool/live_analyze_test.dart
// The wording is the model's; the checks are that it looked and that it talks about the failed trip.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ros_tester/agent/agent.dart';
import 'package:ros_tester/agent/cloud_backend.dart';
import 'package:ros_tester/controllers/navigation_controller.dart';
import 'package:ros_tester/incident_recorder.dart';
import 'package:ros_tester/map_geometry.dart';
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

  test('live: after a failed trip, "why did it fail?" looks at the logs and explains', () async {
    // ignore: invalid_use_of_visible_for_testing_member -- a manual test run outside test/
    SharedPreferences.setMockInitialValues({});
    final connection = RosConnection(host, port);
    await connection.ready;
    final session = RobotSession(connection: connection, ip: host, port: port);
    addTearDown(() {
      session.dispose();
      connection.close();
    });
    // What the workspace does: the log and the recorder run from the start.
    final recorder = IncidentRecorder();
    session.recorder = recorder;
    session.robotLog.start();
    await session.prepare();
    session.nav.addListener(() {
      final n = session.nav;
      if (n.status != NavStatus.active) recorder.record(IncidentKind.nav, n.status.name);
    });

    // Somewhere it cannot go: far outside the TurtleBot3 world.
    recorder.record(IncidentKind.nav, 'goal sent to (25.0, 25.0)');
    final status = await session.nav.goTo(const Pose2D(25, 25, 0)).timeout(const Duration(seconds: 60),
        onTimeout: () => NavStatus.failed);
    print('trip: ${status.name}');
    expect(status, isNot(NavStatus.succeeded));
    await Future<void>.delayed(const Duration(seconds: 2)); // the last log lines

    final agent = RobotAgent.forSession(session, CloudBackend(endpoint: Uri.parse(proxy), token: token));
    final watch = Stopwatch()..start();
    final run = await agent.handle('방금 왜 이동에 실패했는지 로그 분석해줘');
    print('answered in ${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s');
    for (final e in agent.log.entries) {
      print('  ${e.kind.name}${e.ok == null ? '' : e.ok! ? ' ok' : ' FAILED'}: ${e.text}');
    }
    final looked = agent.log.entries.any((e) => e.text.contains('analyze_problems'));
    expect(looked, isTrue, reason: 'the model looked at the logs instead of guessing');
    expect(run.error, isNull);
    final answer = run.replies.join(' ');
    print('answer: $answer');
    expect(answer.length, greaterThan(30));
    expect(answer, matches(RegExp(r'경로|계획|목표|지도|도달|맵|밖|plan|goal|map|reach', caseSensitive: false)),
        reason: 'talks about the failed trip');
  }, timeout: const Timeout(Duration(minutes: 4)));
}
