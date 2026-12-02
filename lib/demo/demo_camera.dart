import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'demo_world.dart';

/// The demo robot's front camera: a small colour picture and a depth image of exactly the same view
/// (an RGB-D camera with aligned depth, like a RealSense), drawn from the map by casting a ray per column.
/// Walls and furniture have heights, so a low sofa shows the wall behind it above.
class DemoCamera {
  DemoCamera(this.world);
  final DemoWorld world;

  static const width = 160, height = 120;
  /// Horizontal field of view 60°.
  static final double fx = (width / 2) / math.tan(30 * math.pi / 180);
  static double get fy => fx;
  static const cx = width / 2, cy = height / 2;
  /// Where the camera sits on the robot (base_link → camera_link) and how far it sees.
  static const mountX = 0.07, mountZ = 0.15, maxRange = 9.0;
  /// Camera height above the floor.
  static const eye = mountZ + 0.010;

  static const _floor = 0xB89B78, _ceiling = 0xF5F3EE;

  /// Renders the view from where the robot is now: rgb8 pixels and depth in metres (NaN = nothing).
  ({Uint8List rgb, Float32List depth}) render() {
    final rgb = Uint8List(width * height * 3);
    final depth = Float32List(width * height)..fillRange(0, width * height, double.nan);
    final camX = world.x + mountX * math.cos(world.yaw), camY = world.y + mountX * math.sin(world.yaw);
    for (var u = 0; u < width; u++) {
      // Column u looks this far left (+) or right (-) of straight ahead.
      final offset = math.atan((cx - u - 0.5) / fx);
      final hits = _hits(camX, camY, world.yaw + offset);
      final cosOff = math.cos(offset);
      for (var v = 0; v < height; v++) {
        final slope = (cy - v - 0.5) / fy; // height gained per metre ahead
        var colour = slope >= 0 ? _ceiling : _floor;
        var z = double.nan;
        if (slope < 0) {
          // The floor: where this pixel's ray reaches the ground.
          final ahead = eye / -slope;
          z = ahead;
          colour = _shade(_floor, ahead);
        }
        for (final h in hits) {
          final ahead = h.distance * cosOff; // depth along the optical axis
          if (slope < 0 && ahead > z) break; // the floor is nearer
          final top = eye + slope * ahead;
          if (top >= 0 && top <= h.material.height) {
            colour = _shade(h.material.rgb, ahead);
            z = ahead;
            break;
          }
        }
        final i = v * width + u;
        rgb[i * 3] = (colour >> 16) & 0xFF;
        rgb[i * 3 + 1] = (colour >> 8) & 0xFF;
        rgb[i * 3 + 2] = colour & 0xFF;
        if (z.isFinite && z <= maxRange) depth[i] = z;
      }
    }
    return (rgb: rgb, depth: depth);
  }

  /// What a ray from ([x], [y]) along [angle] meets, nearest first: low furniture, then what stands
  /// behind it, until something full height (a wall).
  List<({double distance, DemoMaterial material})> _hits(double x, double y, double angle) {
    const step = DemoWorld.resolution / 2;
    final dx = math.cos(angle) * step, dy = math.sin(angle) * step;
    final hits = <({double distance, DemoMaterial material})>[];
    DemoMaterial? inside;
    var px = x, py = y;
    for (var d = step; d <= maxRange; d += step) {
      px += dx;
      py += dy;
      final m = world.materialAt(px, py);
      if (m != null && m != inside) {
        hits.add((distance: d, material: m));
        if (m.height >= 2) break;
      }
      inside = m;
    }
    return hits;
  }

  /// Darker with distance, so depth reads in the picture.
  static int _shade(int rgb, double distance) {
    final k = (1.0 - distance / 14).clamp(0.45, 1.0);
    int ch(int shift) => (((rgb >> shift) & 0xFF) * k).round().clamp(0, 255);
    return (ch(16) << 16) | (ch(8) << 8) | ch(0);
  }

  /// The camera's sensor_msgs/CameraInfo (the same for colour and depth: depth is aligned).
  static Map<String, dynamic> info(Map<String, dynamic> header) => {
        'header': header,
        'height': height,
        'width': width,
        'distortion_model': 'plumb_bob',
        'd': const [0.0, 0.0, 0.0, 0.0, 0.0],
        'k': [fx, 0.0, cx, 0.0, fy, cy, 0.0, 0.0, 1.0],
        'r': const [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
        'p': [fx, 0.0, cx, 0.0, 0.0, fy, cy, 0.0, 0.0, 0.0, 1.0, 0.0],
        'binning_x': 0,
        'binning_y': 0,
        'roi': const {'x_offset': 0, 'y_offset': 0, 'height': 0, 'width': 0, 'do_rectify': false},
      };

  /// sensor_msgs/Image messages as rosbridge sends them (pixel data base64).
  static Map<String, dynamic> colourImage(Map<String, dynamic> header, Uint8List rgb) => {
        'header': header,
        'height': height,
        'width': width,
        'encoding': 'rgb8',
        'is_bigendian': 0,
        'step': width * 3,
        'data': base64Encode(rgb),
      };

  static Map<String, dynamic> depthImage(Map<String, dynamic> header, Float32List depth) => {
        'header': header,
        'height': height,
        'width': width,
        'encoding': '32FC1',
        'is_bigendian': Endian.host == Endian.big ? 1 : 0,
        'step': width * 4,
        'data': base64Encode(depth.buffer.asUint8List(depth.offsetInBytes, depth.lengthInBytes)),
      };
}
