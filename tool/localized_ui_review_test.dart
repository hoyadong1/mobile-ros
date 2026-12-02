import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ros_tester/agent/audit_log.dart';
import 'package:ros_tester/agent_page.dart';
import 'package:ros_tester/app_language.dart';
import 'package:ros_tester/app_theme.dart';
import 'package:ros_tester/connect_page.dart';
import 'package:ros_tester/cloud_robots_page.dart';
import 'package:ros_tester/control_page.dart';
import 'package:ros_tester/explorer_page.dart';
import 'package:ros_tester/incident_recorder.dart';
import 'package:ros_tester/incidents_page.dart';
import 'package:ros_tester/fleet_overview_page.dart';
import 'package:ros_tester/l10n/generated/app_localizations.dart';
import 'package:ros_tester/letter_page.dart';
import 'package:ros_tester/log_page.dart';
import 'package:ros_tester/main_page.dart';
import 'package:ros_tester/map_page.dart';
import 'package:ros_tester/monitor_page.dart';
import 'package:ros_tester/params_page.dart';
import 'package:ros_tester/publish_page.dart';
import 'package:ros_tester/robot_profile.dart';
import 'package:ros_tester/robot_session.dart';
import 'package:ros_tester/robot_memory_page.dart';
import 'package:ros_tester/topic_health_page.dart';
import 'package:ros_tester/diagnostics_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/fake_cloud_session.dart';
import '../test/support/fake_ros_connection.dart';

