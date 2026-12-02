import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../app_theme.dart';
import '../docking.dart';
import '../l10n/generated/app_localizations.dart';

/// The map panel while the robot docks or undocks, and how it ended: what docking is doing now, a Cancel
/// button, then the result with Nav2's reason when it failed.
class DockCard extends StatelessWidget {
  const DockCard({super.key, required this.dock, required this.title, required this.sub});

  final DockController dock;
  final TextStyle title, sub;

  @override
  Widget build(BuildContext context) {
    final d = dock, s = context.strings;
    if (d.isBusy) {
      final docking = d.status == DockStatus.docking;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text((docking ? s.dockAtCharger : s.undockFromCharger).toUpperCase(),
              style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w700, color: context.muted)),
            Text(docking ? dockStageText(s, d.stage) : s.undocking, key: const Key('dock-progress'), style: title),
            if (d.retries > 0) Text(s.dockRetryCount(d.retries), style: sub),
          ])),
          FilledButton.icon(key: const Key('dock-stop'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB3261E), foregroundColor: Colors.white,
              visualDensity: VisualDensity.compact),
            onPressed: d.cancel, icon: const Icon(Icons.stop, size: 18), label: Text(s.cancel)),
        ]),
        const SizedBox(height: 10),
        const ClipRRect(borderRadius: BorderRadius.all(Radius.circular(4)), child: LinearProgressIndicator(minHeight: 6)),
      ]);
    }
    final (icon, color, text) = switch (d.status) {
      DockStatus.docked => (Icons.battery_charging_full, const Color(0xFF2E7D32), s.dockDocked),
      DockStatus.undocked => (Icons.check_circle, const Color(0xFF2E7D32), s.dockUndocked),
      DockStatus.canceled => (Icons.cancel_outlined, Colors.blueGrey, s.dockStopped),
      _ => (Icons.error, const Color(0xFFB3261E), s.dockFailed),
    };
    final why = d.status == DockStatus.failed ? dockErrorText(s, d) : null;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Icon(icon, color: color), const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(text, key: const Key('dock-result'), style: title),
          if (why != null) Text(why, style: sub),
        ])),
      ]),
      // A failed docking can be tried again with the dock name it used.
      Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
        TextButton(key: const Key('dock-dismiss'), onPressed: d.reset, child: Text(s.ok)),
        if (d.status == DockStatus.failed && d.dockId != null)
          FilledButton.tonal(key: const Key('dock-retry'), onPressed: () => d.dockAt(d.dockId!), child: Text(s.retry)),
      ]),
    ]);
  }
}

/// What docking is doing at [stage], in the app's language.
String dockStageText(AppLocalizations s, DockStage stage) => switch (stage) {
  DockStage.starting => s.dockStarting,
  DockStage.navigating => s.dockNavigating,
  DockStage.detecting => s.dockDetecting,
  DockStage.controlling => s.dockControlling,
  DockStage.waitingForCharge => s.dockWaitingForCharge,
  DockStage.retrying => s.dockRetrying,
};

/// Why docking failed: Nav2's error code (901–906) in words, else what the robot said.
String? dockErrorText(AppLocalizations s, DockController d) => switch (d.errorCode) {
  901 => s.dockErr901,
  902 => s.dockErr902,
  903 => s.dockErr903,
  904 => s.dockErr904,
  905 => s.dockErr905,
  906 => s.dockErr906,
  null => d.detail,
  _ => s.dockErrOther(d.errorCode!),
};
