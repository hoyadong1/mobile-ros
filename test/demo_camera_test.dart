import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/camera_projection.dart';
import 'package:ros_tester/demo/demo_camera.dart';
import 'package:ros_tester/demo/demo_connection.dart';
import 'package:ros_tester/demo/demo_world.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/ros_client.dart';
import 'package:ros_tester/ros_image.dart';
import 'package:ros_tester/seen_goal.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  int at(int u, int v) => v * DemoCamera.width + u;

  test('sees the wall ahead at the right depth, the floor below and the ceiling above', () {
    final w = DemoWorld(autoTick: false)..place(-4.0, -1.5, math.pi); // facing the west wall
    final frame = DemoCamera(w).render();
    final wall = -4.0 - DemoCamera.mountX - -4.9; // camera to the wall's inside face
    expect(frame.depth[at(80, 60)], closeTo(wall, 0.05));
    // The bottom row looks at the floor close in front.
    final bottom = frame.depth[at(80, DemoCamera.height - 1)];
    expect(bottom, lessThan(wall));
    expect(bottom, closeTo(DemoCamera.eye / ((DemoCamera.height - 1 + 0.5 - DemoCamera.cy) / DemoCamera.fy), 0.02));
    // The wall is 2.4 m tall: at 0.83 m it fills the top of the picture too.
    expect(frame.depth[at(80, 0)], closeTo(wall, 0.05));
  });

  test('low furniture shows the wall behind it above, in its own colour', () {
    final w = DemoWorld(autoTick: false)..place(-3.6, -1.8, -math.pi / 2); // facing the sofa, then the wall
    final frame = DemoCamera(w).render();
    final low = frame.depth[at(80, 75)], high = frame.depth[at(80, 20)];
    expect(low, lessThan(high), reason: 'the sofa is in front of the wall');
    final i = at(80, 75) * 3;
    final r = frame.rgb[i], b = frame.rgb[i + 2];
    expect(b, greaterThan(r), reason: 'the sofa is blue');
  });

  test("the colour picture is a sensor_msgs/Image the app's camera view decodes", () {
    final w = DemoWorld(autoTick: false);
    final frame = DemoCamera(w).render();
    final msg = DemoCamera.colourImage({'frame_id': 'camera_optical_frame'}, frame.rgb);
    final decoded = decodeRosImage(msg);
    expect(decoded.width, DemoCamera.width);
    expect(decoded.height, DemoCamera.height);
  });

  test('offers a depth camera, so tapping the picture can send the robot there', () async {
    final w = DemoWorld(); // moving on its own, as in the app
    final c = DemoRosConnection(w);
    addTearDown(c.close);
    w.place(-1.5, 2.5, 0); // in the study, facing east: the pillar at (-0.5, 2.5) straight ahead
    final caps = await RobotCapabilities.discover(c);
    final topics = depthTopicsFor('/camera/image_raw', caps);
    expect(topics, (depth: '/camera/depth/image_raw', info: '/camera/depth/camera_info'));
    final found = await SeenGoalFinder(RosClient(c), depthTopic: topics!.depth, infoTopic: topics.info)
        .goalAt(0.5, 0.5);
    expect(found, isNotNull);
    // The pillar's near face is at x = -0.7; the goal stops 0.6 m short of the point seen.
    expect(found!.seen.x, closeTo(-0.7, 0.08));
    expect(found.seen.y, closeTo(2.5, 0.08));
    expect(found.goal.x, closeTo(-1.3, 0.1));
    expect(w.navigator.allowed(found.goal.x, found.goal.y), isTrue);
  });

  test("the collision monitor state goes out for the app's chip", () async {
    final w = DemoWorld(autoTick: false)..place(-4.3, 0, math.pi);
    final c = DemoRosConnection(w);
    addTearDown(c.close);
    final states = <Map<String, dynamic>>[];
    final sub = RosClient(c).subscribe('/collision_monitor_state').listen(states.add);
    for (var i = 0; i < 60; i++) {
      w.command(0.26, 0);
      w.step(0.05);
      if (i % 10 == 0) await Future<void>.delayed(Duration.zero);
    }
    await Future<void>.delayed(Duration.zero);
    expect(states.map((s) => s['action_type']), containsAll([2, 1]));
    expect(states.last['polygon_name'], 'FootprintStop');
    await sub.cancel();
  });

  test('projection helpers agree with the camera model', () {
    final model = CameraModel.fromCameraInfo(DemoCamera.info({'frame_id': 'camera_optical_frame'}))!;
    expect(model.width, DemoCamera.width);
    expect(model.frame, 'camera_optical_frame');
  });
}
