// ignore_for_file: avoid_print -- progress output is the point of this manual check
// The robot on the map from amcl_pose + odometry (LocalizedPose) against the full TF chain, while the
// simulated robot drives a curve. Run against the TurtleBot3 + Nav2 simulation (Humble, Jazzy or Lyrical):
//   bash scripts/dev-env/sim_live_test.sh tool/live_localized_pose_test.dart
import 'dart:async';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/localized_pose.dart';
import 'package:ros_tester/map_geometry.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_support.dart';
import 'package:ros_tester/ros_connection.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('live: amcl_pose + odometry puts the robot where TF does, without /tf', () async {
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final support = RobotSupport.from(await RobotCapabilities.discover(c));
    final tf = TfTree(), localized = LocalizedPose();
    var localizations = 0;
    c.messages.listen((e) {
      if (e['op'] != 'publish') return;
      final msg = Map<String, dynamic>.from(e['msg'] as Map);
      switch (e['topic']) {
        case '/tf' || '/tf_static':
          for (final t in msg['transforms'] as List) {
            tf.add(t as Map);
          }
        case '/odom':
          localized.onOdometry(msg);
        case '/amcl_pose':
          localizations++;
          localized.onLocalization(msg);
      }
    });
    for (final (topic, throttle) in [('/tf', 0), ('/tf_static', 0), ('/odom', 100), ('/amcl_pose', 0)]) {
      c.send({'op': 'subscribe', 'id': 'pose_$topic', 'topic': topic, if (throttle > 0) 'throttle_rate': throttle});
    }
    await Future<void>.delayed(const Duration(seconds: 3));
    print('standing still: $localizations amcl_pose message(s) (latched), pose ${localized.pose}');
    expect(localized.pose, isNotNull, reason: "AMCL's last pose arrives on subscribing (transient local)");

    final type = support.commandStamped ? 'geometry_msgs/msg/TwistStamped' : 'geometry_msgs/msg/Twist';
    c.send({'op': 'advertise', 'id': 'pose_cmd', 'topic': '/cmd_vel', 'type': type});
    Map<String, dynamic> twist(double v, double w) {
      final t = {'linear': {'x': v, 'y': 0.0, 'z': 0.0}, 'angular': {'x': 0.0, 'y': 0.0, 'z': w}};
      return support.commandStamped
          ? {'header': {'stamp': {'sec': 0, 'nanosec': 0}, 'frame_id': 'base_link'}, 'twist': t} : t;
    }
    var worst = 0.0, worstYaw = 0.0, samples = 0;
    final drive = Timer.periodic(const Duration(milliseconds: 100),
        (_) => c.send({'op': 'publish', 'topic': '/cmd_vel', 'msg': twist(0.15, 0.4)}));
    for (var i = 0; i < 16; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      final viaTf = tf.lookup('map', 'base_footprint'), mine = localized.pose;
      if (viaTf == null || mine == null) continue;
      samples++;
      worst = max(worst, viaTf.distanceTo(mine));
      worstYaw = max(worstYaw, normalizeAngle(viaTf.yaw - mine.yaw).abs());
    }
    drive.cancel();
    for (var i = 0; i < 5; i++) {
      c.send({'op': 'publish', 'topic': '/cmd_vel', 'msg': twist(0, 0)});
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    print('driving 8 s: $samples samples, $localizations amcl_pose in all; worst difference from TF '
        '${worst.toStringAsFixed(3)} m, ${(worstYaw * 180 / pi).toStringAsFixed(1)}°');
    expect(samples, greaterThan(10));
    expect(worst, lessThan(0.1));
    expect(worstYaw, lessThan(5 * pi / 180));
  });
}
