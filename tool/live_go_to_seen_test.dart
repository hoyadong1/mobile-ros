// ignore_for_file: avoid_print -- progress output is the point of this manual check
// "Go to the <thing> you see": the robot's picture to Gemini Robotics-ER through the PC proxy, the point it
// finds placed on the map with the depth camera, and Nav2 drives there. Needs the proxy with a Gemini key:
//   python tool/agent_proxy.py --provider gemini --key-file <key file> --host 127.0.0.1 --port 8787 --token t1
//   DISTRO=humble WSL_DISTRO=Ubuntu-22.04 DEFINES="--dart-define=PROXY_TOKEN=t1" \
//     bash scripts/dev-env/sim_live_test.sh tool/live_go_to_seen_test.dart
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/agent/agent.dart';
import 'package:ros_tester/agent/cloud_backend.dart';
import 'package:ros_tester/agent/skill.dart';
import 'package:ros_tester/navigation_goal.dart' show RosVersion;
import 'package:ros_tester/robot_profile.dart';
import 'package:ros_tester/robot_session.dart';
import 'package:ros_tester/ros_connection.dart';
import 'package:shared_preferences/shared_preferences.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');
const proxy = String.fromEnvironment('PROXY', defaultValue: 'http://127.0.0.1:8787/v1/plan');
const token = String.fromEnvironment('PROXY_TOKEN');
const what = String.fromEnvironment('WHAT', defaultValue: 'the nearest gray cylinder');

class _Plan extends AgentBackend {
  @override
  String get name => 'test';
  bool _done = false;
  @override
  Future<AgentPlan> plan(AgentRequest request) async {
    if (_done) return const AgentPlan();
    _done = true;
    return const AgentPlan(calls: [SkillCall('go_to_seen', {'what': what})]);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The test binding answers every HTTP request with 400; this test talks to the real proxy.
  HttpOverrides.global = null;

  test('live: go to something seen, found by Gemini Robotics-ER', timeout: const Timeout(Duration(minutes: 4)), () async {
    // ignore: invalid_use_of_visible_for_testing_member -- no plugin in a flutter test run
    SharedPreferences.setMockInitialValues({});
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final session = RobotSession(connection: c, ip: host, port: port);
    await session.prepare();
    session.drive.configure(session.drive.profile!.copyWith(cameraSource: CameraSource.rosImage,
        cameraTopic: '/intel_realsense_r200_depth/image_raw'), RosVersion.ros2);
    final agent = RobotAgent.forSession(session, _Plan());
    agent.tools!.pointer = CloudBackend(endpoint: Uri.parse(proxy), token: token).point;
    agent.tools!.confirm = (what, x, y) async => true; // the person says yes
    await agent.tools!.refresh(force: true);
    final offered = agent.manifest().skill('go_to_seen') != null;
    print('go_to_seen offered: $offered');
    expect(offered, isTrue);
    final run = await agent.handle('go to $what');
    for (final r in run.results) {
      print('result: ${r.ok} ${r.message} ${r.data}');
    }
    expect(run.ok, isTrue, reason: run.error ?? run.results.map((r) => r.message).join('; '));
    agent.dispose();
    session.dispose();
  });
}
