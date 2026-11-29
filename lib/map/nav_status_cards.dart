import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../app_theme.dart';
import '../map_geometry.dart';
import '../relocalize.dart' show PoseGuess;
import 'heading_control.dart';

/// Where a trip is: nothing chosen, a goal previewed, under way, or how it ended.
enum NavState { idle, preview, active, succeeded, canceled, failed }

/// Nothing chosen yet: what to tap, whether the robot's position is known, and the trips that need no tap
/// (patrol, dock, undock) when the robot offers them.
class NavIdleCard extends StatelessWidget {
  const NavIdleCard({super.key, required this.title, required this.view3d, required this.robotKnown,
      this.onPatrol, this.onDock, this.onUndock});

  final TextStyle title;
  final bool view3d, robotKnown;
  final VoidCallback? onPatrol, onDock, onUndock;

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(view3d ? s.tapFloor : s.tapMap, style: title),
      if (!robotKnown) Padding(padding: const EdgeInsets.only(top: 4),
        child: Text(s.robotPositionUnknown, key: const Key('robot-unknown'),
          style: TextStyle(color: Colors.orange.shade800, fontSize: 12))),
      Wrap(alignment: WrapAlignment.end, children: [
        if (onPatrol != null) TextButton.icon(key: const Key('patrol-open'),
          icon: const Icon(Icons.route, size: 18), label: Text(s.patrol), onPressed: onPatrol),
        if (onDock != null) TextButton.icon(key: const Key('dock-open'), icon: const Icon(Icons.battery_charging_full, size: 18),
          label: Text(s.dockAtCharger), onPressed: onDock),
        if (onUndock != null) TextButton.icon(key: const Key('undock-open'), icon: const Icon(Icons.logout, size: 18),
          label: Text(s.undockFromCharger), onPressed: onUndock),
      ]),
    ]);
  }
}

/// A goal picked on the map, before the robot goes: how far it is, which way to face, Save as a place, Go.
class GoalPreviewCard extends StatelessWidget {
  const GoalPreviewCard({super.key, required this.goal, required this.robot, required this.distance,
      required this.title, required this.sub, required this.onClear, required this.onHeading,
      required this.onSavePlace, required this.onGo});

  final Pose2D goal;
  final Pose2D? robot;
  /// How far the goal is, as shown ("1.73 m"); null when the robot's position is unknown.
  final String? distance;
  final TextStyle title, sub;
  final VoidCallback onClear, onSavePlace;
  final ValueChanged<double> onHeading;
  /// Null while the robot cannot be sent anywhere (offline, navigation not found yet).
  final VoidCallback? onGo;

  @override
  Widget build(BuildContext context) {
    final s = context.strings, cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Container(padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(14)),
          child: Icon(Icons.location_on_outlined, color: cs.onPrimaryContainer)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(s.selectedDestination, style: title),
          if (distance != null) Text(s.goalDistanceAway(distance!), style: sub),
        ])),
        IconButton(key: const Key('goal-clear'), tooltip: s.clearDestination, onPressed: onClear,
          icon: const Icon(Icons.close)),
      ]),
      const SizedBox(height: 10),
      HeadingControl(pose: goal, robot: robot, onChanged: onHeading),
      const SizedBox(height: 14),
      Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 8, children: [
        OutlinedButton.icon(key: const Key('goal-save-place'),
          icon: const Icon(Icons.bookmark_add_outlined, size: 18), label: Text(s.savePlace), onPressed: onSavePlace),
        FilledButton.icon(key: const Key('goal-go'), onPressed: onGo,
          icon: const Icon(Icons.navigation_outlined, size: 18), label: Text(s.go)),
      ]),
    ]);
  }
}

/// A trip under way: distance left (or "planning"), what Nav2 is doing, a progress bar and Cancel.
class NavProgressCard extends StatelessWidget {
  const NavProgressCard({super.key, required this.headline, required this.title, required this.sub,
      required this.onCancel, this.recovery, this.notes = const [], this.progress, this.stuckHint, this.clearCostmaps});

  /// "1.2 m left" or "Planning a route".
  final String headline;
  final TextStyle title, sub;
  final VoidCallback onCancel;
  /// The recovery Nav2 is running, in words (turning in place, backing up, …).
  final String? recovery;
  /// Smaller facts in one line: activity, time left, recoveries so far.
  final List<String> notes;
  /// 0..1, or null for a moving bar (planning, recovering).
  final double? progress;
  /// After repeated recoveries: what usually helps.
  final String? stuckHint;
  /// "Clear obstacle memory", when that is worth offering.
  final Widget? clearCostmaps;

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(s.navigating, style: TextStyle(fontSize: 11, letterSpacing: 1.2, fontWeight: FontWeight.w700,
            color: context.muted)),
          Text(headline, key: const Key('nav-progress'), style: title),
          if (recovery != null) Text(recovery!, key: const Key('nav-activity'),
            style: sub.copyWith(color: const Color(0xFFB26A00), fontWeight: FontWeight.w700)),
          if (notes.isNotEmpty) Text(notes.join(' · '), style: sub, maxLines: 1, overflow: TextOverflow.ellipsis),
        ])),
        FilledButton.icon(key: const Key('nav-cancel'),
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB3261E), foregroundColor: Colors.white,
            visualDensity: VisualDensity.compact),
          onPressed: onCancel, icon: const Icon(Icons.stop, size: 18), label: Text(s.cancel)),
      ]),
      const SizedBox(height: 10),
      ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: progress, minHeight: 6)),
      if (stuckHint != null) Padding(padding: const EdgeInsets.only(top: 8),
        child: Text(stuckHint!, key: const Key('nav-stuck-hint'), style: sub)),
      if (clearCostmaps != null) Align(alignment: Alignment.centerRight, child: clearCostmaps),
    ]);
  }
}

