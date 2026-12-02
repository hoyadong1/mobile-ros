import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/controllers/navigation_controller.dart';
import 'package:ros_tester/demo/demo_connection.dart';
import 'package:ros_tester/demo/demo_navigation.dart';
import 'package:ros_tester/demo/demo_world.dart';
import 'package:ros_tester/map_geometry.dart';
import 'package:ros_tester/patrol.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_session.dart';
import 'package:ros_tester/robot_support.dart';
import 'package:ros_tester/ros_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // ignore: invalid_use_of_visible_for_testing_member -- no plugin in a flutter test run
  setUp(() => SharedPreferences.setMockInitialValues({}));

  late DemoWorld world;
  late DemoRosConnection connection;
  setUp(() {
    world = DemoWorld(autoTick: false);
    connection = DemoRosConnection(world);
  });
  tearDown(() => connection.close());

  /// Runs the world (as fast as the test can) until [done] or [seconds] of robot time.
  Future<void> run(bool Function() done, {double seconds = 90}) async {
    for (var t = 0.0; t < seconds && !done(); t += 0.05) {
      world.step(0.05);
      if ((t * 20).round() % 10 == 0) await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(Duration.zero);
  }

  double pathLength(List<({double x, double y})> path) {
    var d = 0.0;
    for (var i = 1; i < path.length; i++) {
      d += math.sqrt(math.pow(path[i].x - path[i - 1].x, 2) + math.pow(path[i].y - path[i - 1].y, 2));
    }
    return d;
  }

  test('the robot looks like it has Nav2: navigation, waypoints and zone filters', () async {
    final support = RobotSupport.from(await RobotCapabilities.discover(connection));
    expect(support.navigateToPose, '/navigate_to_pose');
    expect(support.followWaypoints, '/follow_waypoints');
    expect(support.costmapFilterInfo, ['/costmap_filter_info', '/speed_filter_info']);
    expect(support.hasZoneFilters, isTrue);
  });

  test('plans from the living room to the kitchen through the door, clear of walls', () {
    final path = world.navigator.plan(3.0, -1.5)!;
    expect(path.first.x, closeTo(DemoWorld.start.x, 0.1));
    expect(path.last, (x: 3.0, y: -1.5));
    // It crosses the wall at x = 1 only through the door (y -2.3…-1.3).
    for (var i = 1; i < path.length; i++) {
      final a = path[i - 1], b = path[i];
      if ((a.x - 1) * (b.x - 1) < 0) {
        final y = a.y + (b.y - a.y) * (1 - a.x) / (b.x - a.x);
        expect(y, inInclusiveRange(-2.3, -1.3));
      }
    }
    expect(world.navigator.plan(4.3, -2.5), isNull, reason: 'inside the kitchen counter');
    // Just inside the counter's margin: like Nav2's planner tolerance, the nearest place the robot fits.
    final near = world.navigator.plan(4.3, -1.5)!;
    expect(world.navigator.allowed(near.last.x, near.last.y), isTrue);
    expect(math.sqrt(math.pow(near.last.x - 4.3, 2) + math.pow(near.last.y - -1.5, 2)), lessThanOrEqualTo(0.5));
  });

  test("the app's navigation controller drives the demo robot to a goal", () async {
    final session = RobotSession(connection: connection, ip: DemoRosConnection.host, port: '0');
    await session.prepare();
    expect(session.nav.configured, isTrue);
    NavStatus? status;
    session.nav.goTo(const Pose2D(3.0, -1.5, math.pi / 2)).then((s) => status = s);
    await run(() => status != null);
    expect(status, NavStatus.succeeded);
    expect(world.x, closeTo(3.0, 0.15));
    expect(world.y, closeTo(-1.5, 0.15));
    expect(world.roomAt(world.x, world.y)?.id, 'kitchen');
    expect(world.bumps, 0, reason: 'navigation does not run into walls');
    session.dispose();
  });

  test('reports progress, publishes the plan, and cancels', () async {
    final ros = RosClient(connection);
    final plans = <Map<String, dynamic>>[];
    final planSub = ros.subscribe('/plan').listen(plans.add);
    final goal = ros.sendActionGoal('/navigate_to_pose', 'nav2_msgs/action/NavigateToPose', {
      'pose': {'header': {'frame_id': 'map'}, 'pose': {'position': {'x': -1.9, 'y': 2.5, 'z': 0}, 'orientation': {'w': 1}}},
    });
    final left = <double>[];
    goal.feedback.listen((f) => left.add((f['distance_remaining'] as num).toDouble()));
    await run(() => left.length >= 5, seconds: 5);
    expect(left.first, greaterThan(3));
    expect(left.last, lessThan(left.first));
    expect(plans.last['poses'], isNotEmpty);
    goal.cancel();
    final result = await goal.result.timeout(const Duration(seconds: 1));
    expect(result.status.name, 'canceled');
    await run(() => false, seconds: 1);
    expect(world.linear, 0, reason: 'stopped after the cancel');
    await planSub.cancel();
  });

  test('a goal it cannot reach is aborted with a reason', () async {
    final ros = RosClient(connection);
    final goal = ros.sendActionGoal('/navigate_to_pose', 'nav2_msgs/action/NavigateToPose', {
      'pose': {'header': {'frame_id': 'map'}, 'pose': {'position': {'x': 4.3, 'y': -2.5}, 'orientation': {'w': 1}}},
    });
    final result = await goal.result.timeout(const Duration(seconds: 1));
    expect(result.status.name, 'aborted');
    expect('${(result.values as Map)['error_msg']}', contains('No valid path'));
  });

  test('a keep-out zone over a door makes the plan go around', () {
    final direct = pathLength(world.navigator.plan(3.0, -1.5)!);
    final mask = List<int>.filled(DemoWorld.width * DemoWorld.height, 0);
    // Keep out of the living room ↔ kitchen door.
    for (var r = 0; r < DemoWorld.height; r++) {
      for (var c = 0; c < DemoWorld.width; c++) {
        final x = DemoWorld.originX + (c + 0.5) * DemoWorld.resolution, y = DemoWorld.originY + (r + 0.5) * DemoWorld.resolution;
        if (x > 0.5 && x < 1.5 && y > -2.5 && y < -1.1) mask[r * DemoWorld.width + c] = 100;
      }
    }
    connection.send({'op': 'publish', 'topic': '/keepout_filter_mask', 'msg': {
      'info': {'width': DemoWorld.width, 'height': DemoWorld.height}, 'data': mask}});
    final around = world.navigator.plan(3.0, -1.5)!;
    expect(pathLength(around), greaterThan(direct + 3), reason: 'through the study and the bedroom');
    for (final p in around) {
      expect(p.x > 0.5 && p.x < 1.5 && p.y > -2.5 && p.y < -1.1, isFalse);
    }
  });

  test('a slow zone slows the robot down', () async {
    final mask = List<int>.filled(DemoWorld.width * DemoWorld.height, 30); // 30 % everywhere
    connection.send({'op': 'publish', 'topic': '/speed_filter_mask', 'msg': {
      'info': {'width': DemoWorld.width, 'height': DemoWorld.height}, 'data': mask}});
    world.navigator.start(DemoGoal(-0.5, -2.0, 0));
    var fastest = 0.0;
    await run(() {
      fastest = math.max(fastest, world.linear);
      return world.navigator.goal == null;
    });
    expect(fastest, lessThanOrEqualTo(DemoWorld.maxLinear * 0.3 + 1e-9));
    expect(fastest, greaterThan(0));
  });

  test('a person driving takes the wheels from navigation', () async {
    world.navigator.start(DemoGoal(-0.5, -2.0, 0));
    await run(() => false, seconds: 2);
    connection.send({'op': 'publish', 'topic': '/cmd_vel', 'msg': {
      'linear': {'x': 0.0}, 'angular': {'z': 0.0}}});
    for (var i = 0; i < 10; i++) {
      connection.send({'op': 'publish', 'topic': '/cmd_vel', 'msg': {'linear': {'x': 0.0}, 'angular': {'z': 0.0}}});
      world.step(0.05);
    }
    expect(world.linear, lessThan(0.05), reason: 'the stop command wins while it keeps coming');
  });

  test("the app's patrol visits every stop with the waypoint follower", () async {
    final session = RobotSession(connection: connection, ip: DemoRosConnection.host, port: '0');
    await session.prepare();
    final support = RobotSupport.from(await session.capabilities());
    final caps = await session.capabilities();
    expect(support.followWaypoints, isNotNull);
    final patrol = PatrolController(session.ros)..configure(caps.actionServers);
    const stops = [PatrolStop('study', Pose2D(-1.9, 2.5, 0)), PatrolStop('sofa', Pose2D(-3.0, -1.5, 0))];
    PatrolStatus? end;
    final seen = <int>{};
    patrol.addListener(() => seen.add(patrol.current));
    patrol.start(stops).then((s) => end = s);
    await run(() => end != null, seconds: 120);
    expect(end, PatrolStatus.finished);
    expect(seen, containsAll([0, 1]));
    expect(world.roomAt(world.x, world.y)?.id, 'living');
    session.dispose();
  });

  for (final (name, x, y, yaw) in [
    ('stuck by the kitchen door, facing north', 0.73, -2.24, math.pi / 2),
    ('against the bottom wall of the living room', 0.4, -3.65, -math.pi / 3),
    ('in a corner by the sofa', -4.6, -2.8, math.pi),
  ]) {
    test('reaches the kitchen from awkward places: $name', () async {
      // Found on a tablet: the collision monitor's wide cone saw the door frame beside the path as
      // "ahead" and stopped the robot, and Nav2 gave up as stuck.
      world.place(x, y, yaw);
      DemoGoalEnd? end;
      String? why;
      world.navigator.start(DemoGoal(2.98, -1.72, 0.6, onEnd: (_, e, r) {
        end = e;
        why = r;
      }));
      await run(() => end != null);
      expect(end, DemoGoalEnd.succeeded, reason: why);
      expect(world.bumps, 0);
    });
  }

  test('from 25 random places, every room can be reached without touching anything', () async {
    final rnd = math.Random(7);
    final failures = <String>[];
    for (var n = 0; n < 25; n++) {
      double x, y;
      do {
        x = -4.9 + rnd.nextDouble() * 9.8;
        y = -3.9 + rnd.nextDouble() * 7.8;
      } while (!world.fits(x, y));
      world.place(x, y, rnd.nextDouble() * 2 * math.pi);
      final room = DemoWorld.rooms[rnd.nextInt(DemoWorld.rooms.length)].center;
      final bumpsBefore = world.bumps;
      DemoGoalEnd? end;
      String why = '';
      world.navigator.start(DemoGoal(room.x, room.y, 0, onEnd: (_, e, r) {
        end = e;
        why = r;
      }));
      await run(() => end != null, seconds: 150);
      if (end != DemoGoalEnd.succeeded || world.bumps != bumpsBefore) {
        failures.add('(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)}) -> (${room.x}, ${room.y}): $end $why bumps ${world.bumps - bumpsBefore}');
      }
    }
    expect(failures, isEmpty);
  });
}
