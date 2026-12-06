import '../l10n/generated/app_localizations.dart';
import 'audit_log.dart';
import 'skill.dart';
import 'skill_labels.dart';

/// The assistant's history in the app's language. Steps and results are recorded in English (the model
/// reads them, and saved history stays readable whatever the language); the common ones are shown
/// translated, and anything else as it was recorded.
String logLineIn(AuditKind kind, String text, AppLocalizations s) {
  if (s.localeName == 'en') return text;
  return switch (kind) {
    AuditKind.call => _call(text, s) ?? text,
    AuditKind.instruction || AuditKind.note || AuditKind.result => _sentence(text, s) ?? text,
    _ => text,
  };
}

final _callPattern = RegExp(r'^(\w+)\((.*?)\)( \(.*\))?$');

/// `move(distance_m: 0.2, speed: slow)` → "앞뒤로 이동 · 0.2 m · 느림".
String? _call(String text, AppLocalizations s) {
  final m = _callPattern.firstMatch(text);
  if (m == null) return null;
  final args = <String, Object?>{};
  final inner = m[2]!;
  if (inner.isNotEmpty) {
    for (final part in inner.split(', ')) {
      final i = part.indexOf(': ');
      if (i < 0) return null;
      final value = part.substring(i + 2);
      args[part.substring(0, i)] = num.tryParse(value) ?? value;
    }
  }
  return '${describeCall(SkillCall(m[1]!, args), s)}${m[3] ?? ''}';
}

String _direction(String english, AppLocalizations s) => switch (english) {
  'forward' => s.logDirForward,
  'backward' => s.logDirBackward,
  'left' => s.logDirLeft,
  'right' => s.logDirRight,
  _ => english,
};

