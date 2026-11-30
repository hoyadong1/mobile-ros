import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/agent/agent.dart';
import 'package:ros_tester/agent/fleet_agent.dart';
import 'package:ros_tester/agent/nearest_robot.dart';
import 'package:ros_tester/agent/skill.dart';
import 'package:ros_tester/map_geometry.dart';
import 'package:ros_tester/robot_session.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_ros_connection.dart';

class _Plan extends AgentBackend {
  _Plan(this.calls);
  final List<SkillCall> calls;
  @override
  String get name => 'test';
  @override
  Future<AgentPlan> plan(AgentRequest request) async => AgentPlan(calls: calls);
}

Map<String, dynamic> _pose(double x, double y) => {'header': {'frame_id': 'map'},
  'pose': {'pose': {'position': {'x': x, 'y': y, 'z': 0.0}, 'orientation': {'x': 0.0, 'y': 0.0, 'z': 0.0, 'w': 1.0}}}};

void main() {
  test('the nearest robot with a known position wins; unknown positions are passed over', () {
    const target = Pose2D(5, 0, 0);
    expect(nearestRobot([
      (robot: 'a', at: const Pose2D(0, 0, 0), target: target),
      (robot: 'b', at: const Pose2D(4, 1, 0), target: target),
      (robot: 'c', at: null, target: target),
    ]), 'b');
    expect(nearestRobot([(robot: 'c', at: null, target: target)]), isNull, reason: 'no position known: the person picks');
    expect(nearestRobot([]), isNull);
  });

  test('a fleet trip for "nearest" goes to the free robot closest to the goal', () async {
    SharedPreferences.setMockInitialValues({});
    final names = ['robot1', 'robot2'];
    final connection = FakeConnection()..serviceResponses['/rosapi/topics'] = {
      'topics': [for (final n in names) ...['/$n/cmd_vel', '/$n/odom', '/$n/goal_pose', '/$n/amcl_pose']],
      'types': [for (final _ in names) ...['geometry_msgs/msg/Twist', 'nav_msgs/msg/Odometry',
        'geometry_msgs/msg/PoseStamped', 'geometry_msgs/msg/PoseWithCovarianceStamped']],
    };
    // AMCL's stored pose, as rosbridge hands it over on subscribing: robot1 at (0, 0), robot2 at (4, 0).
    final where = {'/robot1/amcl_pose': _pose(0, 0), '/robot2/amcl_pose': _pose(4, 0)};
    final timer = Timer.periodic(const Duration(milliseconds: 20), (_) {
      for (final m in connection.sent.where((m) => m['op'] == 'subscribe' && where.containsKey(m['topic']))) {
        connection.events.add({'op': 'publish', 'topic': m['topic'], 'msg': where[m['topic']]});
      }
    });
    addTearDown(timer.cancel);
    final sessions = [for (final n in names) RobotSession(connection: connection, ip: 'robot', port: '9090', namespace: '/$n')];
    final agent = FleetAgent(sessions, _Plan(const [SkillCall('navigate_to', {'robot': 'nearest', 'x': 5, 'y': 0})]),
        routines: FleetAgent.bookFor(sessions.first));
    final manifest = await agent.manifest();
    expect(manifest.skill('navigate_to')!.param('robot')!.values, ['robot1', 'robot2', 'nearest']);
    expect(manifest.skill('get_status')!.param('robot')!.values, isNot(contains('nearest')),
        reason: 'only trips have a nearest robot');

    final running = agent.handle('send the closest robot to (5, 0)');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final goals = connection.sent.where((m) => m['op'] == 'publish' && '${m['topic']}'.endsWith('goal_pose'))
        .map((m) => m['topic']).toSet();
    expect(goals, {'/robot2/goal_pose'}, reason: 'robot2 is 1 m from the goal, robot1 5 m');
    await agent.handle('stop');
    await running;
    agent.dispose();
    for (final s in sessions) {
      s.dispose();
    }
    connection.close();
  });
}
