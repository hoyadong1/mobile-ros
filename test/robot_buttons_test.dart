import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ros_tester/agent/manifest.dart';
import 'package:ros_tester/robot_buttons.dart';
import 'package:ros_tester/robot_buttons_ui.dart';
import 'package:ros_tester/ros_client.dart';

import 'support/fake_ros_connection.dart';

const lights = RobotButton(id: 'a', name: 'Lights on', kind: ButtonKind.service, target: '/lights/set',
    type: 'std_srvs/srv/SetBool', payload: {'data': true}, forAssistant: true);
const beep = RobotButton(id: 'b', name: 'Beep', kind: ButtonKind.publish, target: '/beep', type: 'std_msgs/msg/Empty');
const spin = RobotButton(id: 'c', name: 'Spin', kind: ButtonKind.publish, target: '/cmd_vel',
    type: 'geometry_msgs/msg/Twist', payload: {'angular': {'z': 1.0}}, forAssistant: true);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('buttons are kept per robot, replaced by name, and exported and imported as JSON', () async {
    final book = ButtonBook('robot:9090');
    await book.save(lights);
    await book.save(beep);
    await book.save(const RobotButton(id: 'x', name: 'beep', kind: ButtonKind.publish, target: '/beep2', type: 'std_msgs/msg/Empty'));
    expect([for (final b in book.buttons) b.target], ['/lights/set', '/beep2'], reason: 'same name replaces');
    final again = ButtonBook('robot:9090');
    await again.load();
    expect(again.buttons.map((b) => b.name), ['Lights on', 'beep']);
    expect(again.find('LIGHTS ON')?.payload, {'data': true});
    final other = ButtonBook('other:9090');
    expect(await other.importJson(book.exportJson()), 2);
    expect(other.buttons.first.forAssistant, isTrue);
    expect(ButtonBook.fromJsonList([{'kind': 'nonsense'}, 'x']), isEmpty);
  });

  test('a button that drives the robot is never the assistant\'s, even if allowed', () {
    expect(spin.moves, isTrue);
    expect(spin.usableByAssistant, isFalse);
    expect(lights.usableByAssistant, isTrue);
    expect(beep.usableByAssistant, isFalse, reason: 'not allowed by the person');
    final m = AgentManifest.build(buttons: [for (final b in [lights, beep, spin]) if (b.usableByAssistant) b.name]);
    expect(m.skill('press_button')?.params.single.values, ['Lights on']);
    expect(AgentManifest.build().skill('press_button'), isNull);
  });

  test('pressing publishes the message once, or calls the service with its request', () async {
    final robot = FakeConnection();
    final ros = RosClient(robot);
    expect(await beep.press(ros), 'Sent to /beep.');
    expect(robot.sent.where((m) => m['op'] == 'publish' && m['topic'] == '/beep'), hasLength(1));
    expect(robot.sent.last['op'], 'unadvertise');
    robot.serviceResponses['/lights/set'] = {'success': true};
    expect(await lights.press(ros), contains('Called /lights/set'));
    expect(robot.calls.last.$1, '/lights/set');
    expect(robot.calls.last.$2, {'data': true});
    var ran = '';
    await const RobotButton(id: 'r', name: 'Patrol', kind: ButtonKind.routine, target: 'routine-1')
        .press(ros, runRoutine: (id) async => ran = id);
    expect(ran, 'routine-1');
  });

  testWidgets('the workspace row shows the buttons; a tap presses one; nothing shows without any', (tester) async {
    final book = ButtonBook('robot:9090');
    final pressed = <String>[];
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RobotButtonsRow(book: book,
        press: (b) async { pressed.add(b.name); return 'ok'; }))));
    expect(find.byType(ActionChip), findsNothing);
    await book.save(lights);
    await tester.pump();
    await tester.tap(find.text('Lights on'));
    await tester.pump();
    expect(pressed, ['Lights on']);
    expect(find.text('Lights on: done'), findsOneWidget);
  });
}
