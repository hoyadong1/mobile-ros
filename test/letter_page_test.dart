import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/cloud_robots_page.dart';
import 'package:ros_tester/letter_page.dart';
import 'package:ros_tester/relay_messages.dart';
import 'support/fake_cloud_session.dart';
import 'package:ros_tester/l10n/generated/app_localizations.dart';

void main() {
  testWidgets('a letter is sent with its kind and the answer wish, then the count goes down', (tester) async {
    final session = FakeCloudSession(signedIn: true)..lettersLeft = 2;
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: LetterPage(session: session)));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('letter-send'))).onPressed, isNull, reason: 'nothing written yet');
    expect(find.text('2 letters left for now'), findsOneWidget);
    await tester.tap(find.byKey(const Key('letter-kind-idea')));
    await tester.enterText(find.byKey(const Key('letter-text')), '  Please add a dark map theme.  ');
    await tester.ensureVisible(find.byKey(const Key('letter-answer')));
    await tester.tap(find.byKey(const Key('letter-answer')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('letter-send')));
    await tester.tap(find.byKey(const Key('letter-send')));
    await tester.pumpAndSettle();
    expect(session.letters, [('Please add a dark map theme.', 'idea', true)]);
    expect(find.byKey(const Key('letter-sent')), findsOneWidget);
    expect(find.text('1 letter left for now'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('letter-text'))).controller!.text, isEmpty);
  });

  testWidgets('when the server says no more letters, the person reads why in their language', (tester) async {
    final session = FakeCloudSession(signedIn: true)..lettersLeft = 1;
    await tester.pumpWidget(MaterialApp(home: LetterPage(session: session)));
    await tester.pumpAndSettle();
    session.lettersLeft = 0; // another device used the last one
    await tester.enterText(find.byKey(const Key('letter-text')), 'One more');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('letter-send')));
    await tester.tap(find.byKey(const Key('letter-send')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('letter-error')), findsOneWidget);
    expect(find.text('You have sent all your letters for now. Try again later.'), findsOneWidget);
    expect(session.letters, isEmpty);
  });

  testWidgets('a problem letter can carry the app version and system, shown to the person before it is sent', (tester) async {
    final session = FakeCloudSession(signedIn: true);
    await tester.pumpWidget(MaterialApp(home: LetterPage(session: session, diagnostics: (language) => 'Mobile ROS 9.9 · test OS · $language')));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('letter-attach'))).value, isFalse, reason: 'not by default');
    await tester.tap(find.byKey(const Key('letter-kind-problem')));
    await tester.pump();
    expect(tester.widget<CheckboxListTile>(find.byKey(const Key('letter-attach'))).value, isTrue, reason: 'a problem pre-ticks it');
    expect(find.text('Mobile ROS 9.9 · test OS · en'), findsOneWidget, reason: 'the exact line is visible');
    await tester.enterText(find.byKey(const Key('letter-text')), 'The map is blank');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('letter-send')));
    await tester.tap(find.byKey(const Key('letter-send')));
    await tester.pumpAndSettle();
    expect(session.letters.single.$1, 'The map is blank\n\n— Mobile ROS 9.9 · test OS · en');
    // Unticked: nothing is added.
    await tester.tap(find.byKey(const Key('letter-attach')));
    await tester.enterText(find.byKey(const Key('letter-text')), 'Again');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('letter-send')));
    await tester.tap(find.byKey(const Key('letter-send')));
    await tester.pumpAndSettle();
    expect(session.letters.last.$1, 'Again');
  });

  testWidgets('without an account the page asks to sign in, then shows the letter form', (tester) async {
    final session = FakeCloudSession();
    await tester.pumpWidget(MaterialApp(home: LetterPage(session: session)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('letter-needs-account')), findsOneWidget);
    expect(find.byKey(const Key('letter-text')), findsNothing);
    await tester.tap(find.byKey(const Key('letter-sign-in')));
    await tester.pumpAndSettle();
    expect(find.byType(CloudRobotsPage), findsOneWidget);
    await session.signIn('owner@example.com', 'a-long-password');
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('letter-text')), findsOneWidget);
    expect(find.text('3 letters left for now'), findsOneWidget);
  });

  testWidgets('leaving with words written asks first; an empty or sent letter leaves at once', (tester) async {
    final session = FakeCloudSession(signedIn: true);
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(body: Center(
      child: TextButton(key: const Key('open'), child: const Text('open'),
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LetterPage(session: session)))))))));
    Future<void> open() async { await tester.tap(find.byKey(const Key('open'))); await tester.pumpAndSettle(); }
    Future<void> back() async { await tester.binding.handlePopRoute(); await tester.pumpAndSettle(); }
    await open();
    await back();
    expect(find.byType(LetterPage), findsNothing, reason: 'nothing written: no question');
    await open();
    await tester.enterText(find.byKey(const Key('letter-text')), 'half a thought');
    await tester.pump();
    await back();
    expect(find.text('Discard this letter?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('letter-keep')));
    await tester.pumpAndSettle();
    expect(find.byType(LetterPage), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('letter-text'))).controller!.text, 'half a thought');
    await back();
    await tester.tap(find.byKey(const Key('letter-discard')));
    await tester.pumpAndSettle();
    expect(find.byType(LetterPage), findsNothing);
    expect(session.letters, isEmpty);
  });

  testWidgets('a sign-in kept on this device is restored before the page asks the person to sign in', (tester) async {
    final session = _RestoringSession();
    await tester.pumpWidget(MaterialApp(home: LetterPage(session: session)));
    await tester.pumpAndSettle();
    expect(session.restored, 1);
    expect(find.byKey(const Key('letter-needs-account')), findsNothing);
    expect(find.byKey(const Key('letter-text')), findsOneWidget);
    expect(find.text('3 letters left for now'), findsOneWidget);
  });

  testWidgets('signing in only for a letter does not offer the nearby-robot shortcut', (tester) async {
    await tester.pumpWidget(MaterialApp(home: CloudRobotsPage(session: FakeCloudSession(), signInOnly: true)));
    await tester.pumpAndSettle();
    expect(find.text('Connect to a nearby robot instead'), findsNothing);
    await tester.pumpWidget(MaterialApp(home: CloudRobotsPage(session: FakeCloudSession())));
    await tester.pumpAndSettle();
    expect(find.text('Connect to a nearby robot instead'), findsOneWidget);
  });

  testWidgets('the account page opens the letter page', (tester) async {
    final session = FakeCloudSession(signedIn: true);
    await tester.pumpWidget(MaterialApp(home: CloudRobotsPage(session: session)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cloud-letter')));
    await tester.pumpAndSettle();
    expect(find.byType(LetterPage), findsOneWidget);
  });

  test('the letter codes the server sends are translated', () {
    for (final code in ['letter_empty', 'letter_too_long', 'letters_limit']) {
      expect(remoteCodeIn(code, lookupAppLocalizations(const Locale('en'))), isNotNull, reason: code);
    }
  });
}

/// Starts signed out, as the app does on launch, with a stored sign-in that restore() picks up.
class _RestoringSession extends FakeCloudSession {
  _RestoringSession() : super();
  int restored = 0;
  @override
  Future<void> restore() async { restored++; signedIn = true; }
}
