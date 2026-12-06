import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_language.dart';
import '../usage_stats.dart';

/// What the person chose at the end of the first-run pages.
enum FirstRunChoice { demo, connect, skip }

/// Three pages the first time the app opens: what it does, what a robot needs, and a start (try the demo robot,
/// or connect a robot). Shown once.
class FirstRun {
  static const _key = 'first_run_seen';
  /// Off in widget tests (test/flutter_test_config.dart) unless a test is about the first run.
  static bool enabled = true;

  /// Whether the pages should show: never seen, and no robot saved yet (people who already use the app skip them).
  static Future<bool> shouldShow({required bool hasRobots}) async {
    if (hasRobots) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_key) != true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> markSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_key, true);
    } catch (_) {}
  }
}

class FirstRunPage extends StatefulWidget {
  const FirstRunPage({super.key});

  @override
  State<FirstRunPage> createState() => _FirstRunPageState();
}

class _FirstRunPageState extends State<FirstRunPage> {
  final _pages = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _finish(FirstRunChoice choice) {
    UsageStats.instance.count(switch (choice) {
      FirstRunChoice.demo => 'onboarding_demo',
      FirstRunChoice.connect => 'onboarding_connect',
      FirstRunChoice.skip => 'onboarding_skip',
    });
    FirstRun.markSeen();
    Navigator.pop(context, choice);
  }

  Widget _page0(BuildContext context) {
    final s = context.strings;
    return _PageBody(icon: Icons.smart_toy_outlined, title: s.frWhatTitle, body: s.frWhatBody, points: [
      (Icons.sports_esports_outlined, s.frWhatDrive),
      (Icons.map_outlined, s.frWhatMap),
      (Icons.auto_awesome_outlined, s.frWhatAssistant),
      (Icons.code, s.frWhatDebug),
    ]);
  }

  Widget _page1(BuildContext context) {
    final s = context.strings;
    return _PageBody(icon: Icons.memory, title: s.frNeedTitle, body: s.frNeedBody, points: [
      (Icons.check_circle_outline, s.frNeedRos),
      (Icons.check_circle_outline, s.frNeedBridge),
      (Icons.check_circle_outline, s.frNeedNetwork),
    ]);
  }

  Widget _page2(BuildContext context) {
    final s = context.strings;
    return Padding(padding: const EdgeInsets.symmetric(horizontal: 24), child: Column(
      mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Icon(Icons.rocket_launch_outlined, size: 56, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 16),
        Text(s.frStartTitle, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 24),
        FilledButton.icon(key: const Key('first-run-demo'), onPressed: () => _finish(FirstRunChoice.demo),
            icon: const Icon(Icons.science_outlined), label: Padding(padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(s.demoTry))),
        const SizedBox(height: 6),
        Text(s.frStartDemoHint, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13)),
        const SizedBox(height: 20),
        OutlinedButton.icon(key: const Key('first-run-connect'), onPressed: () => _finish(FirstRunChoice.connect),
            icon: const Icon(Icons.cable), label: Padding(padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(s.demoRealRobot))),
        const SizedBox(height: 6),
        Text(s.frStartConnectHint, textAlign: TextAlign.center, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13)),
      ]));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final pages = [_page0(context), _page1(context), _page2(context)];
    return PopScope(canPop: false, onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _finish(FirstRunChoice.skip);
    }, child: Scaffold(
      body: SafeArea(child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: Column(children: [
        Align(alignment: Alignment.centerRight, child: TextButton(key: const Key('first-run-skip'),
            onPressed: () => _finish(FirstRunChoice.skip), child: Text(s.skip))),
        Expanded(child: PageView(key: const Key('first-run-pages'), controller: _pages,
            onPageChanged: (i) => setState(() => _page = i), children: pages)),
        Padding(padding: const EdgeInsets.fromLTRB(24, 8, 24, 16), child: Row(children: [
          for (var i = 0; i < pages.length; i++) Container(
            width: i == _page ? 22 : 8, height: 8, margin: const EdgeInsets.only(right: 6),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(4),
                color: i == _page ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant)),
          const Spacer(),
          if (_page < pages.length - 1) FilledButton(key: const Key('first-run-next'),
              onPressed: () => _pages.nextPage(duration: const Duration(milliseconds: 250), curve: Curves.easeOut),
              child: Text(s.frNext)),
        ])),
      ])))),
    ));
  }
}

class _PageBody extends StatelessWidget {
  const _PageBody({required this.icon, required this.title, required this.body, required this.points});
  final IconData icon;
  final String title, body;
  final List<(IconData, String)> points;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SingleChildScrollView(padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        const SizedBox(height: 24),
        Icon(icon, size: 56, color: cs.primary),
        const SizedBox(height: 16),
        Text(title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        Text(body, style: TextStyle(color: cs.onSurfaceVariant)),
        const SizedBox(height: 20),
        for (final (i, text) in points) Padding(padding: const EdgeInsets.only(bottom: 14), child: Row(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(i, color: cs.primary),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ])),
      ]));
  }
}
