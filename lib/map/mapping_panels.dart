import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../app_theme.dart';
import '../mapping.dart';
import '../widgets/control_stick.dart';

/// The map panel while a map is being made: whether SLAM runs, how much is mapped, a stick to drive the
/// robot around (when this robot can be driven from here) and Save map.
class MappingCard extends StatelessWidget {
  const MappingCard({super.key, required this.setup, required this.area, required this.title, required this.sub,
      required this.saving, required this.onSave, this.saveNote, this.saveFailed = false, this.onStick,
      this.navigationConfigured = false});

  /// What the robot runs for mapping; null while that is being checked.
  final MappingSetup? setup;
  /// Square metres mapped so far.
  final double area;
  final TextStyle title, sub;
  final bool saving;
  final VoidCallback onSave;
  /// The outcome of the last save, shown under the hint.
  final String? saveNote;
  final bool saveFailed;
  /// The stick's position as it moves; null when this robot cannot be driven from here.
  final ValueChanged<Offset>? onStick;
  /// Nav2 is set up too, so a tip can mention sending goals while mapping.
  final bool navigationConfigured;

  @override
  Widget build(BuildContext context) {
    final s = context.strings, cs = Theme.of(context).colorScheme, setup = this.setup;
    final drives = onStick != null;
    // One line; the details are behind the (?) when someone wants them.
    final hint = drives ? s.mapHintDrive : s.mapHintAround;
    final info = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Icon(setup?.mapping == false ? Icons.warning_amber_rounded : Icons.radar, size: 18,
          color: setup?.mapping == false ? const Color(0xFFB26A00) : cs.primary),
        const SizedBox(width: 6),
        Expanded(child: Text(setup == null ? s.checkingMapping
            : setup.mapping ? s.makingMap : s.notMapping, style: title)),
      ]),
      const SizedBox(height: 2),
      Text('${s.areaMapped(area.toStringAsFixed(area < 10 ? 1 : 0))}${setup?.mapper == null ? '' : ' · ${setup!.mapper}'}',
        key: const Key('map-area'), style: sub.copyWith(fontWeight: FontWeight.w600, color: context.ink)),
      const SizedBox(height: 4),
      Row(children: [
        Expanded(child: Text(setup?.mapping == false ? s.slamNotRunning : hint, style: sub)),
        IconButton(key: const Key('mapping-tips'), tooltip: s.tips, visualDensity: VisualDensity.compact,
          icon: Icon(Icons.help_outline, size: 18, color: context.muted),
          onPressed: () => showMappingTips(context, navigationConfigured: navigationConfigured)),
      ]),
      if (saveNote != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(saveNote!,
        key: const Key('map-save-note'),
        style: sub.copyWith(color: saveFailed ? cs.error : const Color(0xFF2E7D32), fontWeight: FontWeight.w600))),
      const SizedBox(height: 8),
      Align(alignment: Alignment.centerRight, child: FilledButton.icon(key: const Key('save-map'),
        onPressed: saving ? null : onSave,
        icon: saving
            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.save_alt, size: 18),
        label: Text(saving ? s.saving : s.saveMap))),
    ]);
    if (!drives) return info;
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      ControlStick(key: const Key('mapping-stick'), size: 116, onChanged: onStick!),
      const SizedBox(width: 14),
      Expanded(child: info),
    ]);
  }
}

/// How to make a good map, as a sheet.
Future<void> showMappingTips(BuildContext context, {bool navigationConfigured = false}) =>
    showModalBottomSheet<void>(context: context, showDragHandle: true,
      builder: (context) => SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.strings.makingGoodMap, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          const SizedBox(height: 12),
          for (final tip in [
            context.strings.mapTip1,
            if (navigationConfigured) context.strings.mapTip2,
            context.strings.mapTip3,
            context.strings.mapTip4,
          ]) Padding(padding: const EdgeInsets.only(bottom: 8), child: Row(crossAxisAlignment: CrossAxisAlignment.start,
            children: [const Text('•  '), Expanded(child: Text(tip))])),
        ]))));

/// Shown over the map when the robot runs no SLAM: the commands that start one, to copy, and Check again.
class MappingHelp extends StatelessWidget {
  const MappingHelp({super.key, required this.onRecheck});

  final VoidCallback onRecheck;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(color: context.page, child: SafeArea(child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 140, 20, 16),
      child: Center(child: SingleChildScrollView(child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.radar, size: 40, color: cs.primary),
          const SizedBox(height: 12),
          Text(context.strings.startMappingTitle, key: const Key('mapping-help-title'),
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: context.ink)),
          const SizedBox(height: 6),
          Text(context.strings.startMappingHelp, style: TextStyle(color: context.muted)),
          const SizedBox(height: 12),
          for (final (label, command) in mappingStartHelp) Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(color: context.card, borderRadius: BorderRadius.circular(12),
              child: ListTile(
                title: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(command, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                trailing: IconButton(tooltip: context.strings.copy, icon: const Icon(Icons.copy, size: 18),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: command));
                    if (context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(context.strings.copied)));
                    }
                  })))),
          const SizedBox(height: 8),
          FilledButton.icon(key: const Key('mapping-recheck'), onPressed: onRecheck,
            icon: const Icon(Icons.refresh, size: 18), label: Text(context.strings.checkAgain)),
        ])))))));
  }
}