final _patterns = <(RegExp, String Function(RegExpMatch, AppLocalizations))>[
  (RegExp(r'^Stopped\.$'), (m, s) => s.logStopped),
  (RegExp(r'^Moved ([\d.]+) m (forward|backward|left|right)\.$'),
      (m, s) => s.logMoved(_direction(m[2]!, s), m[1]!)),
  (RegExp(r'^Moved about ([\d.]+) m (forward|backward|left|right) \(estimated from time; no odometry\)\.$'),
      (m, s) => s.logMovedEstimated(_direction(m[2]!, s), m[1]!)),
  (RegExp(r'^Turned ([\d.]+)° (left|right)\.$'), (m, s) => s.logTurned(_direction(m[2]!, s), m[1]!)),
  (RegExp(r'^Turned about ([\d.]+)° (left|right) \(estimated from time; no odometry\)\.$'),
      (m, s) => s.logTurnedEstimated(_direction(m[2]!, s), m[1]!)),
  (RegExp(r'^Stopped after ([\d.]+) m of ([\d.]+) m: the robot did not get there in time \(blocked or slipping\?\)\.$'),
      (m, s) => s.logStoppedShortDistance(m[1]!, m[2]!)),
  (RegExp(r'^Stopped after ([\d.]+)° of ([\d.]+)°: the robot did not turn far enough in time\.$'),
      (m, s) => s.logStoppedShortAngle(m[1]!, m[2]!)),
  (RegExp(r'^Arrived at (.+)\.$'), (m, s) => s.logArrived(m[1]!)),
  (RegExp(r'^Navigation canceled\.$'), (m, s) => s.logNavCanceled),
  (RegExp(r'^No navigation goal was running\.$'), (m, s) => s.logNoNavGoal),
  (RegExp(r'^Nothing to do: (distance|angle) is 0\.$'), (m, s) => s.logNothingToDo),
  (RegExp(r'^Run routine "(.+)" until stopped$'), (m, s) => s.logRunRoutineUntilStopped(m[1]!)),
  (RegExp(r'^Run routine "(.+)" (\d+) times$'), (m, s) => s.logRunRoutineTimes(m[1]!, int.parse(m[2]!))),
  (RegExp(r'^Run routine "(.+)"$'), (m, s) => s.logRunRoutine(m[1]!)),
  (RegExp(r'^Routine "(.+)": (\d+) steps\.$'), (m, s) => s.logRoutineSteps(m[1]!, int.parse(m[2]!))),
  // The assistant's own fixed sentences (errors, results of its tools).
  (RegExp(r'^Took a picture with the camera \(.+\)\. It is attached\.$'), (m, s) => s.logTookPicture),
  (RegExp(r'^Battery and log summary: ', dotAll: true), (m, s) => s.logLookedIntoProblems),
  (RegExp(r'^Found (\d+): (.+)\.$'), (m, s) => s.logFoundInView(int.parse(m[1]!), _seenItems(m[2]!, s))),
  (RegExp(r'^Did not find (.+) in the picture\.$'), (m, s) => s.agSeenNotFound(m[1]!)),
  (RegExp(r'^Not going to (.+): the person did not confirm\.$'), (m, s) => s.agSeenNotConfirmed(m[1]!)),
  (RegExp(r'^Went to (.+) \(stopped short of it at ([-\d.]+), ([-\d.]+)\)\.$'), (m, s) => s.agSeenWent(m[1]!, m[2]!, m[3]!)),
  (RegExp(r'^Could not find (.+) in the picture\.$'), (m, s) => s.agSeenNotFound(m[1]!)),
  (RegExp(r'^Found (.+) but could not tell how far it is\.$'), (m, s) => s.agSeenNoDepth(m[1]!)),
  (RegExp(r'^Found (.+) but the camera is not placed on the map yet\.$'), (m, s) => s.agSeenNotOnMap(m[1]!)),
  (RegExp(r'^Found (.+) but did not get there \((\w+)\)\.$'), (m, s) => s.agSeenNotThere(m[1]!)),
  (RegExp(r'^No free robot can go there\.$'), (m, s) => s.agNoFreeRobot),
  (RegExp(r'^Interrupted by stop\.$'), (m, s) => s.agInterrupted),
  (RegExp(r'^This assistant has closed\.$'), (m, s) => s.agClosed),
  (RegExp(r'^The fleet is still working\.$'), (m, s) => s.agFleetBusy),
  (RegExp(r'^The plan has too many steps\.$'), (m, s) => s.agTooManySteps),
  (RegExp(r'^Gave up after too many planning rounds\.$'), (m, s) => s.agGaveUp),
  (RegExp(r'^Stopped; the remaining steps were not run\.$'), (m, s) => s.agRemainingSkipped),
  (RegExp(r'^The model declined this request\.$'), (m, s) => s.agDeclined),
  (RegExp(r'^I cannot handle this request right now\. Try a simpler instruction\.$'), (m, s) => s.agCannotNowSimpler),
  (RegExp(r'^I cannot handle this request right now\.$'), (m, s) => s.agCannotNow),
  (RegExp(r'^The assistant cannot move the arm or gripper\. Use the control screen for the arm\.$'), (m, s) => s.agNoArm),
  (RegExp(r'^Opened the gripper\.$'), (m, s) => s.agGripperOpened),
  (RegExp(r'^Closed the gripper\.$'), (m, s) => s.agGripperClosed),
  (RegExp(r'^All robots stopped\.$'), (m, s) => s.agAllStopped),
  (RegExp(r'^No warnings or errors in the last 10 minutes\.$'), (m, s) => s.agNoWarnings),
  (RegExp(r'^No log messages from the robot yet\.$'), (m, s) => s.agNoLogYet),
  (RegExp(r'^There was nothing to learn\.$'), (m, s) => s.agNothingToLearn),
  (RegExp(r'^Learned: "(.+)" means (.+)\.$'), (m, s) => s.agLearned(m[1]!, m[2]!)),
  (RegExp(r'^I will call you "(.+)"\.$'), (m, s) => s.agCallYou(m[1]!)),
  (RegExp(r'^Tools cannot be kept here\.$'), (m, s) => s.agToolsNotKept),
  (RegExp(r'^Made the tool (.+) \((\d+) steps\)\.$'), (m, s) => s.agToolMade(m[1]!, int.parse(m[2]!))),
  (RegExp(r'^A phrase needs at least two letters\.$'), (m, s) => s.agPhraseShort),
  (RegExp(r'^A number cannot be a phrase\.$'), (m, s) => s.agPhraseNumber),
  (RegExp(r'^"(.+)" is a word for moving; it cannot mean something else\.$'), (m, s) => s.agPhraseMoving(m[1]!)),
  (RegExp(r'^The phrase and its meaning are the same\.$'), (m, s) => s.agPhraseSame),
];

String? _sentence(String text, AppLocalizations s) {
  for (final (pattern, build) in _patterns) {
    final m = pattern.firstMatch(text);
    if (m != null) return build(m, s);
  }
  return null;
}

/// A run's error or result as shown outside the history (a snack bar, a notification, the fleet's list):
/// the assistant's fixed English sentences in the app's language, anything else as it is.
String agentTextIn(String text, AppLocalizations s) => s.localeName == 'en' ? text : _sentence(text, s) ?? text;

/// "chair on the left, about 1.9 m away (map -0.18, 0.01); stool ahead" in the app's language; map
/// coordinates are left out of the history line.
String _seenItems(String items, AppLocalizations s) => items.split('; ').map((item) => item
    .replaceAll(RegExp(r' \(map [-\d.]+, [-\d.]+\)'), '')
    .replaceAll(' on the left', ' · ${s.logLeft}')
    .replaceAll(' on the right', ' · ${s.logRight}')
    .replaceAll(' ahead', ' · ${s.logAhead}')
    .replaceAllMapped(RegExp(r', about ([\d.]+) m away'), (m) => ' · ${m[1]} m')).join(', ');
