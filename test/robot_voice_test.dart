import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/agent/agent.dart';
import 'package:ros_tester/agent/skill.dart';
import 'package:ros_tester/controllers/drive_controller.dart';
import 'package:ros_tester/controllers/navigation_controller.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_voice.dart';
import 'package:ros_tester/ros_client.dart';

import 'support/fake_ros_connection.dart';

class _Say extends AgentBackend {
  final heard = <String>[];
  @override
  String get name => 'test';
  @override
  Future<AgentPlan> plan(AgentRequest request) async {
    heard.add(request.instruction);
    return const AgentPlan(calls: [], reply: 'Hello from the robot.');
  }
}

Future<RobotCapabilities> caps(FakeConnection robot, List<(String, String)> topics) {
  robot.serviceResponses['/rosapi/topics'] = {'topics': [for (final t in topics) t.$1], 'types': [for (final t in topics) t.$2]};
  return RobotCapabilities.discover(robot);
}

void main() {
  test('finds sound_play first, then a text-to-speech topic; the microphone is a recogniser\'s text', () async {
    final robot = FakeConnection();
    final ros = RosClient(robot);
    final both = RobotVoice.find(ros, await caps(robot, [('/robotsound', 'sound_play_msgs/msg/SoundRequest'),
      ('/say', 'std_msgs/msg/String'), ('/speech_text', 'std_msgs/msg/String'), ('/chatter', 'std_msgs/msg/String')]));
    expect((both.speaker, both.speakerType, both.microphone), ('/robotsound', RobotVoice.soundRequest, '/speech_text'));
    final text = RobotVoice.find(ros, await caps(robot, [('/tts', 'std_msgs/msg/String'), ('/whisper/text', 'std_msgs/msg/String')]));
    expect((text.speaker, text.microphone), ('/tts', '/whisper/text'));
    final none = RobotVoice.find(ros, await caps(robot, [('/chatter', 'std_msgs/msg/String'), ('/rosout', 'rcl_interfaces/msg/Log')]));
    expect(none.canSpeak || none.canHear, isFalse);
  });

  test('saying through sound_play sends SAY once with the text', () async {
    final robot = FakeConnection();
    final voice = RobotVoice(RosClient(robot), speaker: '/robotsound', speakerType: RobotVoice.soundRequest);
    await voice.say('  Arrived.  ');
    final sent = robot.sent.where((m) => m['op'] == 'publish').single;
    expect(sent['topic'], '/robotsound');
    expect(sent['msg'], {'sound': -3, 'command': 1, 'volume': 1.0, 'arg': 'Arrived.', 'arg2': ''});
  });

  test('what the robot hears goes to the assistant, and the robot says the answer', () async {
    final robot = FakeConnection();
    final ros = RosClient(robot);
    final backend = _Say();
    final agent = RobotAgent(drive: DriveController(ros), nav: NavigationController(ros), backend: backend);
    addTearDown(agent.dispose);
    final voice = RobotVoice(ros, speaker: '/say', speakerType: 'std_msgs/msg/String', microphone: '/speech_text');
    final link = RobotVoiceLink(voice, agent)..start();
    addTearDown(link.stop);
    robot.events.add({'op': 'publish', 'topic': '/speech_text', 'msg': {'data': ' what are you doing '}});
    await Future<void>.delayed(const Duration(milliseconds: 900));
    expect(backend.heard, ['what are you doing']);
    final said = robot.sent.where((m) => m['op'] == 'publish' && m['topic'] == '/say').single;
    expect(said['msg'], {'data': 'Hello from the robot.'});
  });
}
