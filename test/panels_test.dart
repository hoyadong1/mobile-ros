import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ros_tester/panels.dart';
import 'package:ros_tester/panels_page.dart';
import 'package:ros_tester/robot_buttons.dart';
import 'package:ros_tester/robot_session.dart';

import 'support/fake_ros_connection.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('fields: any value by path (numbers, text, true/false); long arrays skipped', () {
    final msg = {'header': {'frame_id': 'base'}, 'twist': {'linear': {'x': 0.5}}, 'ok': true, 'ranges': List.filled(360, 1.0),
      'pos': [1, 2]};
    expect(readValue(msg, 'twist.linear.x'), 0.5);
    expect(readValue(msg, 'pos[1]'), 2);
    expect(readValue(msg, 'nope.x'), isNull);
    expect(valueFields(msg).keys, containsAll(['header.frame_id', 'twist.linear.x', 'ok', 'pos[0]', 'pos[1]']));
    expect(valueFields(msg).keys.any((k) => k.startsWith('ranges')), isFalse);
  });

  test('screens are kept per robot and shared as JSON (an import gets fresh ids)', () async {
    final book = PanelBook('robot:9090');
    const p = RobotPanel(id: 'p1', name: 'Bench', tiles: [
      PanelTile(id: 't1', kind: TileKind.value, topic: '/battery', field: 'percentage'),
      PanelTile(id: 't2', kind: TileKind.camera, topic: '/cam/compressed', wide: true)]);
    await book.save(p);
    final again = PanelBook('robot:9090');
    await again.load();
    expect(again.panels.single.tiles.map((t) => t.kind), [TileKind.value, TileKind.camera]);
    expect(again.panels.single.tiles.last.wide, isTrue);
    final other = PanelBook('other:9090');
    final copy = await other.importJson(book.exportJson(p));
    expect(copy!.name, 'Bench');
    expect(copy.id, isNot('p1'));
    expect(copy.tiles.map((t) => t.id).toSet().length, 2);
    expect(copy.tiles.first.field, 'percentage');
  });

  testWidgets('a screen shows a live value and a button; editing adds a tile and removes one', (tester) async {
    final robot = FakeConnection()..serviceResponses['/rosapi/topics'] = {
      'topics': ['/battery'], 'types': ['sensor_msgs/msg/BatteryState']};
    final session = RobotSession(connection: robot, ip: 'robot', port: '9090');
    addTearDown(session.dispose);
    await session.buttons.save(const RobotButton(id: 'b1', name: 'Lights', kind: ButtonKind.service, target: '/lights'));
    await session.panels.save(const RobotPanel(id: 'p1', name: 'Bench', tiles: [
      PanelTile(id: 't1', kind: TileKind.value, topic: '/battery', field: 'percentage'),
      PanelTile(id: 't2', kind: TileKind.button, buttonId: 'b1')]));
    await tester.pumpWidget(MaterialApp(home: PanelView(session: session, panelId: 'p1',
        connectionFactory: (_, _) => FakeConnection())));
    robot.events.add({'op': 'publish', 'topic': '/battery', 'msg': {'percentage': 0.81}});
    await tester.pump();
    expect(find.text('0.81'), findsOneWidget);
    await tester.tap(find.byKey(const Key('panel-button-b1')));
    await tester.pumpAndSettle();
    expect(robot.calls.last.$1, '/lights');

    await tester.tap(find.byKey(const Key('panel-edit')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('panel-add-tile')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tile-kind-stick')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tile-add')));
    await tester.pumpAndSettle();
    expect(session.panels.byId('p1')!.tiles.map((t) => t.kind), [TileKind.value, TileKind.button, TileKind.stick]);
    await tester.tap(find.byTooltip('Delete').first);
    await tester.pumpAndSettle();
    expect(session.panels.byId('p1')!.tiles.map((t) => t.kind), [TileKind.button, TileKind.stick]);
    await tester.pumpWidget(const SizedBox());
  });
}
