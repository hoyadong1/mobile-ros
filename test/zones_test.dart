import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ros_tester/map_geometry.dart';
import 'package:ros_tester/map_page.dart';
import 'package:ros_tester/zones.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'support/fake_ros_connection.dart';

void main() {
  const grid = (width: 10, height: 10, resolution: 1.0, origin: Pose2D(0, 0, 0), frame: 'map');
  const keepoutInfo = FilterInfo(type: 0, maskTopic: '/keepout_filter_mask');
  const speedInfo = FilterInfo(type: 1, maskTopic: '/speed_filter_mask');

  test('a keepout zone marks its cells 100, the rest 0', () {
    final mask = zoneMask(const [Zone(ZoneKind.keepout, 2, 2, 4, 3)], ZoneKind.keepout, grid, keepoutInfo);
    expect(mask[2 * 10 + 2], 100);
    expect(mask[2 * 10 + 3], 100);
    expect(mask[3 * 10 + 2], 0, reason: 'cell centre (2.5, 3.5) is outside y 2..3');
    expect(mask.where((v) => v == 100).length, 2);
  });

  test('slow zones carry their percentage through the filter info; overlaps keep the slower', () {
    final mask = zoneMask(const [Zone(ZoneKind.slow, 0, 0, 5, 5, percent: 50), Zone(ZoneKind.slow, 3, 3, 6, 6, percent: 20)],
        ZoneKind.slow, grid, speedInfo);
    expect(mask[1 * 10 + 1], 50);
    expect(mask[4 * 10 + 4], 20);
    expect(mask[9 * 10 + 9], 0, reason: '0 means no limit');
    expect(const FilterInfo(type: 1, maskTopic: '/m', base: 100, multiplier: -1).cellFor(30), 70,
        reason: 'a robot set up as speed = 100 - cell');
  });

  test('zones are saved per robot and read back', () async {
    SharedPreferences.setMockInitialValues({});
    final book = ZoneBook('robot:9090');
    await book.load();
    await book.add(const Zone(ZoneKind.slow, 1, 2, 3, 4, percent: 40));
    final again = ZoneBook('robot:9090');
    await again.load();
    expect(again.zones.single.percent, 40);
    expect(again.zones.single.kind, ZoneKind.slow);
    await again.remove(again.zones.single);
    expect(again.zones, isEmpty);
  });

  testWidgets('without filters on the robot the zone sheet says why and offers nothing to draw', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final robot = FakeConnection();
    addTearDown(robot.close);
    final book = ZoneBook('r')..addListener(() {});
    await tester.pumpWidget(MaterialApp(home: MapVisualizationPage(ip: 'r', port: '0', connectionFactory: (_, _) => robot,
        zones: book, zoneSupport: (_) => false)));
    await tester.pump();
    await tester.tap(find.byKey(const Key('map-zones')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('zones-need-filters')), findsOneWidget);
    expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('zone-draw-keepout'))).onPressed, isNull);
    expect(tester.widget<ButtonStyleButton>(find.byKey(const Key('zone-draw-slow'))).onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
