
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/demo/demo_connection.dart';
import 'package:ros_tester/demo/demo_world.dart';
import 'package:ros_tester/drive_command.dart';
import 'package:ros_tester/robot_session.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_support.dart';
import 'package:ros_tester/ros_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late DemoWorld world;
  late DemoRosConnection connection;
  setUp(() {
    world = DemoWorld(autoTick: false);
    connection = DemoRosConnection(world);
  });
  tearDown(() => connection.close());

  Future<void> steps(int n) async {
    for (var i = 0; i < n; i++) {
      world.step(0.05);
    }
    await Future<void>.delayed(Duration.zero);
  }

  test('describes itself as a TurtleBot3 with a map on ROS 2 Jazzy', () async {
    final caps = await RobotCapabilities.discover(connection);
    expect(caps.distro, 'jazzy');
    expect(caps.topicsOfType('nav_msgs/OccupancyGrid'), contains('/map'));
    expect(await caps.pick('nav_msgs/OccupancyGrid', 'map'), '/map');
    expect(caps.topicsOfType('sensor_msgs/LaserScan'), ['/scan']);
    expect(caps.urdfNames.values, ['demo_turtlebot']);
    final support = RobotSupport.from(caps);
    expect(support.commandTopic, '/cmd_vel');
    expect(support.localizationPose, '/amcl_pose');
  });

  test('a new subscriber gets the map at once, as a latched topic', () async {
    final ros = RosClient(connection);
    final map = await ros.subscribe('/map').first.timeout(const Duration(seconds: 1));
    expect(map['info']['width'], DemoWorld.width);
    expect(map['info']['resolution'], DemoWorld.resolution);
    expect((map['data'] as List).length, DemoWorld.width * DemoWorld.height);
    expect((map['data'] as List).where((v) => v == 100), isNotEmpty);
  });

  test('streams odometry and the laser at their rates, and stops after unsubscribing', () async {
    final ros = RosClient(connection);
    final odom = <Map<String, dynamic>>[], scans = <Map<String, dynamic>>[];
    final a = ros.subscribe('/odom').listen(odom.add), b = ros.subscribe('/scan').listen(scans.add);
    await steps(20); // one second
    expect(odom.length, 20);
    expect(scans.length, 10);
    expect(scans.first['ranges'], hasLength(DemoWorld.scanBeams));
    await a.cancel();
    await b.cancel();
    await steps(20);
    expect(odom.length, 20);
    expect(scans.length, 10);
  });

  test('a throttled and an unthrottled subscriber on one connection both get every message', () async {
    final ros = RosClient(connection);
    final fast = <Map<String, dynamic>>[], slow = <Map<String, dynamic>>[];
    final a = ros.subscribe('/odom').listen(fast.add), b = ros.subscribe('/odom', throttleRate: 500).listen(slow.add);
    await steps(20);
    expect(fast.length, 20, reason: 'the unthrottled subscriber decides, as with rosbridge on one socket');
    await a.cancel();
    await b.cancel();
  });

  test('honours throttle_rate', () async {
    final ros = RosClient(connection);
    final odom = <Map<String, dynamic>>[];
    final sub = ros.subscribe('/odom', throttleRate: 500).listen(odom.add);
    await steps(40); // two seconds
    expect(odom.length, inInclusiveRange(4, 5));
    await sub.cancel();
  });

  test('velocity commands drive the robot, and odometry and AMCL follow', () async {
    final ros = RosClient(connection);
    final poses = <Map<String, dynamic>>[];
    final sub = ros.subscribe('/amcl_pose').listen(poses.add);
    for (var i = 0; i < 40; i++) {
      connection.send({'op': 'publish', 'topic': '/cmd_vel', 'msg': {
        'linear': {'x': 0.2, 'y': 0, 'z': 0}, 'angular': {'x': 0, 'y': 0, 'z': 0}}});
      await steps(1);
    }
    expect(world.x, greaterThan(DemoWorld.start.x + 0.2));
    final odom = <Map<String, dynamic>>[];
    final odomSub = ros.subscribe('/odom').listen(odom.add);
    await steps(1);
    // Odometry counts from where the robot started (facing +x), AMCL is the pose on the map.
    expect(odom.last['pose']['pose']['position']['x'], closeTo(world.x - DemoWorld.start.x, 1e-9));
    final last = poses.last['pose']['pose']['position'];
    expect(last['x'], closeTo(world.x, 0.06));
    await sub.cancel();
    await odomSub.cancel();
  });

  test('a TwistStamped command drives it too', () async {
    for (var i = 0; i < 20; i++) {
      connection.send({'op': 'publish', 'topic': 'cmd_vel', 'msg': {'header': {}, 'twist': {
        'linear': {'x': 0, 'y': 0, 'z': 0}, 'angular': {'x': 0, 'y': 0, 'z': 1.0}}}});
      await steps(1);
    }
    expect(world.turned, greaterThan(0.5));
  });

  test('answers service calls sent as rosbridge messages, and refuses unknown services', () async {
    final answers = <Map<String, dynamic>>[];
    final sub = connection.messages.where((m) => m['op'] == 'service_response').listen(answers.add);
    connection.send({'op': 'call_service', 'id': 'a', 'service': '/rosapi/get_ros_version'});
    connection.send({'op': 'call_service', 'id': 'b', 'service': '/nope'});
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(answers.firstWhere((m) => m['id'] == 'a')['values'], {'version': 2, 'distro': 'jazzy'});
    expect(answers.firstWhere((m) => m['id'] == 'b')['result'], false);
    await expectLater(connection.call('/nope'), throwsStateError);
    await sub.cancel();
  });

  test('gives message definitions from the bundled list', () async {
    final details = await connection.call('/rosapi/message_details', {'type': 'geometry_msgs/msg/Twist'});
    final typedefs = details['typedefs'] as List;
    expect(typedefs.map((t) => t['type']), contains('geometry_msgs/Twist'));
  });

  test('connections share one robot; closing one leaves the other working', () async {
    final second = DemoRosConnection(world);
    final ros = RosClient(second);
    final odom = <Map<String, dynamic>>[];
    final sub = ros.subscribe('/odom').listen(odom.add);
    connection.close();
    expect(connection.isClosed, isTrue);
    expect(() => connection.send({'op': 'subscribe', 'topic': '/odom'}), throwsStateError);
    await steps(5);
    expect(odom, hasLength(5));
    await sub.cancel();
    second.close();
  });

  test("the app's own drive controller moves the demo robot, as it would a real one", () async {
    // ignore: invalid_use_of_visible_for_testing_member -- no plugin in a flutter test run
    SharedPreferences.setMockInitialValues({});
    final live = DemoWorld(); // moving on its own, as in the app
    final c = DemoRosConnection(live);
    final session = RobotSession(connection: c, ip: DemoRosConnection.host, port: '0');
    await session.prepare();
    expect(session.drive.profile?.commandTopic, '/cmd_vel');
    final ran = await session.drive.driveFor(const DriveCommand(linearX: 0.2), const Duration(seconds: 1));
    expect(ran, isTrue);
    expect(live.travelled, greaterThan(0.1));
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(live.linear, 0, reason: 'stopped after the drive');
    session.dispose();
    c.close();
  });
}
