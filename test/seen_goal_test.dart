import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/seen_goal.dart';
import 'support/fake_ros_connection.dart';

RobotCapabilities caps(Map<String, String> t) => RobotCapabilities(connection: FakeConnection(),
    topics: {'topics': t.keys.toList(), 'types': t.values.toList()});

void main() {
  test('the depth camera next to a colour camera', () {
    final robot = caps({
      '/rs/image_raw': 'sensor_msgs/msg/Image', '/rs/depth/image_raw': 'sensor_msgs/msg/Image',
      '/rs/depth/camera_info': 'sensor_msgs/msg/CameraInfo',
      '/cam/color/image_raw': 'sensor_msgs/msg/Image', '/cam/aligned_depth_to_color/image_raw': 'sensor_msgs/msg/Image',
      '/cam/aligned_depth_to_color/camera_info': 'sensor_msgs/msg/CameraInfo',
    });
    expect(depthTopicsFor('/rs/image_raw', robot), (depth: '/rs/depth/image_raw', info: '/rs/depth/camera_info'));
    expect(depthTopicsFor('/rs/image_raw/compressed', robot)?.depth, '/rs/depth/image_raw');
    expect(depthTopicsFor('/cam/color/image_raw', robot)?.depth, '/cam/aligned_depth_to_color/image_raw');
  });

  test('odd camera names give no depth camera rather than an error (the driving screen must still draw)', () {
    final robot = caps({'/image_raw': 'sensor_msgs/msg/Image'});
    for (final name in ['', 'image_raw', '/image_raw', '/', 'camera']) {
      expect(depthTopicsFor(name, robot), isNull, reason: name);
    }
  });
}
