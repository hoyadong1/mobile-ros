import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'demo_world.dart';

/// The demo's missions: small tasks that each teach one ROS idea on the demo robot, judged by the robot's
/// own state (where it is, how far it turned, whether a Nav2 goal or a patrol finished), the way an
/// autograder would. Screens do not know about them.
enum DemoMission {
  /// Drive to the kitchen with the sticks (teleoperation, /cmd_vel).
  driveToKitchen,
  /// Turn a full circle by publishing geometry_msgs/Twist on /cmd_vel yourself (topics, messages).
  publishTurn,
  /// Read the nearest obstacle from the laser (sensor_msgs/LaserScan); answered in metres.
  readLaser,
  /// Send a Nav2 goal from the map (NavigateToPose).
  navGoal,
  /// Save two places and patrol through them (FollowWaypoints).
  patrol,
}

/// Progress through [DemoMission], kept on the phone. One mission is current at a time.
class DemoMissions extends ChangeNotifier {
  DemoMissions(this.world) {
    _ticks = world.ticks.listen((_) => check());
  }

  final DemoWorld world;
  late final StreamSubscription<double> _ticks;
  static const _key = 'demo_missions_done';

  final _done = <DemoMission>{};
  Set<DemoMission> get done => Set.unmodifiable(_done);
  bool _loaded = false;
  bool get loaded => _loaded;

  /// Called when a mission is completed (the screen shows it wherever the person is).
  void Function(DemoMission mission)? onCompleted;
  /// Called when a mission is done by doing it (not skipped).
  void Function(DemoMission mission)? onEarned;

  /// The first mission not done yet, or null when all are.
  DemoMission? get current {
    for (final m in DemoMission.values) {
      if (!_done.contains(m)) return m;
    }
    return null;
  }

  int get total => DemoMission.values.length;

  /// The world as the current mission started, to measure from.
  ({double turned, double travelled, int goals, int patrols})? _start;
  DemoMission? _startedFor;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final name in prefs.getStringList(_key) ?? const <String>[]) {
        final m = DemoMission.values.where((v) => v.name == name).firstOrNull;
        if (m != null) _done.add(m);
      }
    } catch (_) {}
    _loaded = true;
    _begin();
    notifyListeners();
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key, [for (final m in DemoMission.values) if (_done.contains(m)) m.name]);
    } catch (_) {}
  }

  /// Turning done on the spot (not driving) since the current mission started, and the world's turning
  /// when last looked at.
  double _spun = 0;
  double _turnedSeen = 0;

  void _begin() {
    _startedFor = current;
    _spun = 0;
    _turnedSeen = world.turned;
    _start = (turned: world.turned, travelled: world.travelled, goals: world.goalsReached, patrols: world.patrolsFinished);
  }

  void _complete(DemoMission m, {bool skipped = false}) {
    if (!_done.add(m)) return;
    if (!skipped) onEarned?.call(m);
    unawaited(_save());
    _begin();
    onCompleted?.call(m);
    notifyListeners();
  }

  /// Skips the current mission (it counts as done).
  void skip() {
    final m = current;
    if (m != null) _complete(m, skipped: true);
  }

  /// Starts again from the first mission.
  Future<void> reset() async {
    _done.clear();
    _begin();
    await _save();
    notifyListeners();
  }

  /// Judges the current mission from the robot's state; runs every world step.
  void check() {
    if (!_loaded) return;
    final m = current;
    if (m == null) return;
    if (_startedFor != m || _start == null) _begin();
    final s = _start!;
    // Turning counts only while the robot stands still: driving on after the last mission (a trip that
    // reached the kitchen keeps going to its goal) or turning while driving is not a turn on the spot.
    final turnedNow = world.turned - _turnedSeen;
    _turnedSeen = world.turned;
    if (world.linear.abs() < 0.03) _spun += turnedNow;
    final passed = switch (m) {
      DemoMission.driveToKitchen => world.roomAt(world.x, world.y)?.id == 'kitchen',
      // A full turn, mostly on the spot.
      DemoMission.publishTurn => _spun >= 2 * math.pi,
      DemoMission.readLaser => false, // answered, see [answer]
      DemoMission.navGoal => world.goalsReached > s.goals,
      DemoMission.patrol => world.patrolsFinished > s.patrols,
    };
    if (passed) _complete(m);
  }

  /// The nearest obstacle the laser sees now, in metres.
  double? nearestObstacle() {
    final ranges = world.scan().whereType<double>();
    return ranges.isEmpty ? null : ranges.reduce(math.min);
  }

  /// The person's answer to [DemoMission.readLaser]: right within 15 cm (or 15 %). Returns whether it was.
  bool answer(double metres) {
    if (current != DemoMission.readLaser) return false;
    final truth = nearestObstacle();
    if (truth == null) return false;
    final ok = (metres - truth).abs() <= math.max(0.15, truth * 0.15);
    if (ok) _complete(DemoMission.readLaser);
    return ok;
  }

  @override
  void dispose() {
    _ticks.cancel();
    super.dispose();
  }
}
