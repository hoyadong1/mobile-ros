import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../app_theme.dart';
import '../patrol.dart';
import '../places.dart';

/// The map panel during a patrol, and how it ended: where the robot is heading (stop n of m, which round),
/// a Cancel button, then the result with the places it could not reach.
class PatrolCard extends StatelessWidget {
  const PatrolCard({super.key, required this.patrol, required this.title, required this.sub});

  final PatrolController patrol;
  final TextStyle title, sub;

  @override
  Widget build(BuildContext context) {
    final p = patrol, s = context.strings;
    if (p.isRunning) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s.patrol.toUpperCase(), style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w700, color: context.muted)),
            Text(s.patrolHeadingFor(p.currentName ?? '', p.current + 1, p.stops.length), key: const Key('patrol-progress'), style: title),
            if (p.loop) Text(s.patrolRound(p.laps + 1), style: sub),
          ])),
          FilledButton.icon(key: const Key('patrol-stop'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB3261E), foregroundColor: Colors.white,
              visualDensity: VisualDensity.compact),
            onPressed: p.cancel, icon: const Icon(Icons.stop, size: 18), label: Text(s.cancel)),
        ]),
        const SizedBox(height: 10),
        ClipRRect(borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: p.stops.isEmpty ? null : p.current / p.stops.length, minHeight: 6)),
      ]);
    }
    final missed = [for (final i in p.missed) if (i >= 0 && i < p.stops.length) p.stops[i].name];
    final (icon, color, text) = switch (p.status) {
      // Reaching the end with stops missed is not a clean finish: say so instead of showing a green check.
      PatrolStatus.finished when missed.isNotEmpty => (Icons.warning_amber_rounded, const Color(0xFFB26A00), s.patrolFinishedWithMisses),
      PatrolStatus.finished => (Icons.check_circle, const Color(0xFF2E7D32), s.patrolFinished),
      PatrolStatus.canceled => (Icons.cancel_outlined, Colors.blueGrey, s.patrolStopped),
      _ => (Icons.error, const Color(0xFFB3261E), s.patrolFailed),
    };
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(icon, color: color), const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text, key: const Key('patrol-result'), style: title),
          if (missed.isNotEmpty) Text(s.patrolMissed(missed.join(', ')), style: sub),
          if (p.detail != null) Text(p.detail!, style: sub),
        ])),
      ]),
      Align(alignment: Alignment.centerRight, child: TextButton(key: const Key('patrol-dismiss'),
        onPressed: p.reset, child: Text(s.ok))),
    ]);
  }
}

/// Asks which of [places] to patrol, in the order the person ticks them, and whether to keep going round.
/// Null when the sheet was closed without starting.
Future<({List<PatrolStop> stops, bool loop})?> pickPatrol(BuildContext context, List<Place> places) async {
  final chosen = <String>[];
  var loop = false;
  final go = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, showDragHandle: true,
    builder: (sheet) => StatefulBuilder(builder: (sheet, setSheet) {
      final s = sheet.strings;
      // Everything but the button scrolls, so a short sheet (large text) still reaches every place.
      return SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Flexible(child: ListView(shrinkWrap: true, children: [
            Text(s.patrol, style: Theme.of(sheet).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(s.patrolPickPlaces, style: TextStyle(color: sheet.muted)),
            const SizedBox(height: 8),
            for (final p in places) CheckboxListTile(key: Key('patrol-pick-${p.name}'), dense: true,
              value: chosen.contains(p.name), controlAffinity: ListTileControlAffinity.leading,
              title: Text(p.name),
              secondary: chosen.contains(p.name) ? CircleAvatar(radius: 12, child: Text('${chosen.indexOf(p.name) + 1}')) : null,
              onChanged: (v) => setSheet(() => v == true ? chosen.add(p.name) : chosen.remove(p.name))),
            SwitchListTile(key: const Key('patrol-loop'), dense: true, contentPadding: EdgeInsets.zero,
              title: Text(s.patrolLoop), value: loop, onChanged: (v) => setSheet(() => loop = v)),
          ])),
          Align(alignment: Alignment.centerRight, child: FilledButton.icon(key: const Key('patrol-start'),
            icon: const Icon(Icons.route), label: Text(chosen.length < 2 ? s.patrolNeedTwo : s.patrolStart),
            onPressed: chosen.length < 2 ? null : () => Navigator.pop(sheet, true))),
        ])));
    }));
  if (go != true) return null;
  return (stops: [for (final name in chosen) PatrolStop(name, places.firstWhere((p) => p.name == name).pose)], loop: loop);
}
