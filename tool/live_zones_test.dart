// ignore_for_file: avoid_print -- progress output is the point of this manual check
// Zones drawn in the app reach Nav2's keepout and speed filters: a keepout rectangle becomes lethal cells in
// the global costmap, and a slow zone where the robot stands makes the speed filter publish its limit.
//   FILTERS=1 DISTRO=jazzy bash scripts/dev-env/sim_live_test.sh tool/live_zones_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/map_geometry.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_support.dart';
import 'package:ros_tester/ros_client.dart';
import 'package:ros_tester/ros_connection.dart';
import 'package:ros_tester/zones.dart';
import 'package:shared_preferences/shared_preferences.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('live: keepout becomes lethal in the global costmap; a slow zone limits the speed',
      timeout: const Timeout(Duration(minutes: 2)), () async {
    // ignore: invalid_use_of_visible_for_testing_member -- no plugin in a flutter test run
    SharedPreferences.setMockInitialValues({});
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final ros = RosClient(c);
    final support = RobotSupport.from(await RobotCapabilities.discover(c));
    print('filter info topics: ${support.costmapFilterInfo}');
    expect(support.hasZoneFilters, isTrue, reason: 'run the simulation with FILTERS=1');

    final map = await ros.subscribe('/map').first.timeout(const Duration(seconds: 10));
    final info = map['info'] as Map, o = (info['origin'] as Map)['position'] as Map;
    final grid = (width: info['width'] as int, height: info['height'] as int, resolution: (info['resolution'] as num).toDouble(),
        origin: Pose2D((o['x'] as num).toDouble(), (o['y'] as num).toDouble(), 0), frame: 'map');
    final amcl = await ros.subscribe('/amcl_pose').first.timeout(const Duration(seconds: 10));
    final p = ((amcl['pose'] as Map)['pose'] as Map)['position'] as Map;
    final robot = Pose2D((p['x'] as num).toDouble(), (p['y'] as num).toDouble(), 0);
    print('robot at ${robot.x.toStringAsFixed(2)}, ${robot.y.toStringAsFixed(2)}');

    final book = ZoneBook('live')..addListener(() {});
    final sync = ZoneSync(ros, book, infoTopics: support.costmapFilterInfo)..setGrid(grid);
    sync.start();
    for (var i = 0; i < 50 && (sync.keepout == null || sync.speed == null); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    print('keepout ${sync.keepout?.maskTopic}, speed ${sync.speed?.maskTopic} (type ${sync.speed?.type})');
    expect(sync.supports(ZoneKind.keepout), isTrue);
    expect(sync.supports(ZoneKind.slow), isTrue);

    final limits = <Map<String, dynamic>>[];
    final limitSub = ros.subscribe('/speed_limit').listen(limits.add);
    // A keepout square 1.5 m in front of the robot, and a 30% zone where it stands.
    const keepout = Zone(ZoneKind.keepout, 0, -0.3, 0.6, 0.3);
    final keep = Zone(ZoneKind.keepout, robot.x + keepout.x0 + 1.2, robot.y + keepout.y0, robot.x + keepout.x1 + 1.2, robot.y + keepout.y1);
    final slow = Zone(ZoneKind.slow, robot.x - 0.5, robot.y - 0.5, robot.x + 0.5, robot.y + 0.5, percent: 30);
    await book.add(keep);
    await book.add(slow);

    Map<String, dynamic>? costmap;
    var lethal = 0, inside = 0;
    for (var attempt = 0; attempt < 20; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 1));
      costmap = await ros.subscribe('/global_costmap/costmap').first.timeout(const Duration(seconds: 5));
      final ci = costmap['info'] as Map, co = (ci['origin'] as Map)['position'] as Map;
      final w = ci['width'] as int, res = (ci['resolution'] as num).toDouble();
      final data = costmap['data'] as List;
      lethal = 0;
      inside = 0;
      for (var j = 0; j < (ci['height'] as int); j++) {
        for (var i = 0; i < w; i++) {
          final x = (co['x'] as num) + (i + 0.5) * res, y = (co['y'] as num) + (j + 0.5) * res;
          if (!keep.contains(x.toDouble(), y.toDouble())) continue;
          inside++;
          if ((data[j * w + i] as num) >= 99) lethal++;
        }
      }
      if (inside > 0 && lethal == inside && limits.isNotEmpty) break;
    }
    await limitSub.cancel();
    print('keepout: $lethal of $inside cells lethal in the global costmap; speed limits heard: $limits');
    expect(inside, greaterThan(0));
    expect(lethal, inside);
    expect(limits.last['percentage'], isTrue);
    expect((limits.last['speed_limit'] as num).toDouble(), closeTo(30, 0.5));

    // Removing the zones clears both.
    await book.remove(keep);
    await book.remove(slow);
    await Future<void>.delayed(const Duration(seconds: 3));
    sync.dispose();
    ros.dispose();
  });
}
