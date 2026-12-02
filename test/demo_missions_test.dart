import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/demo/demo_connection.dart';
import 'package:ros_tester/demo/demo_navigation.dart';
import 'package:ros_tester/demo/demo_world.dart';
import 'package:ros_tester/demo/missions.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // ignore: invalid_use_of_visible_for_testing_member -- no plugin in a flutter test run
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late DemoWorld world;
  late DemoRosConnection connection;
  late DemoMissions missions;
  final completed = <DemoMission>[];
  setUp(() async {
    world = DemoWorld(autoTick: false);
    connection = DemoRosConnection(world);
    missions = world.missions..onCompleted = completed.add;
    completed.clear();
    await missions.load();
  });
  tearDown(() => connection.close());

  Future<void> run(bool Function() done, {double seconds = 120}) async {
    for (var t = 0.0; t < seconds && !done(); t += 0.05) {
      world.step(0.05);
      if ((t * 20).round() % 20 == 0) await Future<void>.delayed(Duration.zero);
    }
  }

  test('starts with driving to the kitchen, and that is judged from where the robot is', () {
    expect(missions.current, DemoMission.driveToKitchen);
    expect(missions.total, 5);
    world.step(0.05);
    expect(missions.done, isEmpty);
    world.place(3.0, -1.5, 0); // in the kitchen
    world.step(0.05);
    expect(completed, [DemoMission.driveToKitchen]);
    expect(missions.current, DemoMission.publishTurn);
  });

  test('a full turn published on /cmd_vel, on the spot, completes the publishing mission', () async {
    missions.skip();
    expect(missions.current, DemoMission.publishTurn);
    await run(() {
      connection.send({'op': 'publish', 'topic': '/cmd_vel', 'msg': {'linear': {'x': 0.0}, 'angular': {'z': 0.5}}});
      return missions.current != DemoMission.publishTurn;
    }, seconds: 20);
    expect(completed, contains(DemoMission.publishTurn));
    expect(world.turned, greaterThanOrEqualTo(2 * math.pi));
  });

  test('driving on after the kitchen does not spoil the turning mission (found on a tablet)', () async {
    // The kitchen counts as soon as the robot enters it, while a trip there keeps going to its goal.
    world.navigator.start(DemoGoal(3.6, -0.6, 0));
    await run(() => world.navigator.goal == null);
    expect(completed, [DemoMission.driveToKitchen]);
    expect(missions.current, DemoMission.publishTurn);
    await run(() {
      connection.send({'op': 'publish', 'topic': '/cmd_vel', 'msg': {'linear': {'x': 0.0}, 'angular': {'z': 0.5}}});
      return missions.current != DemoMission.publishTurn;
    }, seconds: 20);
    expect(completed, contains(DemoMission.publishTurn));
  });

  test('driving around in circles does not count as turning on the spot', () async {
    missions.skip();
    await run(() {
      world.command(0.26, 0.5);
      return false;
    }, seconds: 15);
    expect(missions.current, DemoMission.publishTurn);
  });

  test('the laser answer must match what the laser sees', () {
    missions
      ..skip()
      ..skip();
    expect(missions.current, DemoMission.readLaser);
    final truth = missions.nearestObstacle()!;
    expect(missions.answer(truth + 1), isFalse);
    expect(missions.current, DemoMission.readLaser);
    expect(missions.answer(truth + 0.1), isTrue);
    expect(missions.current, DemoMission.navGoal);
  });

  test('a Nav2 goal reached completes the navigation mission', () async {
    for (var i = 0; i < 3; i++) {
      missions.skip();
    }
    world.navigator.start(DemoGoal(-1.9, 2.5, 0));
    await run(() => world.navigator.goal == null);
    expect(completed, contains(DemoMission.navGoal));
  });

  test('a finished patrol through two places completes the last mission', () async {
    for (var i = 0; i < 4; i++) {
      missions.skip();
    }
    var ended = false;
    final sub = connection.messages.where((m) => m['op'] == 'action_result').listen((_) => ended = true);
    pose(double x, double y) => {'header': {'frame_id': 'map'}, 'pose': {'position': {'x': x, 'y': y}, 'orientation': {'w': 1}}};
    connection.send({'op': 'send_action_goal', 'id': 'p1', 'action': '/follow_waypoints',
      'action_type': 'nav2_msgs/action/FollowWaypoints', 'args': {'poses': [pose(-1.9, 2.5), pose(-3.0, -1.5)]}});
    await run(() => ended);
    expect(completed, contains(DemoMission.patrol));
    expect(missions.current, isNull, reason: 'all done');
    await sub.cancel();
  });

  test('progress is kept on the phone and can start over', () async {
    missions
      ..skip()
      ..skip();
    await Future<void>.delayed(Duration.zero);
    final again = DemoMissions(DemoWorld(autoTick: false));
    await again.load();
    expect(again.done, {DemoMission.driveToKitchen, DemoMission.publishTurn});
    expect(again.current, DemoMission.readLaser);
    await again.reset();
    expect(again.current, DemoMission.driveToKitchen);
    again.dispose();
  });
}
