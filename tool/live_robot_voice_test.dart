// ignore_for_file: avoid_print -- progress output is the point of this manual check
// Talking through the robot with a real model: the robot "hears" a sentence (its speech recogniser's topic,
// /speech_text, played here by this test), the online assistant carries it out on the TurtleBot3 simulation,
// and the answer goes to the robot's speaker (sound_play's soundplay_node, which says it with festival).
//   python tool/agent_proxy.py --provider gemini --key-file <key file> --host 127.0.0.1 --port 8787 --token t1
//   (on the robot) ros2 run sound_play soundplay_node.py
//   DISTRO=jazzy DEFINES="--dart-define=PROXY_TOKEN=t1" bash scripts/dev-env/sim_live_test.sh tool/live_robot_voice_test.dart
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ros_tester/agent/agent.dart';
import 'package:ros_tester/agent/cloud_backend.dart';
import 'package:ros_tester/robot_session.dart';
import 'package:ros_tester/robot_voice.dart';
import 'package:ros_tester/ros_client.dart';
import 'package:ros_tester/ros_connection.dart';

const host = String.fromEnvironment('ROBOT_HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('ROBOT_PORT', defaultValue: '9090');
const proxy = String.fromEnvironment('PROXY', defaultValue: 'http://127.0.0.1:8787/v1/plan');
const token = String.fromEnvironment('PROXY_TOKEN');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // the test binding answers HTTP with 400; this test talks to the real proxy

  test('live: the robot hears an instruction, moves, and says the answer through sound_play', () async {
    // ignore: invalid_use_of_visible_for_testing_member -- a manual test run outside test/
    SharedPreferences.setMockInitialValues({});
    final connection = RosConnection(host, port);
    await connection.ready;
    final session = RobotSession(connection: connection, ip: host, port: port);
    addTearDown(() {
      session.dispose();
      connection.close();
    });
    // The robot's speech recogniser, played by this test on its own connection.
    final mic = RosConnection(host, port);
    await mic.ready;
    addTearDown(mic.close);
    final recogniser = RosClient(mic).advertise('/speech_text', 'std_msgs/msg/String');
    await Future<void>.delayed(const Duration(seconds: 2));

    await session.prepare();
    session.invalidate();
    final voice = RobotVoice.find(session.ros, await session.capabilities());
    print('speaker ${voice.speaker} (${voice.speakerType}), microphone ${voice.microphone}');
    expect(voice.speaker, '/robotsound', reason: 'soundplay_node listens there');
    expect(voice.microphone, '/speech_text');

    final agent = RobotAgent.forSession(session, CloudBackend(endpoint: Uri.parse(proxy), token: token));
    addTearDown(agent.dispose);
    final heard = <String>[];
    final link = RobotVoiceLink(voice, agent, onHeard: heard.add)..start();
    addTearDown(link.stop);

    expect(await session.odometry.waitFresh(timeout: const Duration(seconds: 5)), isTrue);
    final before = session.odometry.pose!;
    recogniser.publish({'data': '앞으로 30센티 가줘'});
    for (var i = 0; i < 60 && !(heard.isNotEmpty && !agent.busy && agent.log.entries.length > 2); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    await Future<void>.delayed(const Duration(seconds: 2)); // the answer goes to the speaker
    final after = session.odometry.pose!;
    final moved = math.sqrt(math.pow(after.x - before.x, 2) + math.pow(after.y - before.y, 2));
    for (final e in agent.log.entries) {
      print('  ${e.kind.name}${e.ok == null ? '' : e.ok! ? ' ok' : ' FAILED'}: ${e.text}');
    }
    print('heard $heard, moved ${moved.toStringAsFixed(3)} m');
    expect(heard, ['앞으로 30센티 가줘']);
    expect(moved, closeTo(0.3, 0.06));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