/// How a trip ended ([state] is succeeded, canceled or failed), with what can be done next.
class NavResultCard extends StatelessWidget {
  const NavResultCard({super.key, required this.state, required this.title, required this.sub, required this.onDismiss,
      this.detail, this.failHint, this.onOpenLog, this.clearCostmaps, this.onRetry});

  final NavState state;
  final TextStyle title, sub;
  final VoidCallback onDismiss;
  /// What Nav2 said about the end.
  final String? detail;
  /// After a failure: what usually helps.
  final String? failHint;
  final VoidCallback? onOpenLog, onRetry;
  final Widget? clearCostmaps;

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final (icon, color, text) = switch (state) {
      NavState.succeeded => (Icons.check_circle, const Color(0xFF2E7D32), s.arrived),
      NavState.canceled => (Icons.cancel_outlined, Colors.blueGrey, s.navigationCanceled),
      _ => (Icons.error, const Color(0xFFB3261E), s.navigationFailed),
    };
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [Row(children: [
      Icon(icon, color: color),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(text, key: const Key('nav-result'), style: title),
        if (detail != null) Text(detail!, style: sub),
        if (failHint != null) Text(failHint!, key: const Key('nav-failed-hint'), style: sub),
      ])),
    ]), const SizedBox(height: 8), Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
      if (onOpenLog != null) TextButton.icon(
        key: const Key('nav-open-log'), icon: const Icon(Icons.receipt_long_outlined), label: Text(s.robotLog),
        onPressed: onOpenLog),
      ?clearCostmaps,
      TextButton(key: const Key('nav-dismiss'), onPressed: onDismiss, child: Text(s.ok)),
      if (onRetry != null) FilledButton.tonal(key: const Key('nav-retry'), onPressed: onRetry, child: Text(s.retry)),
    ])]);
  }
}

/// Telling localization where the robot is: tap and turn on the map, or find it automatically (the laser
/// matched against the map), with how well the laser fits there before it is set.
class SetPoseCard extends StatelessWidget {
  const SetPoseCard({super.key, required this.pose, required this.title, required this.sub, required this.searching,
      required this.onHeading, required this.onCancel, this.match, this.guess, this.searchProblem, this.onFind,
      this.onConfirm});

  /// The spot being set; null until the person taps the map.
  final Pose2D? pose;
  final TextStyle title, sub;
  final bool searching;
  final ValueChanged<double> onHeading;
  final VoidCallback onCancel;
  /// How much of the laser lies on walls at [pose] (0..1), when there is a scan.
  final double? match;
  /// What the automatic search found ([pose] is it while unchanged).
  final PoseGuess? guess;
  final String? searchProblem;
  /// Null without a map to search.
  final VoidCallback? onFind;
  /// Null while offline.
  final VoidCallback? onConfirm;

  @override
  Widget build(BuildContext context) {
    final s = context.strings, cs = Theme.of(context).colorScheme;
    final p = pose, g = guess, match = this.match;
    final fromSearch = g != null && p != null && identical(p, g.pose);
    final header = Row(children: [
      Expanded(child: Text(s.setRobotPosition, style: title)),
      if (searching)
        const Padding(padding: EdgeInsets.all(12),
          child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
      else
        TextButton.icon(key: const Key('pose-auto'), onPressed: onFind,
          icon: const Icon(Icons.travel_explore, size: 18), label: Text(s.findAuto)),
    ]);
    final good = match != null && match >= PoseGuess.goodMatch;
    final fitLine = match == null ? null : Row(children: [
      Icon(good ? Icons.check_circle : Icons.warning_amber_rounded, size: 16,
        color: good ? const Color(0xFF2E7D32) : const Color(0xFFB26A00)),
      const SizedBox(width: 6),
      Expanded(child: Text(good ? s.laserFits((match * 100).round()) : s.laserNotFits((match * 100).round()),
        key: const Key('pose-match'), style: sub.copyWith(color: context.ink))),
    ]);
    final note = searching ? s.comparingLaser
        : searchProblem ?? (!fromSearch ? null
            : !g.good ? s.noSpotFits
            : g.lookalikes > 0 ? s.foundLookalike(g.lookalikes + 1)
            : s.foundIt);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      header,
      Text(note ?? (p == null ? s.tapWhereRobot : s.tapAndTurn), key: const Key('pose-note'),
        style: searchProblem != null && !searching ? sub.copyWith(color: cs.error) : sub),
      if (p != null) ...[
        if (fitLine != null) Padding(padding: const EdgeInsets.only(top: 6), child: fitLine),
        const SizedBox(height: 10),
        HeadingControl(pose: p, onChanged: onHeading, label: s.faces, keyPrefix: 'pose'),
        const SizedBox(height: 8),
        Align(alignment: Alignment.centerRight, child: Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 8, children: [
          TextButton(key: const Key('pose-cancel'), onPressed: onCancel, child: Text(s.cancel)),
          FilledButton.icon(key: const Key('pose-confirm'), onPressed: onConfirm,
            icon: const Icon(Icons.my_location, size: 18), label: Text(s.setPosition)),
        ])),
      ],
    ]);
  }
}
