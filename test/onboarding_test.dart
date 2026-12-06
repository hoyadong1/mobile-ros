import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ros_tester/connect_page.dart' show ConnectMode;
import 'package:ros_tester/main.dart';
import 'package:ros_tester/onboarding/connect_helper.dart';
import 'package:ros_tester/onboarding/first_run.dart';
import 'package:ros_tester/onboarding/first_tip.dart';
import 'package:ros_tester/usage_stats.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FirstRun.enabled = true; // these tests are about it (test/flutter_test_config.dart turns it off elsewhere)
  });
  tearDown(() {
    FirstRun.enabled = false;
    FirstTip.enabled = false;
  });

  Future<void> wait(WidgetTester tester, [int frames = 20]) async {
    for (var i = 0; i < frames; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> big(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
  }

  testWidgets('first launch: three pages, then the demo; not shown again', (tester) async {
    await big(tester);
    await tester.pumpWidget(const MyApp());
    await wait(tester, 10);
    expect(find.text('Your ROS robot, from your phone'), findsOneWidget);
    await tester.tap(find.byKey(const Key('first-run-next')));
    await wait(tester, 10);
    expect(find.text('What your robot needs'), findsOneWidget);
    await tester.tap(find.byKey(const Key('first-run-next')));
    await wait(tester, 10);
    expect(find.byKey(const Key('first-run-next')), findsNothing, reason: 'the last page');
    await tester.tap(find.byKey(const Key('first-run-demo')));
    await wait(tester, 30);
    expect(find.byKey(const Key('demo-banner')), findsOneWidget, reason: 'straight into the demo robot');
    await tester.tap(find.byTooltip('Disconnect and return'));
    await wait(tester, 10);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('first_run_seen'), isTrue);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const MyApp());
    await wait(tester, 10);
    expect(find.byKey(const Key('first-run-pages')), findsNothing, reason: 'once only');
  });

  testWidgets('first launch: "Connect a real robot" goes to the helper and on to the form', (tester) async {
    await big(tester);
    await tester.pumpWidget(const MyApp());
    await wait(tester, 10);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byKey(const Key('first-run-next')));
      await wait(tester, 10);
    }
    await tester.tap(find.byKey(const Key('first-run-connect')));
    await wait(tester, 10);
    expect(find.text('Connect your robot'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('helper-done')), 200,
        scrollable: find.descendant(of: find.byType(ConnectHelperPage), matching: find.byType(Scrollable)).first);
    await tester.tap(find.byKey(const Key('helper-done')));
    await wait(tester, 10);
    expect(find.byKey(const Key('robot-host')), findsOneWidget, reason: 'the form, ready for the address');
  });

  testWidgets('first launch: skipping counts as seen', (tester) async {
    await big(tester);
    await tester.pumpWidget(const MyApp());
    await wait(tester, 10);
    expect(find.byKey(const Key('first-run-pages')), findsOneWidget);
    await tester.tap(find.byKey(const Key('first-run-skip')));
    await wait(tester, 20); // until the pages have slid away
    expect(find.byKey(const Key('first-run-pages')), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('first_run_seen'), isTrue);
  });

  testWidgets('first launch with a robot already saved: no first-run pages', (tester) async {
    SharedPreferences.setMockInitialValues({'recent_robots': ['{"mode":"rosbridge","host":"10.0.0.5","port":"9090"}']});
    await tester.pumpWidget(const MyApp());
    await wait(tester, 10);
    expect(find.byKey(const Key('first-run-pages')), findsNothing);
  });

  testWidgets('the helper shows what to run on the robot for each mode, copies it, and returns the mode', (tester) async {
    // Tall enough for the whole helper at once (its list builds only what is on screen).
    await tester.binding.setSurfaceSize(const Size(600, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ConnectMode? chosen;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(body: Center(child: TextButton(
        onPressed: () async => chosen = await Navigator.push<ConnectMode>(context,
            MaterialPageRoute(builder: (_) => const ConnectHelperPage())),
        child: const Text('open')))))));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text(r'sudo apt install ros-$ROS_DISTRO-rosbridge-suite'), findsOneWidget);
    expect(find.text('ros2 launch rosbridge_server rosbridge_websocket_launch.xml'), findsOneWidget);
    expect(find.text('sudo ufw allow 9090/tcp'), findsOneWidget);
    await tester.pumpAndSettle();

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await tester.tap(find.descendant(of: find.byKey(const Key('helper-command-0')), matching: find.byIcon(Icons.copy)));
    await tester.pump();
    expect(copied, r'sudo apt install ros-$ROS_DISTRO-rosbridge-suite');

    await tester.tap(find.byKey(const Key('helper-mode-zenoh')));
    await tester.pumpAndSettle();
    expect(find.text('ros2 run rmw_zenoh_cpp rmw_zenohd'), findsOneWidget);
    expect(find.text('export RMW_IMPLEMENTATION=rmw_zenoh_cpp'), findsOneWidget);

    await tester.tap(find.byKey(const Key('helper-mode-direct')));
    await tester.pumpAndSettle();
    expect(find.text(r'echo $ROS_DOMAIN_ID'), findsOneWidget);
    expect(find.textContaining('ufw'), findsNothing, reason: 'direct DDS has no fixed port');

    await tester.tap(find.byKey(const Key('helper-done')));
    await tester.pumpAndSettle();
    expect(chosen, ConnectMode.direct);
  });

  test('every mode has commands, and a port except direct DDS', () {
    for (final m in ConnectMode.values) {
      expect(robotCommands(m), isNotEmpty);
      expect(robotPort(m) == null, m == ConnectMode.direct);
    }
  });

  testWidgets('a failed connection offers the helper with the checks first', (tester) async {
    FirstRun.enabled = false;
    await big(tester);
    await tester.pumpWidget(const MyApp());
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('robot-host')), '127.0.0.1');
    await tester.enterText(find.byKey(const Key('robot-port')), '1');
    await tester.tap(find.byKey(const Key('connect-button')));
    await wait(tester, 60);
    expect(find.byKey(const Key('connect-help')), findsOneWidget);
    await tester.tap(find.byKey(const Key('connect-help')));
    await wait(tester, 10);
    expect(find.text('It did not connect. Check these:'), findsOneWidget);
  });

  testWidgets('a first-visit tip shows once and stays closed after "Got it"', (tester) async {
    FirstTip.enabled = true;
    Widget page() => const MaterialApp(home: Scaffold(body: FirstTip(id: 'test', text: 'A tip')));
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.text('A tip'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tip-test-close')));
    await tester.pumpAndSettle();
    expect(find.text('A tip'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.text('A tip'), findsNothing);
  });

  testWidgets('with counting allowed, the first run and the demo are counted', (tester) async {
    await big(tester);
    await UsageStats.instance.setConsent(true);
    addTearDown(() => UsageStats.instance.setConsent(false));
    final before = Map<String, int>.of(UsageStats.instance.counts);
    await tester.pumpWidget(const MyApp());
    await wait(tester, 10);
    await tester.tap(find.byKey(const Key('first-run-skip')));
    await wait(tester, 20); // until the pages have slid away
    await tester.tap(find.byKey(const Key('demo-start')));
    await wait(tester, 30);
    await tester.tap(find.byTooltip('Disconnect and return'));
    await wait(tester, 10);
    int added(String name) => (UsageStats.instance.counts[name] ?? 0) - (before[name] ?? 0);
    expect(added('onboarding_skip'), 1);
    expect(added('demo_open'), 1);
    expect(added('onboarding_demo'), 0);
    await tester.pump(const Duration(seconds: 6)); // the counts' save timer
  });
}
