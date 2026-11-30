// ignore_for_file: avoid_print -- progress output is the point of this manual check
// What the robot's depth camera sees, placed on the map: pixels of the depth image, through the camera
// model and the robot's TF, must land on walls and pillars of the map (occupied cells).
//   DISTRO=humble WSL_DISTRO=Ubuntu-22.04 bash scripts/dev-env/sim_live_test.sh tool/live_camera_projection_test.dart
import 'dart:math' as math;
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/camera_projection.dart';
import 'package:ros_tester/ros_client.dart';
import 'package:ros_tester/ros_connection.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');
const cameraNs = String.fromEnvironment('CAMERA', defaultValue: '/intel_realsense_r200_depth');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('live: depth pixels land on the map\'s walls and pillars', timeout: const Timeout(Duration(minutes: 2)), () async {
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final ros = RosClient(c);
    final tree = TfTree3();
    final subs = [
      ros.subscribe('/tf').listen((m) { for (final t in m['transforms'] as List) { tree.add(t as Map); } }),
      ros.subscribe('/tf_static').listen((m) { for (final t in m['transforms'] as List) { tree.add(t as Map); } }),
    ];
    final info = await ros.subscribe('$cameraNs/depth/camera_info').first.timeout(const Duration(seconds: 10));
    final camera = CameraModel.fromCameraInfo(info)!;
    final depth = await ros.subscribe('$cameraNs/depth/image_raw').first.timeout(const Duration(seconds: 10));
    final map = await ros.subscribe('/map').first.timeout(const Duration(seconds: 10));
    await Future<void>.delayed(const Duration(seconds: 2));
    final inMap = tree.lookup('map', camera.frame);
    print('camera ${camera.frame} ${camera.width}x${camera.height} fx ${camera.fx.toStringAsFixed(1)}; in map: ${inMap?.t}');
    expect(inMap, isNotNull, reason: 'TF from map to the camera');

    final mi = map['info'] as Map, mo = (mi['origin'] as Map)['position'] as Map;
    final mw = mi['width'] as int, mh = mi['height'] as int, res = (mi['resolution'] as num).toDouble();
    final data = (map['data'] as List).cast<num>();
    /// Distance from (x, y) to the nearest occupied map cell, searched up to 0.5 m.
    double nearestWall(double x, double y) {
      final ci = ((x - (mo['x'] as num)) / res).floor(), cj = ((y - (mo['y'] as num)) / res).floor();
      var best = double.infinity;
      final r = (0.5 / res).ceil();
      for (var j = cj - r; j <= cj + r; j++) {
        for (var i = ci - r; i <= ci + r; i++) {
          if (i < 0 || j < 0 || i >= mw || j >= mh || data[j * mw + i] < 65) continue;
          final wx = (mo['x'] as num) + (i + 0.5) * res, wy = (mo['y'] as num) + (j + 0.5) * res;
          best = math.min(best, math.sqrt(math.pow(wx - x, 2) + math.pow(wy - y, 2)));
        }
      }
      return best;
    }

    var checked = 0;
    final errors = <double>[];
    for (var u = camera.width ~/ 8; u < camera.width; u += camera.width ~/ 8) {
      final v = (camera.cy).round();
      final d = depthAt(depth, u, v);
      if (d == null || d > 6) continue;
      final p = inMap!.apply(camera.point(u.toDouble(), v.toDouble(), d));
      final e = nearestWall(p.x, p.y);
      checked++;
      errors.add(e);
      print('pixel ($u, $v) depth ${d.toStringAsFixed(2)} m -> map $p; nearest wall ${e.isFinite ? e.toStringAsFixed(2) : '-'} m');
    }
    for (final s in subs) {
      await s.cancel();
    }
    ros.dispose();
    expect(checked, greaterThan(2), reason: 'the camera must see something within 6 m');
    errors.sort();
    final median = errors[errors.length ~/ 2];
    print('median distance to a wall: ${median.toStringAsFixed(2)} m over $checked pixels');
    expect(median, lessThan(0.15));
  });
}
