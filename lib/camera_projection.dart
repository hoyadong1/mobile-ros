import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'map_geometry.dart';

/// A point or direction in 3D (metres).
class Vec3 {
  const Vec3(this.x, this.y, this.z);
  final double x, y, z;
  Vec3 operator +(Vec3 o) => Vec3(x + o.x, y + o.y, z + o.z);
  Vec3 operator -(Vec3 o) => Vec3(x - o.x, y - o.y, z - o.z);
  Vec3 operator *(double s) => Vec3(x * s, y * s, z * s);
  @override
  String toString() => '(${x.toStringAsFixed(2)}, ${y.toStringAsFixed(2)}, ${z.toStringAsFixed(2)})';
}

/// A rotation (unit quaternion).
class Quat {
  const Quat(this.x, this.y, this.z, this.w);
  static const identity = Quat(0, 0, 0, 1);
  final double x, y, z, w;

  Quat operator *(Quat o) => Quat(
    w * o.x + x * o.w + y * o.z - z * o.y,
    w * o.y - x * o.z + y * o.w + z * o.x,
    w * o.z + x * o.y - y * o.x + z * o.w,
    w * o.w - x * o.x - y * o.y - z * o.z);

  Quat get conjugate => Quat(-x, -y, -z, w);

  Vec3 rotate(Vec3 v) {
    final p = this * Quat(v.x, v.y, v.z, 0) * conjugate;
    return Vec3(p.x, p.y, p.z);
  }
}

/// A rigid transform: where a child frame sits in its parent (rotation, then translation).
class Transform3 {
  const Transform3(this.t, this.q);
  static const identity = Transform3(Vec3(0, 0, 0), Quat.identity);
  final Vec3 t;
  final Quat q;

  /// A point given in the child frame, in the parent frame.
  Vec3 apply(Vec3 p) => q.rotate(p) + t;

  /// this ∘ other: [other] is a child of this frame's child.
  Transform3 compose(Transform3 other) => Transform3(apply(other.t), q * other.q);

  static Transform3 fromMessage(Map t) {
    final tr = t['translation'] as Map, r = t['rotation'] as Map;
    double n(Object? v) => (v as num).toDouble();
    return Transform3(Vec3(n(tr['x']), n(tr['y']), n(tr['z'])), Quat(n(r['x']), n(r['y']), n(r['z']), n(r['w'])));
  }
}

/// The robot's frames in 3D from /tf and /tf_static, to place a camera on the map.
class TfTree3 {
  final _parent = <String, (String, Transform3)>{};

  /// Adds a geometry_msgs/TransformStamped.
  void add(Map transform) {
    final parent = TfTree.clean(transform['header']['frame_id'] as String);
    final child = TfTree.clean(transform['child_frame_id'] as String);
    _parent[child] = (parent, Transform3.fromMessage(transform['transform'] as Map));
  }

  /// Where [frame] sits in [root], or null when the chain does not reach it.
  Transform3? lookup(String root, String frame) {
    root = TfTree.clean(root);
    var current = TfTree.clean(frame);
    final chain = <Transform3>[];
    for (var depth = 0; current != root; depth++) {
      final link = _parent[current];
      if (link == null || depth > 32) return null;
      chain.add(link.$2);
      current = link.$1;
    }
    return chain.reversed.fold<Transform3>(Transform3.identity, (acc, t) => acc.compose(t));
  }
}

/// A pinhole camera from sensor_msgs/CameraInfo (K = [fx 0 cx; 0 fy cy; 0 0 1]), in its optical frame
/// (x right, y down, z forward).
class CameraModel {
  const CameraModel({required this.fx, required this.fy, required this.cx, required this.cy,
      required this.width, required this.height, required this.frame});
  final double fx, fy, cx, cy;
  final int width, height;
  final String frame;

  static CameraModel? fromCameraInfo(Map msg) {
    final k = msg['k'] ?? msg['K'];
    if (k is! List || k.length < 9) return null;
    final fx = (k[0] as num).toDouble(), fy = (k[4] as num).toDouble();
    if (fx <= 0 || fy <= 0) return null;
    return CameraModel(fx: fx, fy: fy, cx: (k[2] as num).toDouble(), cy: (k[5] as num).toDouble(),
        width: (msg['width'] as num).toInt(), height: (msg['height'] as num).toInt(),
        frame: TfTree.clean('${(msg['header'] as Map)['frame_id']}'));
  }

  /// The point [depth] metres along the camera's view (z) at pixel ([u], [v]).
  Vec3 point(double u, double v, double depth) => Vec3((u - cx) * depth / fx, (v - cy) * depth / fy, depth);
}

/// Depth in metres at pixel ([u], [v]) of a sensor_msgs/Image depth frame (32FC1 metres or 16UC1
/// millimetres): the median of the valid readings in a small window, so one dropped pixel does not decide.
/// Null when nothing valid is there (too near, too far, or no return).
double? depthAt(Map msg, int u, int v, {int radius = 3}) {
  final width = (msg['width'] as num).toInt(), height = (msg['height'] as num).toInt();
  final encoding = '${msg['encoding']}';
  final data = msg['data'];
  final bytes = data is String ? base64Decode(data) : Uint8List.fromList(List<int>.from(data as List));
  final view = ByteData.sublistView(bytes);
  final big = msg['is_bigendian'] == 1 || msg['is_bigendian'] == true;
  final step = (msg['step'] as num?)?.toInt() ?? width * (encoding == '16UC1' ? 2 : 4);
  final values = <double>[];
  for (var y = math.max(0, v - radius); y <= math.min(height - 1, v + radius); y++) {
    for (var x = math.max(0, u - radius); x <= math.min(width - 1, u + radius); x++) {
      double d;
      if (encoding == '32FC1') {
        d = view.getFloat32(y * step + x * 4, big ? Endian.big : Endian.little);
      } else if (encoding == '16UC1') {
        d = view.getUint16(y * step + x * 2, big ? Endian.big : Endian.little) / 1000.0;
      } else {
        return null;
      }
      if (d.isFinite && d > 0.05) values.add(d);
    }
  }
  if (values.isEmpty) return null;
  values.sort();
  return values[values.length ~/ 2];
}

/// Where to send the robot for what is seen at pixel ([u], [v]): the seen point on the map, and a goal
/// [standoff] metres short of it on the way from [robot], facing it (what is seen is usually something
/// the robot cannot stand on: a box, a chair, a person).
({Pose2D goal, Vec3 seen})? goalFromPixel({required CameraModel camera, required Transform3 cameraInMap,
    required double u, required double v, required double depth, required Pose2D robot, double standoff = 0.6}) {
  final seen = cameraInMap.apply(camera.point(u, v, depth));
  final dx = seen.x - robot.x, dy = seen.y - robot.y;
  final distance = math.sqrt(dx * dx + dy * dy);
  if (distance < 1e-6) return null;
  final yaw = math.atan2(dy, dx);
  final along = math.max(0.0, distance - standoff);
  return (goal: Pose2D(robot.x + math.cos(yaw) * along, robot.y + math.sin(yaw) * along, yaw), seen: seen);
}
