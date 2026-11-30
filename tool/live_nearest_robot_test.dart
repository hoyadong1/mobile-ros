// ignore_for_file: avoid_print -- progress output is the point of this manual check
// "Send the nearest robot": with two TurtleBot3s (namespaces robot1, robot2), a goal next to one of them
// must go to that one. Each time the goal is put next to the other robot, so both directions are checked.
//   MULTI=1 DISTRO=jazzy bash scripts/dev-env/sim_live_test.sh tool/live_nearest_robot_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/agent/agent.dart';
import 'package:ros_tester/agent/fleet_agent.dart';
import 'package:ros_tester/agent/skill.dart';
import 'package:ros_tester/map_geometry.dart';
import 'package:ros_tester/robot_session.dart';
import 'package:ros_tester/ros_connection.dart';
import 'package:shared_preferences/shared_preferences.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');

class _Plan extends AgentBackend {
  SkillCall? next;
  @override
  String get name => 'test';
  @override
  Future<AgentPlan> plan(AgentRequest request) async => AgentPlan(calls: [?next]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('live: "nearest" sends the robot next to the goal', timeout: const Timeout(Duration(minutes: 2)), () async {
    // ignore: invalid_use_of_visible_for_testing_member -- no plugin in a flutter test run; nothing is saved
    SharedPreferences.setMockInitialValues({});
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final sessions = [for (final n in ['robot1', 'robot2']) RobotSession(connection: c, ip: host, port: port, namespace: '/$n')];
    final plan = _Plan();
    final agent = FleetAgent(sessions, plan);
    final tools = await agent.manifest();
    print('navigate_to robots: ${tools.skill('navigate_to')?.param('robot')?.values}');
    // Nav2 of the second robot comes up a little after the simulation says Ready.
    await Future<void>.delayed(const Duration(seconds: 20));
    Future<Pose2D> at(RobotSession s) async {
      final msg = await s.ros.subscribe('${s.namespace}/amcl_pose').first.timeout(const Duration(seconds: 5));
      final p = (msg['pose'] as Map)['pose'] as Map;
      return Pose2D((p['position']['x'] as num).toDouble(), (p['position']['y'] as num).toDouble(), 0);
    }
    for (final target in sessions) {
      final pose = await at(target);
      plan.next = SkillCall('navigate_to', {'robot': 'nearest', 'x': pose.x + 0.3, 'y': pose.y});
      final run = await agent.handle('send the closest robot there');
      final sent = run.results.map((r) => r.message.split(':').first).toList();
      print('goal next to ${target.name} at (${pose.x.toStringAsFixed(2)}, ${pose.y.toStringAsFixed(2)}): '
          '${run.results.map((r) => r.message).toList()} ${run.error ?? ''}');
      expect(run.ok, isTrue);
      expect(sent, [target.name]);
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    agent.dispose();
    for (final s in sessions) {
      s.dispose();
    }
  });
}
