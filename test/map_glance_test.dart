import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ros_tester/map_glance.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_profile.dart';
import 'package:ros_tester/ros_connection.dart';

import 'support/fake_ros_connection.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  FakeConnection robot(List<(String, String)> topics) => FakeConnection()
    ..serviceResponses['/rosapi/topics'] = {'topics': [for (final t in topics) t.$1], 'types': [for (final t in topics) t.$2]};

  test('cameras: the chosen one first, compressed colour streams, raw ones without a compressed twin, no depth', () async {
    final r = robot([
      ('/front/image_raw', 'sensor_msgs/msg/Image'), ('/front/image_raw/compressed', 'sensor_msgs/msg/CompressedImage'),
      ('/rear/image_raw', 'sensor_msgs/msg/Image'), ('/camera/depth/image_raw', 'sensor_msgs/msg/Image'),
      ('/camera/depth/image_raw/compressedDepth', 'sensor_msgs/msg/CompressedImage')]);
    final caps = await RobotCapabilities.discover(r);
    expect(cameraTopics(caps, preferred: '/rear/image_raw'), ['/rear/image_raw', '/front/image_raw/compressed']);
    expect(cameraTopics(caps), ['/front/image_raw/compressed', '/rear/image_raw']);
  });

  testWidgets('battery, speed and the nearest obstacle show; a swipe goes to the next camera; closing leaves a button',
      (tester) async {
    final r = robot([('/battery_state', 'sensor_msgs/msg/BatteryState'), ('/odom', 'nav_msgs/msg/Odometry'),
      ('/scan', 'sensor_msgs/msg/LaserScan'), ('/a/compressed', 'sensor_msgs/msg/CompressedImage'),
      ('/b/compressed', 'sensor_msgs/msg/CompressedImage')]);
    final images = FakeConnection();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Align(alignment: Alignment.topLeft, child: MapGlance(
        connection: r, ip: 'robot', port: '9090', connectionFactory: (_, _) => images,
        capabilities: () => RobotCapabilities.discover(r), profile: RobotProfile.defaults(DriveType.differential))))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    void publish(String topic, Map<String, dynamic> msg) => r.events.add({'op': 'publish', 'topic': topic, 'msg': msg});
    publish('/battery_state', {'voltage': 11.1, 'percentage': 0.72, 'power_supply_status': 2});
    publish('/odom', {'twist': {'twist': {'linear': {'x': 0.3, 'y': 0.4, 'z': 0.0}}}});
    publish('/scan', {'range_min': 0.1, 'range_max': 10.0, 'ranges': [3.0, 0.05, 1.25, double.infinity]});
    await tester.pump();
    expect(find.text('72 %'), findsOneWidget);
    expect(find.text('0.50 m/s'), findsOneWidget);
    expect(find.text('1.25 m'), findsOneWidget, reason: 'readings below range_min are not obstacles');

    List<String> subscribed() => [for (final m in images.sent) if (m['op'] == 'subscribe') '${m['topic']}'];
    expect(subscribed().last, '/a/compressed');
    await tester.fling(find.byKey(const Key('glance-camera')), const Offset(-200, 0), 800);
    await tester.pump();
    expect(subscribed().last, '/b/compressed', reason: 'swiped to the next camera');

    await tester.tap(find.byKey(const Key('glance-camera-close')));
    await tester.pump();
    expect(find.byKey(const Key('glance-camera')), findsNothing);
    expect(find.byKey(const Key('glance-camera-open')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a robot without these sensors or cameras shows nothing', (tester) async {
    final r = robot([('/chatter', 'std_msgs/msg/String')]);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MapGlance(connection: r, ip: 'robot', port: '9090',
        connectionFactory: (_, _) => RosConnection('robot', '9090'), capabilities: () => RobotCapabilities.discover(r)))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    expect(find.byType(Icon), findsNothing);
  });
}
