import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/camera_projection.dart';
import 'package:ros_tester/map_geometry.dart';

Map<String, dynamic> tf(String parent, String child, List<double> t, List<double> q) => {
  'header': {'frame_id': parent}, 'child_frame_id': child,
  'transform': {'translation': {'x': t[0], 'y': t[1], 'z': t[2]}, 'rotation': {'x': q[0], 'y': q[1], 'z': q[2], 'w': q[3]}},
};

void main() {
  // A camera 0.2 m above the base, looking along the base's x: its optical frame (z forward, x right,
  // y down) is the standard rotation (-0.5, 0.5, -0.5, 0.5) from a body frame.
  final tree = TfTree3()
    ..add(tf('map', 'base_link', [1, 2, 0], [0, 0, math.sin(math.pi / 4), math.cos(math.pi / 4)])) // facing +y
    ..add(tf('base_link', 'camera_link', [0.1, 0, 0.2], [0, 0, 0, 1]))
    ..add(tf('camera_link', 'camera_optical', [0, 0, 0], [-0.5, 0.5, -0.5, 0.5]));
  const camera = CameraModel(fx: 500, fy: 500, cx: 320, cy: 240, width: 640, height: 480, frame: 'camera_optical');

  test('the image centre at 2 m depth is 2 m ahead of the camera on the map', () {
    final inMap = tree.lookup('map', 'camera_optical')!;
    final p = inMap.apply(camera.point(320, 240, 2));
    // Robot at (1, 2) facing +y; camera 0.1 m ahead and 0.2 m up: centre ray hits (1, 2 + 0.1 + 2, 0.2).
    expect(p.x, closeTo(1, 1e-9));
    expect(p.y, closeTo(4.1, 1e-9));
    expect(p.z, closeTo(0.2, 1e-9));
  });

  test('a pixel right of centre lies to the right of the robot', () {
    final p = tree.lookup('map', 'camera_optical')!.apply(camera.point(420, 240, 2));
    expect(p.x, closeTo(1 + 100 * 2 / 500, 1e-9), reason: 'facing +y, right is +x');
  });

  test('the goal stops short of what is seen, facing it', () {
    final r = goalFromPixel(camera: camera, cameraInMap: tree.lookup('map', 'camera_optical')!, u: 320, v: 240, depth: 2,
        robot: const Pose2D(1, 2, math.pi / 2), standoff: 0.6)!;
    expect(r.goal.x, closeTo(1, 1e-9));
    expect(r.goal.y, closeTo(2 + 2.1 - 0.6, 1e-9));
    expect(r.goal.yaw, closeTo(math.pi / 2, 1e-9));
  });

  test('depth: median of a window, millimetres for 16UC1, nothing where there is no return', () {
    final f = ByteData(4 * 4 * 4);
    for (var i = 0; i < 16; i++) {
      f.setFloat32(i * 4, i == 5 ? double.nan : 1.5, Endian.little);
    }
    final msg32 = {'width': 4, 'height': 4, 'encoding': '32FC1', 'step': 16, 'is_bigendian': 0,
      'data': base64Encode(f.buffer.asUint8List())};
    expect(depthAt(msg32, 1, 1), 1.5);
    final m = ByteData(4 * 4 * 2);
    for (var i = 0; i < 16; i++) {
      m.setUint16(i * 2, 2500, Endian.little);
    }
    expect(depthAt({'width': 4, 'height': 4, 'encoding': '16UC1', 'step': 8, 'data': base64Encode(m.buffer.asUint8List())}, 2, 2), 2.5);
    final empty = ByteData(16 * 4);
    expect(depthAt({'width': 4, 'height': 4, 'encoding': '32FC1', 'step': 16, 'data': base64Encode(empty.buffer.asUint8List())}, 1, 1),
        isNull);
  });

  test('camera info: K gives the focal lengths and centre', () {
    final c = CameraModel.fromCameraInfo({'header': {'frame_id': '/cam'}, 'width': 640, 'height': 480,
      'k': [525.0, 0, 319.5, 0, 525.0, 239.5, 0, 0, 1]})!;
    expect(c.fx, 525);
    expect(c.cy, 239.5);
    expect(c.frame, 'cam');
  });
}
