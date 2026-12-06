// ignore_for_file: avoid_print -- progress output is the point of this manual check
// The tuning screen and the robot log against a real Nav2 (TurtleBot3 simulation):
//   - the common settings are found on the robot's nodes, a speed is changed, read back and put back;
//   - the robot log (/rosout) collects what Nav2's nodes say, here after asking it to clear its costmap.
//   DISTRO=jazzy bash scripts/dev-env/sim_live_test.sh tool/live_params_log_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/navigation_goal.dart' show RosVersion;
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_log.dart';
import 'package:ros_tester/robot_params.dart';
import 'package:ros_tester/ros_client.dart';
import 'package:ros_tester/ros_connection.dart';

const host = String.fromEnvironment('HOST', defaultValue: '127.0.0.1');
const port = String.fromEnvironment('PORT', defaultValue: '9090');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('live: common settings are found, a speed is changed and put back', timeout: const Timeout(Duration(minutes: 2)), () async {
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final caps = await RobotCapabilities.discover(c);
    final client = ParamClient(RosClient(c), RosVersion.ros2);
    final silent = <String>{};
    final found = await findCommonSettings(client, caps.nodes, silent: silent);
    for (final f in found) {
      print('${f.setting.key}: ${f.shown} ${f.setting.unit} (${f.values.length} parameters${f.mixed ? ', mixed' : ''})');
    }
    print('nodes that did not answer: $silent');
    final speed = found.firstWhere((f) => f.setting.key == 'speed');
    expect(speed.shown, isNotNull);

    const node = '/controller_server', name = 'FollowPath.max_vel_x';
    final before = (await client.get(node, [name]))[name]!;
    expect(before.isNumber, isTrue, reason: 'Nav2 on TurtleBot3 has $name');
    final old = before.number()!;
    final failed = await client.set(node, {name: before.withNumber(old + 0.05)});
    expect(failed, isEmpty);
    final changed = (await client.get(node, [name]))[name]!.number()!;
    print('$name: $old -> $changed');
    expect(changed, closeTo(old + 0.05, 1e-6));
    expect(await client.set(node, {name: before.withNumber(old)}), isEmpty);
    expect((await client.get(node, [name]))[name]!.number(), closeTo(old, 1e-6), reason: 'put back');
  });

  test('live: the robot log collects what Nav2 says', timeout: const Timeout(Duration(minutes: 2)), () async {
    final c = RosConnection(host, port);
    addTearDown(c.close);
    await c.ready;
    final ros = RosClient(c);
    final log = RobotLog(ros)..start();
    addTearDown(log.dispose);
    await Future<void>.delayed(const Duration(seconds: 2));
    final before = log.entries.length;
    // Clearing a costmap makes Nav2 say so on /rosout.
    await ros.callService('/global_costmap/clear_entirely_global_costmap', {});
    LogEntry? said;
    for (var i = 0; i < 50 && said == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      said = log.entries.skip(before).where((e) => e.node.contains('costmap')).firstOrNull;
    }
    for (final e in log.entries.skip(before).take(5)) {
      print('${e.level.name} ${e.node}: ${e.text}');
    }
    expect(said, isNotNull, reason: 'a line from the costmap node after the clear');
  });
}
