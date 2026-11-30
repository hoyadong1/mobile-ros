import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../app_theme.dart';
import '../zones.dart';

/// The zones drawn for this robot, each with Delete, and the buttons to draw a new one. A kind the robot's
/// Nav2 has no filter for is offered disabled, with why. Returns the kind to draw and, for a slow zone,
/// its speed in percent; null when the sheet was closed.
Future<(ZoneKind, int)?> showZoneSheet(BuildContext context, ZoneBook book, {required bool Function(ZoneKind) supports}) {
  var percent = 30;
  return showModalBottomSheet<(ZoneKind, int)>(context: context, showDragHandle: true, isScrollControlled: true,
    builder: (context) => ListenableBuilder(listenable: book, builder: (context, _) => StatefulBuilder(
      builder: (context, setSheet) {
        final s = context.strings;
        final keepout = supports(ZoneKind.keepout), slow = supports(ZoneKind.slow);
        return SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: Column(
          mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Flexible(child: ListView(shrinkWrap: true, children: [
              Text(s.zones, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
              const SizedBox(height: 4),
              Text(s.zonesHelp, style: TextStyle(color: context.muted)),
              if (!keepout && !slow) Padding(padding: const EdgeInsets.only(top: 8),
                child: Text(s.zonesNeedFilters, key: const Key('zones-need-filters'),
                  style: TextStyle(color: Colors.orange.shade800))),
              const SizedBox(height: 8),
              if (book.zones.isEmpty) Text(s.zonesNone, style: TextStyle(color: context.muted)),
              for (final z in book.zones) ListTile(
                key: Key('zone-${book.zones.indexOf(z)}'), contentPadding: EdgeInsets.zero,
                leading: Icon(z.kind == ZoneKind.keepout ? Icons.block : Icons.speed,
                  color: z.kind == ZoneKind.keepout ? const Color(0xFFC62828) : const Color(0xFFEF8F00)),
                title: Text(z.kind == ZoneKind.keepout ? s.zoneKeepout : s.zoneSlow(z.percent)),
                subtitle: Text('${(z.right - z.left).toStringAsFixed(1)} × ${(z.top - z.bottom).toStringAsFixed(1)} m'),
                trailing: IconButton(tooltip: s.delete, icon: const Icon(Icons.delete_outline),
                  onPressed: () => book.remove(z)),
              ),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: Text(s.zoneSlow(percent))),
                Expanded(flex: 2, child: Slider(key: const Key('zone-percent'), value: percent.toDouble(), min: 10, max: 90,
                  divisions: 8, label: '$percent%', onChanged: slow ? (v) => setSheet(() => percent = v.round()) : null)),
              ]),
            ])),
            Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(key: const Key('zone-draw-slow'), icon: const Icon(Icons.speed),
                label: Text(s.drawSlowZone),
                onPressed: slow ? () => Navigator.pop(context, (ZoneKind.slow, percent)) : null),
              FilledButton.icon(key: const Key('zone-draw-keepout'), icon: const Icon(Icons.block),
                label: Text(s.drawKeepoutZone),
                onPressed: keepout ? () => Navigator.pop(context, (ZoneKind.keepout, percent)) : null),
            ]),
          ])));
      })));
}
