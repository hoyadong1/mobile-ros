import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> wait(WidgetTester tester, [int frames = 20]) async {
    for (var i = 0; i < frames; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('with no robot saved, the demo opens a workspace that says it is not a real robot', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('demo-card')), findsOneWidget);

    await tester.tap(find.byKey(const Key('demo-start')));
    await wait(tester);
    expect(find.byKey(const Key('demo-banner')), findsOneWidget);
    expect(find.text('Demo robot: not a real robot'), findsOneWidget);
    expect(find.byKey(const Key('remote-access')), findsNothing, reason: 'a demo robot cannot be set up for remote access');
    // The robot's own name from its URDF, as for a real robot.
    expect(find.textContaining('demo_turtlebot'), findsWidgets);

    await tester.tap(find.byKey(const Key('demo-real-robot')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Disconnect and return'));
    await wait(tester, 4);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('demo-card')), findsOneWidget, reason: 'back on the connection screen');
    // The demo is never added to the saved robots.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('recent_robots') ?? const <String>[], isEmpty);
  });

  testWidgets('the demo is in the menu when robots are saved', (tester) async {
    SharedPreferences.setMockInitialValues({'recent_robots': ['{"mode":"rosbridge","host":"10.0.0.5","port":"9090"}']});
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('demo-card')), findsNothing);
    await tester.tap(find.byKey(const Key('app-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app-demo')), findsOneWidget);
  });
}
