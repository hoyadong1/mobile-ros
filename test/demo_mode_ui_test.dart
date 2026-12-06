import 'package:flutter/scheduler.dart';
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

    // "Connect a real robot" opens the connection helper; backing out of it stays in the demo.
    await tester.tap(find.byKey(const Key('demo-real-robot')));
    await wait(tester, 6);
    expect(find.text('Connect your robot'), findsOneWidget);
    await tester.tap(find.byTooltip('Back').last); // the helper's, above the workspace's
    await wait(tester, 20); // until the helper has slid away
    expect(find.byKey(const Key('demo-banner')), findsOneWidget);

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

  testWidgets('tapping the camera picture of the demo robot sends it there', (tester) async {
    // The drive screen's shading once caught every tap meant for the picture; the demo's depth camera
    // makes this testable without a robot.
    await tester.binding.setSurfaceSize(const Size(900, 500));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('demo-start')));
    await wait(tester);
    await tester.ensureVisible(find.byKey(const Key('tool-control')));
    await tester.tap(find.byKey(const Key('tool-control')));
    await wait(tester, 30);
    // The demo robot's drive type is known: no "How does this robot move?" question.
    expect(find.text('Start driving'), findsNothing);
    // Nothing animates for ever on the drive screen (the stick arrows once redrew it every frame).
    expect(SchedulerBinding.instance.transientCallbackCount, 0);
    await tester.tap(find.byTooltip('Tap the picture to go there'));
    await wait(tester, 10);
    await tester.tap(find.byKey(const Key('camera-tap-to-go')));
    await wait(tester, 80);
    expect(find.text('Go there?'), findsOneWidget);
    // Straight ahead from the start: through the kitchen door to the far wall (x 4.9), 0.6 m short.
    expect(find.textContaining('x 4.3'), findsOneWidget);
    await tester.tap(find.byKey(const Key('seen-go')));
    await wait(tester, 40);
    await tester.tap(find.byTooltip('Back'));
    await wait(tester, 10);
    await tester.ensureVisible(find.byKey(const Key('tool-map')));
    await tester.tap(find.byKey(const Key('tool-map')));
    await wait(tester, 20);
    // The trip started from the drive screen (navigation set up on the way), and the map shows it going.
    expect(find.textContaining('m left'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await wait(tester, 6);
    await tester.tap(find.byTooltip('Back'));
    await wait(tester, 6);
  });

  testWidgets('the demo workspace shows the missions: progress, the laser answer, skipping, all done', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('demo-start')));
    await wait(tester);
    expect(find.byKey(const Key('mission-card')), findsOneWidget);
    expect(find.text('Drive to the kitchen'), findsOneWidget);
    expect(find.text('0 of 5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mission-skip')));
    await wait(tester, 2);
    await tester.tap(find.byKey(const Key('mission-skip')));
    await wait(tester, 2);
    expect(find.text('Read the laser'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('mission-answer')), '9');
    await tester.tap(find.byKey(const Key('mission-check')));
    await wait(tester, 2);
    expect(find.text('Not quite: look at the laser again.'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const Key('mission-skip')));
      await wait(tester, 2);
    }
    expect(find.text('All missions done. Next: connect a real robot.'), findsOneWidget);
    expect(find.text('5 of 5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('mission-reset')));
    await wait(tester, 2);
    expect(find.text('Drive to the kitchen'), findsOneWidget);
    await tester.tap(find.byTooltip('Disconnect and return'));
    await wait(tester, 4);
  });
}
