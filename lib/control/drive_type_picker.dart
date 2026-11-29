import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../l10n/generated/app_localizations.dart';
import '../robot_profile.dart';

IconData driveTypeIcon(DriveType d) => switch (d) {
  DriveType.differential => Icons.rotate_right,
  DriveType.holonomic => Icons.open_with,
  DriveType.ackermann => Icons.directions_car_outlined,
  DriveType.none => Icons.precision_manufacturing_outlined,
  DriveType.aerial => Icons.flight,
};

String driveTypeName(AppLocalizations s, DriveType d) => switch (d) {
  DriveType.differential => s.typeDiff,
  DriveType.holonomic => s.typeOmni,
  DriveType.ackermann => s.typeCar,
  DriveType.none => s.typeArm,
  DriveType.aerial => s.typeDrone,
};

String driveTypeHint(AppLocalizations s, DriveType d) => switch (d) {
  DriveType.differential => s.hintDiff,
  DriveType.holonomic => s.hintOmni,
  DriveType.ackermann => s.hintCar,
  DriveType.none => s.hintArm,
  DriveType.aerial => s.hintDrone,
};

/// First time on a robot: how does it move? The [suggested] profile (from its topics) is preselected;
/// [onChoose] gets it, or the defaults of the type picked instead (keeping the suggested topics that
/// still fit). The choice is the picker's own state, so the screen redrawing behind it (odometry,
/// camera) does not reset it.
class DriveTypePicker extends StatefulWidget {
  const DriveTypePicker({super.key, required this.suggested, required this.onChoose});

  final RobotProfile suggested;
  final ValueChanged<RobotProfile> onChoose;

  @override
  State<DriveTypePicker> createState() => _DriveTypePickerState();
}

class _DriveTypePickerState extends State<DriveTypePicker> {
  late DriveType selected = widget.suggested.drive;

  @override
  Widget build(BuildContext context) {
    final suggested = widget.suggested, s = context.strings;
    return Container(color: const Color(0xE60B1620), child: SafeArea(child: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 960),
      child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(s.howRobotMoves, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        // The topics stay as they are; only the frame is translated.
        Text('${s.suggestedFrom([
            '${driveTypeName(s, suggested.drive)}${suggested.hasBase ? ' · ${suggested.commandTopic}' : ''}',
            if (suggested.arm != null) '${s.robotArm} · ${suggested.arm!.trajectoryTopic}',
            if (suggested.arm?.gripperAction.isNotEmpty == true) s.gripper,
          ].join(', '))} ${s.changeLater}', textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFFB0C2CF))),
        const SizedBox(height: 18),
        // Equal-height cards (IntrinsicHeight + stretch) however long each hint is.
        IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final d in DriveType.values) Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4),
            child: InkWell(
              key: Key('type-${d.name}'), borderRadius: BorderRadius.circular(16),
              onTap: () => setState(() => selected = d),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: selected == d ? const Color(0xFF0E3B44) : const Color(0xFF16242F),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: selected == d ? const Color(0xFF4FD1C5) : const Color(0x33FFFFFF), width: 2)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  // Wrap, not Row: five cards get narrow on a phone, so the badge drops below the icon.
                  Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    Icon(driveTypeIcon(d), color: const Color(0xFF78E0CE)),
                    if (d == suggested.drive) Text(s.suggested, style: const TextStyle(color: Color(0xFF78E0CE),
                      fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 1)),
                  ]),
                  const SizedBox(height: 10),
                  // Long names ("Omnidirectional") shrink to one line instead of breaking mid-word.
                  FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
                    child: Text(driveTypeName(s, d), maxLines: 1,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16))),
                  const SizedBox(height: 4),
                  Text(driveTypeHint(s, d), style: const TextStyle(color: Color(0xFFB0C2CF), fontSize: 12, height: 1.35)),
                ]),
              ),
            ))),
        ])),
        const SizedBox(height: 18),
        FilledButton(
          key: const Key('profile-continue'),
          onPressed: () => widget.onChoose(selected == suggested.drive ? suggested : RobotProfile.defaults(selected,
            commandTopic: selected == DriveType.ackermann || selected == DriveType.aerial
                || suggested.drive == DriveType.aerial ? null : suggested.commandTopic,
            cameraTopic: suggested.cameraSource == CameraSource.rosImage ? suggested.cameraTopic : null,
            rtspUrl: suggested.rtspUrl, arm: suggested.arm)),
          child: Text(switch (selected) {
            DriveType.aerial => s.startFlying,
            DriveType.none => s.start,
            _ => s.startDriving,
          }),
        ),
      ])),
    ))));
  }
}
