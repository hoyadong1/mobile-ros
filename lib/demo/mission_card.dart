import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../l10n/generated/app_localizations.dart';
import '../usage_stats.dart';
import 'missions.dart';

/// The demo workspace's mission card: what to try next, where, and the progress. A finished mission is
/// announced wherever the person is (the snack bar shows on the screen they are on).
class DemoMissionCard extends StatefulWidget {
  const DemoMissionCard({super.key, required this.missions});
  final DemoMissions missions;

  @override
  State<DemoMissionCard> createState() => _DemoMissionCardState();
}

class _DemoMissionCardState extends State<DemoMissionCard> {
  final _answer = TextEditingController();
  bool _wrong = false;

  @override
  void initState() {
    super.initState();
    widget.missions
      ..addListener(_changed)
      ..onCompleted = _announce
      ..onEarned = ((_) => UsageStats.instance.count('demo_mission_done'))
      ..load();
  }

  @override
  void dispose() {
    widget.missions
      ..removeListener(_changed)
      ..onCompleted = null
      ..onEarned = null;
    _answer.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _announce(DemoMission m) {
    if (!mounted) return;
    final s = context.strings;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      key: const Key('mission-done'),
      content: Text('${s.missionDone}: ${missionTitle(s, m)}')));
    _answer.clear();
    _wrong = false;
  }

  void _check() {
    final value = double.tryParse(_answer.text.trim().replaceAll(',', '.'));
    final ok = value != null && widget.missions.answer(value);
    setState(() => _wrong = !ok);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings, missions = widget.missions, cs = Theme.of(context).colorScheme;
    if (!missions.loaded) return const SizedBox.shrink();
    final m = missions.current;
    final doneCount = missions.done.length;
    return Card(key: const Key('mission-card'), margin: const EdgeInsets.only(bottom: 12),
      child: Padding(padding: const EdgeInsets.fromLTRB(14, 12, 8, 8), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(m == null ? Icons.emoji_events_outlined : Icons.flag_outlined, color: cs.primary),
          const SizedBox(width: 10),
          Expanded(child: Text(m == null ? s.missionAllDone : missionTitle(s, m), key: const Key('mission-title'),
              style: const TextStyle(fontWeight: FontWeight.w800))),
          Text(s.missionProgress(doneCount, missions.total), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
        ]),
        const SizedBox(height: 6),
        LinearProgressIndicator(value: doneCount / missions.total),
        const SizedBox(height: 8),
        if (m != null) Text(missionHint(s, m), style: TextStyle(color: cs.onSurfaceVariant)),
        if (m == DemoMission.readLaser) Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
          Expanded(child: TextField(key: const Key('mission-answer'), controller: _answer,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onSubmitted: (_) => _check(),
            decoration: InputDecoration(isDense: true, labelText: s.missionAnswerHint, suffixText: 'm',
              errorText: _wrong ? s.missionWrong : null))),
          const SizedBox(width: 8),
          FilledButton(key: const Key('mission-check'), onPressed: _check, child: Text(s.missionCheck)),
        ])),
        Align(alignment: Alignment.centerRight, child: m == null
            ? TextButton(key: const Key('mission-reset'), onPressed: missions.reset, child: Text(s.missionRestart))
            : TextButton(key: const Key('mission-skip'), onPressed: missions.skip, child: Text(s.missionSkip))),
      ])));
  }
}

String missionTitle(AppLocalizations s, DemoMission m) => switch (m) {
      DemoMission.driveToKitchen => s.missionDriveTitle,
      DemoMission.publishTurn => s.missionPublishTitle,
      DemoMission.readLaser => s.missionLaserTitle,
      DemoMission.navGoal => s.missionNavTitle,
      DemoMission.patrol => s.missionPatrolTitle,
    };

String missionHint(AppLocalizations s, DemoMission m) => switch (m) {
      DemoMission.driveToKitchen => s.missionDriveHint,
      DemoMission.publishTurn => s.missionPublishHint,
      DemoMission.readLaser => s.missionLaserHint,
      DemoMission.navGoal => s.missionNavHint,
      DemoMission.patrol => s.missionPatrolHint,
    };
