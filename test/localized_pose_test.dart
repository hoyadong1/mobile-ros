import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/localized_pose.dart';
import 'package:ros_tester/map_geometry.dart';

Map<String, dynamic> _q(double yaw) => {'x': 0.0, 'y': 0.0, 'z': sin(yaw / 2), 'w': cos(yaw / 2)};
Map<String, dynamic> _stamp(double t) => {'sec': t.floor(), 'nanosec': ((t - t.floor()) * 1e9).round()};

Map<String, dynamic> odom(double t, double x, double y, double yaw) => {
  'header': {'frame_id': 'odom', 'stamp': _stamp(t)}, 'child_frame_id': 'base_footprint',
  'pose': {'pose': {'position': {'x': x, 'y': y, 'z': 0.0}, 'orientation': _q(yaw)}},
};
Map<String, dynamic> amcl(double t, double x, double y, double yaw) => {
  'header': {'frame_id': 'map', 'stamp': _stamp(t)},
  'pose': {'pose': {'position': {'x': x, 'y': y, 'z': 0.0}, 'orientation': _q(yaw)}},
};

void expectPose(Pose2D? p, double x, double y, double yaw) {
  expect(p, isNotNull);
  expect(p!.x, closeTo(x, 1e-6));
  expect(p.y, closeTo(y, 1e-6));
  expect(normalizeAngle(p.yaw - yaw), closeTo(0, 1e-6));
}

void main() {
  test('inverse undoes a pose', () {
    const p = Pose2D(1.5, -2, 0.7);
    expectPose(p.compose(inverse(p)), 0, 0, 0);
    expectPose(inverse(p).compose(p), 0, 0, 0);
  });

  test('nothing to show until localization has spoken', () {
    final l = LocalizedPose()..onOdometry(odom(10, 1, 0, 0));
    expect(l.pose, isNull);
  });

  test('odometry carries the localized pose on between updates', () {
    // The map frame is the odometry frame turned 90° and moved to (2, 3).
    const mapToOdom = Pose2D(2, 3, pi / 2);
    final l = LocalizedPose();
    for (var i = 0; i <= 10; i++) {
      l.onOdometry(odom(10 + i * 0.1, i * 0.1, 0, 0));
    }
    final at = mapToOdom.compose(const Pose2D(1.0, 0, 0));
    l.onLocalization(amcl(11, at.x, at.y, at.yaw));
    expectPose(l.pose, 2, 4, pi / 2); // odometry (1, 0) seen from the map
    l.onOdometry(odom(11.5, 1.5, 0, 0));
    expectPose(l.pose, 2, 4.5, pi / 2);
  });

  test('a late update is matched with the odometry of its own moment', () {
    final l = LocalizedPose();
    for (var i = 0; i <= 20; i++) {
      l.onOdometry(odom(20 + i * 0.1, i * 0.1, 0, 0)); // driving 1 m/s along x
    }
    // AMCL says where the robot was at t=20.5 (odometry 0.5) only now, at t=22: map == odom here.
    l.onLocalization(amcl(20.5, 0.5, 0, 0));
    expectPose(l.pose, 2.0, 0, 0); // not pulled back to 0.5
  });

  test("AMCL's stored pose arriving before any odometry is used once odometry comes", () {
    final l = LocalizedPose()..onLocalization(amcl(5, 3, 1, 0));
    expect(l.pose, isNull);
    l.onOdometry(odom(60, 0.2, 0, 0)); // much later: the robot has not moved since AMCL's last update
    expectPose(l.pose, 3, 1, 0);
    l.onOdometry(odom(60.5, 0.7, 0, 0));
    expectPose(l.pose, 3.5, 1, 0);
  });

  test('stamps in ROS 1 spelling', () {
    expect(LocalizedPose.stampOf({'header': {'stamp': {'secs': 3, 'nsecs': 500000000}}}), 3.5);
    expect(LocalizedPose.stampOf({'header': {}}), isNull);
  });
}
