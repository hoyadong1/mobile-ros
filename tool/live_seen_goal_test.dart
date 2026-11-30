// ignore_for_file: avoid_print -- progress output is the point of this manual check
// "Tap the picture to go there", end to end: the middle of the RealSense picture becomes a map goal short of
// what is seen there, and Nav2 takes the robot to it.
//   DISTRO=humble WSL_DISTRO=Ubuntu-22.04 bash scripts/dev-env/sim_live_test.sh tool/live_seen_goal_test.dart
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/controllers/navigation_controller.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_session.dart';
import 'package:ros_tester/ros_connection.dart';
import 'package:ros_tester/seen_goal.dart';
import 'package:shared_preferences/shared_preferences.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('live: the middle of the picture becomes a goal, and the robot drives there',
      timeout: const Timeout(Duration(minutes: 3)), () async {
    // ignore: invalid_use_of_visible_for_testing_member -- no plugin in a flutter test run
    SharedPreferences.setMockInitialValues({});
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final caps = await RobotCapabilities.discover(c);
    final topics = depthTopicsFor('/intel_realsense_r200_depth/image_raw', caps);
    print('depth for the colour camera: $topics');
    expect(topics, isNotNull);
    final session = RobotSession(connection: c, ip: host, port: port);
    await session.prepare();
    final found = await SeenGoalFinder(session.ros, depthTopic: topics!.depth, infoTopic: topics.info)
        .goalAt(0.5, 0.5, why: (p) => print('problem: $p'));
    expect(found, isNotNull);
    final g = found!.goal, seen = found.seen;
    print('seen ${seen.x.toStringAsFixed(2)}, ${seen.y.toStringAsFixed(2)}; goal ${g.x.toStringAsFixed(2)}, ${g.y.toStringAsFixed(2)}');
    expect(math.sqrt(math.pow(seen.x - g.x, 2) + math.pow(seen.y - g.y, 2)), closeTo(0.6, 0.05),
        reason: 'the goal stands 0.6 m short of what is seen');
    final status = await session.nav.goTo(g).timeout(const Duration(seconds: 120));
    print('navigation: $status; connection closed: ${c.isClosed}, last error: ${c.lastError}');
    expect(status, NavStatus.succeeded);
    session.dispose();
  });
}