const _capture = Key('localized-capture');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const code = String.fromEnvironment('QA_LOCALE', defaultValue: 'ko');
  final locale = Locale(code);
  final messages = lookupAppLocalizations(locale);
  const font = 'ReviewText';
  setUpAll(() async {
    final sdk = Platform.environment['FLUTTER_ROOT'];
    if (sdk == null) throw StateError('Set FLUTTER_ROOT to the installed Flutter SDK.');
    final materialFonts = '$sdk/bin/cache/artifacts/material_fonts';
    // Use real glyph widths. Ahem's equally wide letters give misleading results at 200%.
    final fontFile = Platform.environment['QA_LOCALE_FONT'] ?? '$materialFonts/roboto-regular.ttf';
    for (final (family, file) in [(font, fontFile), ('MaterialIcons', '$materialFonts/materialicons-regular.otf')]) {
      final loader = FontLoader(family)..addFont(File(file).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });

  for (final (size, scale) in [(const Size(320, 640), 2.0), (const Size(390, 844), 1.0), (const Size(1280, 800), 1.0)]) {
    for (final page in ['connect', 'workspace', 'drive', 'map', 'fleet', 'assistant', 'memory',
      'sensors', 'log', 'tune', 'explorer', 'publish', 'account', 'letter', 'incident', 'health', 'diagnostics']) {
      testWidgets('$code $page at $size and ${scale}x', (tester) async {
        // ignore: invalid_use_of_visible_for_testing_member
        SharedPreferences.setMockInitialValues({
          if (page == 'map') 'places:qa-robot:9090': jsonEncode([
            {'name': 'A long place name for the entrance hall', 'x': 2.5, 'y': 2.5, 'yaw': 0.0, 'frame': 'map'},
            {'name': 'Kitchen', 'x': 6.5, 'y': 3.5, 'yaw': 1.0, 'frame': 'map'},
          ]),
        });
        final viewport = page == 'drive' && size.width < size.height ? Size(size.height, size.width) : size;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = viewport;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final link = FakeConnection()..serviceResponses['/rosapi/topics'] = {
          'topics': ['/robot1/cmd_vel', '/robot1/odom', '/robot2/cmd_vel', '/robot2/odom', '/map',
            '/robot1/collision_monitor_state'],
          'types': ['geometry_msgs/msg/Twist', 'nav_msgs/msg/Odometry',
            'geometry_msgs/msg/Twist', 'nav_msgs/msg/Odometry', 'nav_msgs/msg/OccupancyGrid',
            'nav2_msgs/msg/CollisionMonitorState'],
        };
        if (page == 'map') {
          link.serviceResponses['/rosapi/action_servers'] = {'action_servers': ['/robot1/navigate_to_pose', '/robot1/follow_waypoints',
            '/robot1/dock_robot', '/robot1/undock_robot']};
          link.serviceResponses['/rosapi/services'] = {'services': [
            '/robot1/local_costmap/clear_entirely_local_costmap', '/robot1/global_costmap/clear_entirely_global_costmap']};
        }
        final first = RobotSession(connection: link, ip: 'qa-robot', port: '9090', namespace: '/robot1');
        final second = RobotSession(connection: link, ip: 'qa-robot', port: '9090', namespace: '/robot2');
        addTearDown(() {
          first.dispose();
          second.dispose();
          if (!link.isClosed) link.close();
        });
        await ProfileStore.saveAt(first.storeAddress, RobotProfile.defaults(
          DriveType.differential, commandTopic: '/robot1/cmd_vel'));

        final (screen, text) = switch (page) {
          'connect' => (const ConnectPage(), messages.connectTitle),
          'workspace' => (MainPage(ip: first.ip, port: first.port, connection: link,
            connectionFactory: (_, _) => link), messages.aiRoutines),
          'drive' => (ControlScreen(ip: first.ip, port: first.port, channel: link,
            namespace: first.namespace, storeAddress: first.storeAddress,
            imageConnectionFactory: (_, _) => link), messages.stop),
          'map' => (MapVisualizationPage(ip: first.ip, port: first.port, namespace: first.namespace,
            connectionFactory: (_, _) => link), messages.mapNavigation),
          'assistant' => (AgentPage(session: first, log: AuditLog()), messages.tellRobot),
          'memory' => (RobotMemoryPage(session: first), messages.namePersonality),
          'sensors' => (SensorPage(ip: first.ip, port: first.port, connectionFactory: (_, _) => link), messages.sensors),
          'log' => (RobotLogPage(log: first.robotLog), messages.log),
          'tune' => (TuneRobotPage(session: first), messages.tuneRobot),
          'explorer' => (ExplorerPage(ip: first.ip, port: first.port, connectionFactory: (_, _) => link), messages.rosExplorer),
          'publish' => (PublishPage(ip: first.ip, port: first.port, connectionFactory: (_, _) => link), messages.publishMessage),
          'account' => (CloudRobotsPage(session: FakeCloudSession()), messages.signIn),
          'letter' => (LetterPage(session: FakeCloudSession(signedIn: true)), messages.letterSend),
          'incident' => (IncidentPage(incident: (IncidentRecorder()..pose(0, 0)..pose(1, 0.5)
              ..record(IncidentKind.log, 'controller_server: no valid control', level: 'error'))
              .snapshot('robot1', messages.reasonNavFailed)), messages.reasonNavFailed),
          'health' => (TopicHealthPage(connection: link, topicTypes: const {
              '/scan': 'sensor_msgs/msg/LaserScan', '/robot1/odom': 'nav_msgs/msg/Odometry'}), messages.topicHealth),
          'diagnostics' => (DiagnosticsPage(connection: link, topic: '/diagnostics'), messages.robotDiagnostics),
          _ => (FleetOverviewPage(sessions: [first, second]), messages.fleetOverview),
        };
        final base = buildTheme(Brightness.light);
        final theme = base.copyWith(textTheme: base.textTheme.apply(fontFamily: font),
          filledButtonTheme: FilledButtonThemeData(style: base.filledButtonTheme.style?.copyWith(
            textStyle: WidgetStateProperty.resolveWith((states) =>
              base.filledButtonTheme.style?.textStyle?.resolve(states)?.copyWith(fontFamily: font)))),
          appBarTheme: base.appBarTheme.copyWith(titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(fontFamily: font)),
          listTileTheme: base.listTileTheme.copyWith(
            titleTextStyle: base.listTileTheme.titleTextStyle?.copyWith(fontFamily: font),
            subtitleTextStyle: base.listTileTheme.subtitleTextStyle?.copyWith(fontFamily: font)));
        Future<void> capture(String surface) async {
          if (Platform.environment['QA_CAPTURE'] != '1') return; // pictures only on request
          final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_capture));
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            try {
              final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
              final folder = Directory('build/localized-ui/$code');
              await folder.create(recursive: true);
              final name = '${viewport.width.toInt()}x${viewport.height.toInt()}-${scale}x-$surface.png';
              await File('${folder.path}/$name').writeAsBytes(bytes!.buffer.asUint8List());
            } finally {
              image.dispose();
            }
          });
        }
        await tester.pumpWidget(MaterialApp(theme: theme, locale: locale,
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
            child: RepaintBoundary(key: _capture, child: child!)),
          home: screen));
        await tester.pump();
        if (page == 'diagnostics') {
          // Long names, messages and every level, as a real robot's aggregator sends them.
          link.events.add({'op': 'publish', 'topic': '/diagnostics', 'msg': {'status': [
            {'name': '/Robot/Base/Motor controller (left wheel)', 'level': 2, 'message': 'Overcurrent: 12.4 A for 3 s',
              'hardware_id': 'roboclaw-0', 'values': [{'key': 'Current', 'value': '12.4'}]},
            {'name': '/Robot/Power/Battery', 'level': 1, 'message': 'Low voltage', 'hardware_id': '', 'values': []},
            {'name': 'lidar: scan rate', 'level': 0, 'message': 'OK', 'hardware_id': '', 'values': []},
          ]}});
          await tester.pump();
        }
        await tester.pump(const Duration(seconds: 1));
        final built = tester.takeException();
        if (built != null) await capture(page);
        expect(built, isNull);
        Future<void> checkLabel(String value) async {
          expect(find.text(value), findsAtLeastNWidgets(1), reason: 'label "$value" is not on $page');
          final label = find.text(value).first;
          expect(label, findsOneWidget);
          await tester.ensureVisible(label);
          await tester.pump(const Duration(milliseconds: 400));
          final render = tester.renderObject(label);
          if (render is RenderParagraph) expect(render.didExceedMaxLines, isFalse, reason: value);
          expect(tester.takeException(), isNull);
        }

        if (page == 'workspace') await capture('workspace-top');
        await capture(page); // before the checks, so a failing page still leaves its picture
        // A segmented button's names must stay on one line: "rosb / ridg / e" and "Make / map" were found on a phone.
        for (final segmented in find.byWidgetPredicate((w) => w is SegmentedButton).evaluate()) {
          for (final text in find.descendant(of: find.byWidget(segmented.widget), matching: find.byType(RichText)).evaluate()) {
            final paragraph = text.renderObject! as RenderParagraph;
            final length = paragraph.text.toPlainText().length;
            final lines = {for (final box in paragraph.getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: length)))
              box.top.round()}.length;
            expect(lines, lessThanOrEqualTo(1), reason: 'segment "${paragraph.text.toPlainText()}" wraps on $page');
          }
        }
        await checkLabel(text);
        if (page == 'connect') {
          final connect = find.byKey(const Key('connect-button'));
          await tester.ensureVisible(connect);
          await tester.tap(connect);
          await tester.pumpAndSettle();
          await checkLabel(messages.enterWebsocket);
          await capture('connect-error');
          await tester.tap(find.byKey(const Key('app-menu')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('app-language')));
          await tester.pumpAndSettle();
          expect(find.byKey(Key('app-language-$code')), findsOneWidget);
          expect(tester.takeException(), isNull);
          await capture('language');
        }
        if (page == 'drive') {
          link.events.add({'op': 'publish', 'topic': '/robot1/collision_monitor_state',
            'msg': {'action_type': 1, 'polygon_name': 'a_rather_long_zone_name'}});
          await tester.pump();
          await tester.pump();
          expect(tester.takeException(), isNull);
          // Wide enough: the word; on a narrow bar the chip is the icon alone (the word is in its tooltip).
          if (viewport.width >= 700) await checkLabel(messages.collisionBlocked);
          final chip = find.byKey(const Key('drive-collision'));
          expect(tester.getRect(chip).right, lessThanOrEqualTo(viewport.width));
          await capture('drive-collision');
          final stop = find.byKey(const Key('estop'));
          expect(tester.getRect(stop).right, lessThanOrEqualTo(viewport.width));
          expect(tester.getRect(stop).width, greaterThanOrEqualTo(48));
          expect(tester.getRect(stop).height, greaterThanOrEqualTo(48));
        }
        if (page == 'map') {
          link.events.add({'op': 'publish', 'topic': '/map', 'msg': {
            'header': {'frame_id': 'map'},
            'info': {'width': 10, 'height': 10, 'resolution': 1.0, 'origin': {
              'position': {'x': 0.0, 'y': 0.0}, 'orientation': {'x': 0.0, 'y': 0.0, 'z': 0.0, 'w': 1.0}}},
            'data': List.filled(100, 0),
          }});
          await tester.pumpAndSettle();
          final state = tester.state<MapPageState>(find.byType(MapVisualizationPage));
          final painter = find.byWidgetPredicate((widget) => widget is CustomPaint && widget.painter is MapPainter);
          final box = tester.renderObject<RenderBox>(painter);
          // The left side of the map stays clear of the action controls.
          await tester.tapAt(box.localToGlobal(state.toCanvas(3.5, 4.5)));
          await tester.pump(const Duration(milliseconds: 500));
          await checkLabel(messages.go);
          expect(find.byKey(const Key('goal-go')).hitTestable(), findsOneWidget);
          await capture('map-goal');

          // Patrol: the button, the sheet with long names, the running card, the result with a missed place.
          await tester.ensureVisible(find.byKey(const Key('goal-clear')));
          await tester.tap(find.byKey(const Key('goal-clear')));
          await tester.pumpAndSettle();
          await checkLabel(messages.patrol);
          await tester.ensureVisible(find.byKey(const Key('patrol-open')));
          await tester.tap(find.byKey(const Key('patrol-open')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await checkLabel(messages.patrolPickPlaces);
          await checkLabel(messages.patrolNeedTwo);
          await capture('patrol-sheet');
          // The sheet may be short (large text): a place scrolled out of view is reached by scrolling.
          for (final name in ['Kitchen', 'A long place name for the entrance hall']) {
            await tester.ensureVisible(find.byKey(Key('patrol-pick-$name')));
            await tester.tap(find.byKey(Key('patrol-pick-$name')));
            await tester.pumpAndSettle();
          }
          expect(tester.takeException(), isNull);
          await checkLabel(messages.patrolStart);
          await tester.ensureVisible(find.byKey(const Key('patrol-start')));
          await tester.tap(find.byKey(const Key('patrol-start')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await checkLabel(messages.patrolHeadingFor('Kitchen', 1, 2));
          await capture('patrol-running');
          final goal = link.sent.lastWhere((m) => m['op'] == 'send_action_goal');
          link.events.add({'op': 'action_result', 'id': goal['id'], 'status': 4, 'result': true,
            'values': {'missed_waypoints': [1]}});
          await tester.pump();
          await tester.pump();
          expect(tester.takeException(), isNull);
          await checkLabel(messages.patrolFinished);
          await checkLabel(messages.patrolMissed('A long place name for the entrance hall'));
          await capture('patrol-result');
          await tester.tap(find.byKey(const Key('patrol-dismiss')));
          await tester.pump();

          // Dock: the dialog with its hint, the stages, a failure with its reason, and leaving the charger.
          await tester.ensureVisible(find.byKey(const Key('dock-open')));
          await tester.tap(find.byKey(const Key('dock-open')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await checkLabel(messages.dockNameHint);
          await capture('dock-dialog');
          await tester.enterText(find.byKey(const Key('dock-name')), 'home_dock');
          await tester.tap(find.byKey(const Key('dock-go')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          expect(tester.takeException(), isNull);
          final dockGoal = link.sent.lastWhere((m) => m['op'] == 'send_action_goal');
          link.events.add({'op': 'action_feedback', 'id': dockGoal['id'], 'values': {'state': 4, 'num_retries': 2}});
          await tester.pump();
          await tester.pump();
          expect(tester.takeException(), isNull);
          await checkLabel(messages.dockWaitingForCharge);
          await capture('dock-running');
          link.events.add({'op': 'action_result', 'id': dockGoal['id'], 'status': 6, 'result': true,
            'values': {'success': false, 'error_code': 906, 'num_retries': 2, 'error_msg': ''}});
          await tester.pump();
          await tester.pump();
          expect(tester.takeException(), isNull);
          await checkLabel(messages.dockFailed);
          await checkLabel(messages.dockErr906);
          await capture('dock-failed');
          await tester.tap(find.byKey(const Key('dock-dismiss')));
          await tester.pump();
          await checkLabel(messages.undockFromCharger);

          // Clear obstacle memory: shown after a failed trip, with the robot's Nav2 services.
          link.serviceResponses['/robot1/local_costmap/clear_entirely_local_costmap'] = {};
          link.serviceResponses['/robot1/global_costmap/clear_entirely_global_costmap'] = {};
          await tester.tapAt(box.localToGlobal(state.toCanvas(3.5, 4.5)));
          await tester.pump(const Duration(milliseconds: 500));
          await tester.ensureVisible(find.byKey(const Key('goal-go')));
          await tester.tap(find.byKey(const Key('goal-go')));
          await tester.pump();
          final trip = link.sent.lastWhere((m) => m['op'] == 'send_action_goal');
          link.events.add({'op': 'action_result', 'id': trip['id'], 'status': 6, 'result': true, 'values': {}});
          await tester.pump();
          await tester.pump();
          expect(tester.takeException(), isNull);
          await checkLabel(messages.clearObstacleMemory);
          await capture('map-failed-clear');
        }
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
