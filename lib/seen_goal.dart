import 'dart:async';
import 'dart:math' as math;
import 'camera_projection.dart';
import 'map_geometry.dart';
import 'robot_capabilities.dart';
import 'ros_client.dart';

/// Why no goal came out of a point in the picture.
enum SeenGoalProblem { noDepthCamera, noDepthThere, notOnMap }

/// The depth image and its camera info for a colour camera topic: the same camera's `depth/image_raw`
/// (or an aligned depth image) next to it. Colour and depth are taken as the same view, which holds for
/// aligned depth and for cameras that publish both from one sensor (the simulation's RealSense); a camera
/// whose depth looks elsewhere would place points wrongly.
({String depth, String info})? depthTopicsFor(String cameraTopic, RobotCapabilities caps) {
  final images = caps.topicsOfType('sensor_msgs/Image');
  final infos = caps.topicsOfType('sensor_msgs/CameraInfo').toSet();
  String up(String name) {
    final i = name.lastIndexOf('/');
    return i <= 0 ? '' : name.substring(0, i);
  }
  final base = up(cameraTopic.replaceFirst(RegExp(r'/compressed$'), '')); // /cam/image_raw -> /cam
  final parent = up(base);                                                 // /cam/color -> /cam
  for (final prefix in [base, parent]) {
    if (prefix.isEmpty) continue;
    for (final depth in ['$prefix/depth/image_raw', '$prefix/aligned_depth_to_color/image_raw', '$prefix/depth/image_rect_raw']) {
      if (!images.contains(depth)) continue;
      final dir = depth.substring(0, depth.lastIndexOf('/'));
      final info = '$dir/camera_info';
      if (infos.contains(info)) return (depth: depth, info: info);
    }
  }
  return null;
}

/// Turns a point the person (or the assistant) picks in the camera picture into a goal on the map.
class SeenGoalFinder {
  SeenGoalFinder(this.ros, {required this.depthTopic, required this.infoTopic, this.standoff = 0.6});

  final RosClient ros;
  final String depthTopic, infoTopic;
  /// How far short of what is seen the robot stops.
  final double standoff;

  /// The goal for the point at ([nu], [nv]) of the picture (0..1 from the left and top), or why there is none.
  Future<({Pose2D goal, Vec3 seen, Pose2D robot})?> goalAt(double nu, double nv,
      {void Function(SeenGoalProblem)? why}) async {
    final tree = TfTree3();
    final subs = [
      for (final topic in ['/tf', '/tf_static'])
        ros.subscribe(topic).listen((m) {
          for (final t in m['transforms'] as List) {
            tree.add(t as Map);
          }
        }, onError: (_) {}),
    ];
    try {
      final info = await ros.subscribe(infoTopic).first.timeout(const Duration(seconds: 5));
      final depth = await ros.subscribe(depthTopic).first.timeout(const Duration(seconds: 5));
      final camera = CameraModel.fromCameraInfo(info);
      if (camera == null) {
        why?.call(SeenGoalProblem.noDepthCamera);
        return null;
      }
      final u = (nu * camera.width).clamp(0, camera.width - 1).toInt(), v = (nv * camera.height).clamp(0, camera.height - 1).toInt();
      final d = depthAt(depth, u, v);
      if (d == null) {
        why?.call(SeenGoalProblem.noDepthThere);
        return null;
      }
      // TF arrives as the robot moves; wait a moment for the chain from the map to the camera.
      Transform3? cameraInMap, base;
      for (var i = 0; i < 20 && (cameraInMap == null || base == null); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        cameraInMap = tree.lookup('map', camera.frame);
        base = tree.lookup('map', 'base_footprint') ?? tree.lookup('map', 'base_link');
      }
      if (cameraInMap == null || base == null) {
        why?.call(SeenGoalProblem.notOnMap);
        return null;
      }
      final q = base.q;
      final robot = Pose2D(base.t.x, base.t.y, math.atan2(2 * (q.w * q.z + q.x * q.y), 1 - 2 * (q.y * q.y + q.z * q.z)));
      final found = goalFromPixel(camera: camera, cameraInMap: cameraInMap, u: u.toDouble(), v: v.toDouble(), depth: d,
          robot: robot, standoff: standoff);
      return found == null ? null : (goal: found.goal, seen: found.seen, robot: robot);
    } on TimeoutException {
      why?.call(SeenGoalProblem.noDepthCamera);
      return null;
    } finally {
      for (final s in subs) {
        await s.cancel();
      }
    }
  }
}
