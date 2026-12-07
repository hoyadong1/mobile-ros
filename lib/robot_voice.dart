import 'dart:async';

import 'agent/agent.dart';
import 'robot_capabilities.dart';
import 'ros_client.dart';

/// The robot's own microphone and speaker, as ROS robots usually expose them:
///  - speaker: sound_play (`sound_play_msgs/msg/SoundRequest` on `/robotsound`, said with festival on the robot),
///    or a text-to-speech node that reads `std_msgs/String` from a topic like `/say` or `/tts`;
///  - microphone: a speech recogniser on the robot (Whisper and the like) publishing what it heard as
///    `std_msgs/String` on a topic like `/speech_text`.
class RobotVoice {
  RobotVoice(this.ros, {this.speaker, this.speakerType, this.microphone});

  final RosClient ros;
  final String? speaker, speakerType, microphone;

  bool get canSpeak => speaker != null;
  bool get canHear => microphone != null;

  static const soundRequest = 'sound_play_msgs/msg/SoundRequest';
  static final _speakerNames = RegExp(r'(^|/)(robotsound|say|tts|speak|text_to_speech|robot_say|speech_out)$');
  static final _micNames = RegExp(r'(^|/)(speech_text|speech|stt|asr|voice_command|heard|recognized_speech|transcript|text)$');

  /// Finds the speaker and the microphone among the robot's topics (none: both null).
  static RobotVoice find(RosClient ros, RobotCapabilities caps) {
    String norm(String t) => t.replaceFirst('/msg/', '/');
    final sound = caps.topicsOfType('sound_play_msgs/SoundRequest')..sort();
    final strings = caps.topicsOfType('std_msgs/String');
    String? first(Iterable<String> ts) => ts.isEmpty ? null : ts.first;
    final textSpeaker = first(strings.where((t) => _speakerNames.hasMatch(t) && !t.endsWith('robotsound')));
    final speaker = first(sound.where((t) => t.endsWith('robotsound'))) ?? first(sound) ?? textSpeaker;
    final mic = first(strings.where((t) => _micNames.hasMatch(t) && t != textSpeaker &&
        // A recogniser's text, not the robot's own log or a node's description.
        !t.contains('rosout') && !t.contains('robot_description') && (!t.endsWith('/text') || t.contains('whisper'))));
    return RobotVoice(ros, speaker: speaker, microphone: mic,
        speakerType: speaker == null ? null : sound.contains(speaker) ? soundRequest : norm('std_msgs/msg/String'));
  }

  /// Says [text] through the robot's speaker.
  Future<void> say(String text) async {
    final topic = speaker, type = speakerType;
    if (topic == null || type == null || text.trim().isEmpty) return;
    final out = ros.advertise(topic, type);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    out.publish(type == soundRequest
        ? {'sound': -3, 'command': 1, 'volume': 1.0, 'arg': text.trim(), 'arg2': ''} // SAY, PLAY_ONCE
        : {'data': text.trim()});
    await Future<void>.delayed(const Duration(milliseconds: 300));
    out.close();
  }

  /// What the robot's microphone heard, sentence by sentence.
  Stream<String> heard() {
    final topic = microphone;
    if (topic == null) return const Stream.empty();
    return ros.subscribe(topic).map((m) => '${m['data'] ?? ''}'.trim()).where((t) => t.isNotEmpty);
  }
}

/// Talking to the robot itself: what its microphone hears goes to the assistant as an instruction (a stop
/// word stops at once, even mid-task), and the assistant's answer is said through the robot's speaker.
/// Every movement still goes through the assistant's checks and the session's controllers.
class RobotVoiceLink {
  RobotVoiceLink(this.voice, this.agent, {this.onHeard});
  final RobotVoice voice;
  final RobotAgent agent;
  /// Called with each sentence heard, before it is handled (for the screen).
  final void Function(String text)? onHeard;
  StreamSubscription<String>? _sub;

  bool get listening => _sub != null;

  void start() {
    _sub ??= voice.heard().listen(_heard, onError: (_) {});
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
  }

  Future<void> _heard(String text) async {
    onHeard?.call(text);
    if (agent.busy && !RobotAgent.isStopWord(text)) return; // one task at a time; "stop" always gets through
    final run = await agent.handle(text);
    await speak(run);
  }

  /// Says the assistant's answer (or why it could not) through the robot.
  Future<void> speak(AgentRun run) async {
    final words = run.replies.isNotEmpty ? run.replies.last : run.error;
    if (words != null) await voice.say(words);
  }
}
