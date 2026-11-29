import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_summary.dart';
import 'package:ros_tester/robot_support.dart';
import 'support/fake_ros_connection.dart';

RobotCapabilities caps(Map<String, String> topics, {List<String> actions = const [], List<String> services = const [],
    String? distro}) => RobotCapabilities(connection: FakeConnection(),
  topics: {'topics': topics.keys.toList(), 'types': topics.values.toList()},
  actionServers: actions, services: services, distro: distro);

/// A discovery snapshot recorded from a real robot (tool/record_robot_support_test.dart).
RobotCapabilities recorded(String name) {
  final j = jsonDecode(File('test/fixtures/robots/$name.json').readAsStringSync()) as Map<String, dynamic>;
  List<String> list(String k) => [for (final v in j[k] as List) '$v'];
  return RobotCapabilities(connection: FakeConnection(), topics: {'topics': list('topics'), 'types': list('types')},
      actionServers: list('actionServers'), nodes: list('nodes'), services: list('services'), distro: j['distro'] as String?);
}

void main() {
  test('a TwistStamped command topic is driven stamped, a Twist one plain', () {
    expect(RobotSupport.from(caps({'/cmd_vel': 'geometry_msgs/msg/TwistStamped', '/odom': 'nav_msgs/msg/Odometry'}))
        .commandStamped, isTrue);
    final plain = RobotSupport.from(caps({'/cmd_vel': 'geometry_msgs/msg/Twist'}));
    expect(plain.commandTopic, '/cmd_vel');
    expect(plain.commandStamped, isFalse);
  });

  test('the distribution is named when the robot says, never guessed', () {
    expect(RobotSupport.from(caps({}, distro: 'jazzy')).rosLabel, 'ROS 2 Jazzy');
    expect(RobotSupport.from(caps({})).rosLabel, 'ROS 2');
    expect(RobotSummary.from(caps({'/cmd_vel': 'geometry_msgs/msg/Twist'}, distro: 'lyrical')).ros, 'ROS 2 Lyrical');
  });

  test("in a namespace only the robot's own Nav2 parts count", () {
    final all = caps({
      '/robot1/cmd_vel': 'geometry_msgs/msg/Twist', '/robot1/odom': 'nav_msgs/msg/Odometry',
      '/robot2/cmd_vel': 'geometry_msgs/msg/TwistStamped', '/robot2/odom': 'nav_msgs/msg/Odometry',
      '/robot2/collision_monitor_state': 'nav2_msgs/msg/CollisionMonitorState',
    }, actions: ['/robot1/navigate_to_pose', '/robot2/navigate_to_pose', '/robot2/dock_robot'],
        services: ['/robot2/local_costmap/clear_entirely_local_costmap']);
    final one = RobotSupport.from(all.scoped('/robot1', all.robotNamespaces()));
    expect(one.commandTopic, '/robot1/cmd_vel');
    expect(one.commandStamped, isFalse);
    expect(one.navigateToPose, '/robot1/navigate_to_pose');
    expect(one.canDock, isFalse);
    expect(one.collisionMonitor, isNull);
    expect(one.navTools.canClearCostmaps, isFalse);
    final two = RobotSupport.from(all.scoped('/robot2', all.robotNamespaces()));
    expect(two.commandStamped, isTrue);
    expect(two.dock, '/robot2/dock_robot');
    expect(two.collisionMonitor, '/robot2/collision_monitor_state');
    expect(two.navTools.clearLocal, '/robot2/local_costmap/clear_entirely_local_costmap');
  });

  test('summary lists patrol, docking, collision monitor and diagnostics only when found', () {
    final s = RobotSummary.from(caps({'/cmd_vel': 'geometry_msgs/msg/TwistStamped', '/diagnostics': 'diagnostic_msgs/msg/DiagnosticArray'},
        actions: ['/follow_waypoints']));
    expect(s.has('patrol'), isTrue);
    expect(s.has('diagnostics'), isTrue);
    expect(s.has('docking'), isFalse);
    expect(s.feature('drive')!.topics, ['/cmd_vel (TwistStamped)']);
  });

  // Real robots, one recording each. What every TurtleBot3 + Nav2 simulation has in common, and where the
  // distributions differ: the command type (Twist until Jazzy, TwistStamped from Kilted) and docking (Jazzy on).
  final expectations = <String, Map<String, Object?>>{
    'tb3_nav2_humble': {'ros': 'ROS 2 Humble', 'commandStamped': false, 'dock': null, 'collisionMonitor': null},
    'tb3_nav2_jazzy': {'ros': 'ROS 2 Jazzy', 'commandStamped': false, 'dock': '/dock_robot', 'undock': '/undock_robot',
      'collisionMonitor': '/collision_monitor_state'},
    'tb3_nav2_lyrical': {'ros': 'ROS 2 Lyrical', 'commandStamped': true, 'dock': '/dock_robot',
      'collisionMonitor': '/collision_monitor_state'},
  };
  for (final file in Directory('test/fixtures/robots').existsSync()
      ? (Directory('test/fixtures/robots').listSync().whereType<File>().toList()..sort((a, b) => a.path.compareTo(b.path)))
      : <File>[]) {
    final name = file.uri.pathSegments.last.replaceAll('.json', '');
    test('recorded robot $name', () {
      final support = RobotSupport.from(recorded(name));
      final found = support.toJson();
      expect(support.commandTopic, '/cmd_vel');
      expect(support.hasNav2, isTrue, reason: 'every recording is a Nav2 robot');
      expect(support.canPatrol, isTrue);
      expect(support.navTools.canClearCostmaps, isTrue);
      expect(support.localCostmap, isNotNull);
      expect(support.globalCostmap, isNotNull);
      expect(support.behaviorTreeLog, isNotNull);
      expect(support.localizationPose, '/amcl_pose', reason: 'the small maps place the robot without /tf');
      for (final e in (expectations[name] ?? const {}).entries) {
        expect(found[e.key], e.value, reason: '$name: ${e.key}');
      }
    });
  }
  test('every recording has expectations', () {
    final dir = Directory('test/fixtures/robots');
    final names = dir.existsSync()
        ? [for (final f in dir.listSync().whereType<File>()) f.uri.pathSegments.last.replaceAll('.json', '')] : <String>[];
    expect(names.where((n) => !expectations.containsKey(n)), isEmpty);
  });
}
