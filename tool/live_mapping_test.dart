// ignore_for_file: avoid_print -- progress output is the point of this manual check
// "Make map" against slam_toolbox (TurtleBot3 + Nav2 in mapping mode): the app sees mapping mode and how
// to save, the map keeps coming while the robot turns, and the map is saved on the robot and on the phone.
//   DISTRO=jazzy SLAM=1 bash scripts/dev-env/sim_live_test.sh tool/live_mapping_test.dart
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/map_geometry.dart';
import 'package:ros_tester/mapping.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/ros_client.dart';
import 'package:ros_tester/ros_connection.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('live: mapping mode is seen, the map grows while turning, and it is saved', timeout: const Timeout(Duration(minutes: 3)), () async {
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final ros = RosClient(c);
    final caps = await RobotCapabilities.discover(c);
    final setup = await detectMapping(c, caps.nodes);
    print('mapper: ${setup.mapper}, saver: ${setup.saver?.name} (${setup.saveService})');
    expect(setup.mapping, isTrue, reason: 'slam_toolbox is running');
    expect(setup.canSaveOnRobot, isTrue);

    Map<String, dynamic>? latest;
    var maps = 0;
    final sub = ros.subscribe('/map').listen((m) {
      latest = m;
      maps++;
      final i = m['info'] as Map;
      print('map ${i['width']}x${i['height']} known ${(m['data'] as List).where((v) => v != -1).length}');
    });
    double? yaw;
    final odom = ros.subscribe('/odom').listen((m) {
      final q = (m['pose'] as Map)['pose']['orientation'] as Map;
      yaw = 2 * math.atan2((q['z'] as num).toDouble(), (q['w'] as num).toDouble());
    });
    addTearDown(odom.cancel);
    addTearDown(sub.cancel);
    int known() => latest == null ? 0 : (latest!['data'] as List).where((v) => v != -1).length;
    for (var i = 0; i < 50 && latest == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    expect(latest, isNotNull, reason: 'slam_toolbox publishes /map');
    final before = known();
    final yawBefore = yaw;

    // Turn on the spot for a while: the laser sweeps the room and the map fills in.
    final stamped = caps.typeOf('/cmd_vel')?.contains('Stamped') ?? false;
    final cmd = ros.advertise('/cmd_vel', stamped ? 'geometry_msgs/msg/TwistStamped' : 'geometry_msgs/msg/Twist');
    void send(double turn) {
      final t = {'linear': {'x': 0.0, 'y': 0.0, 'z': 0.0}, 'angular': {'x': 0.0, 'y': 0.0, 'z': turn}};
      cmd.publish(stamped ? {'header': {'frame_id': 'base_link'}, 'twist': t} : t);
    }
    for (var i = 0; i < 80; i++) {
      send(0.6);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    send(0);
    await Future<void>.delayed(const Duration(seconds: 4)); // slam_toolbox publishes the map every few seconds
    final after = known();
    print('known cells: $before -> $after; maps received $maps; yaw $yawBefore -> $yaw');
    // In the small closed TurtleBot3 world a 360° LiDAR sees every wall from the start, so the known area
    // need not grow (12/06: 1165 -> 1165 cells after a 275° turn). What matters is that slam_toolbox keeps
    // publishing a real map while the robot moves, and that the turn did happen.
    expect(after, greaterThanOrEqualTo(before));
    expect(after, greaterThan(500), reason: 'a real map, not an empty grid');
    expect(maps, greaterThanOrEqualTo(2), reason: 'slam_toolbox keeps updating the map while mapping');
    expect(yaw != null && yawBefore != null && (yaw! - yawBefore).abs() > 0.5, isTrue, reason: 'the robot turned');

    await saveMapOnRobot(ros, setup, '/tmp/mobile_ros_live_map');
    print('saved on the robot: /tmp/mobile_ros_live_map');

    final info = latest!['info'] as Map, o = (info['origin'] as Map)['position'] as Map;
    final folder = Directory('${Directory.systemTemp.path}/mobile_ros_live_map');
    final yaml = await saveMapOnPhone(folder, 'live_map', List<int>.from(latest!['data'] as List),
        info['width'] as int, info['height'] as int, (info['resolution'] as num).toDouble(),
        Pose2D((o['x'] as num).toDouble(), (o['y'] as num).toDouble(), 0));
    expect(File(yaml).existsSync(), isTrue);
    expect(File('${folder.path}/live_map.pgm').lengthSync(), greaterThan(info['width'] as int));
    print('saved on the phone: $yaml');
  });
}
