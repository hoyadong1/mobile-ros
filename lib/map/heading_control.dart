import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../app_theme.dart';
import '../map_geometry.dart';
import 'heading_dial.dart';

/// Which way the robot faces at [pose]: a dial to drag (it turns the arrow on the map too), 45° steps,
/// and, with [robot] known, back to the direction of travel. Pressing and dragging on the map works as well.
class HeadingControl extends StatelessWidget {
  const HeadingControl({super.key, required this.pose, required this.onChanged, this.robot, this.label,
      this.keyPrefix = 'goal'});

  final Pose2D pose;
  final Pose2D? robot;
  final ValueChanged<double> onChanged;
  /// What the heading is called ('Faces' by default); a goal says "Faces …° on arrival".
  final String? label;
  /// Keys of the parts: `goal-heading`, `pose-heading-left`, …
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, g = pose;
    // Shown 0..359 (people read "270°" more easily than "-90°"); the 45° steps work from the same value.
    final degrees = ((g.yaw * 180 / math.pi).round() % 360 + 360) % 360;
    void setYaw(double yaw) => onChanged(math.atan2(math.sin(yaw), math.cos(yaw)));
    void step(int deg) {
      final snapped = ((degrees + deg) / 45).round() * 45;
      setYaw(snapped * math.pi / 180);
    }
    final r = robot;
    final travel = r == null ? null : math.atan2(g.y - r.y, g.x - r.x);
    const dense = VisualDensity(horizontal: -2, vertical: -2);
    final small = TextStyle(fontSize: 12, color: context.muted);
    return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
      Tooltip(message: context.strings.dragHeading,
        child: HeadingDial(key: Key('$keyPrefix-heading-dial'), yaw: g.yaw, onChanged: setYaw, size: 56)),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(keyPrefix == 'goal' ? context.strings.goalFacesOnArrival('$degrees') : '${label ?? context.strings.faces} $degrees°', key: Key('$keyPrefix-heading'),
          style: TextStyle(fontWeight: FontWeight.w700, color: context.ink)),
        Wrap(spacing: 10, children: [
          Text('X ${g.x.toStringAsFixed(2)} m', key: Key('$keyPrefix-metric-X'), style: small),
          Text('Y ${g.y.toStringAsFixed(2)} m', key: Key('$keyPrefix-metric-Y'), style: small),
        ]),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          IconButton(key: Key('$keyPrefix-heading-left'), tooltip: context.strings.turnLeft45, visualDensity: dense,
            onPressed: () => step(45), icon: const Icon(Icons.rotate_left)),
          IconButton(key: Key('$keyPrefix-heading-right'), tooltip: context.strings.turnRight45, visualDensity: dense,
            onPressed: () => step(-45), icon: const Icon(Icons.rotate_right)),
          if (travel != null)
            TextButton(key: const Key('goal-heading-travel'), onPressed: () => setYaw(travel),
              style: TextButton.styleFrom(foregroundColor: cs.primary, visualDensity: dense),
              child: Text(context.strings.travelDirection)),
        ]),
      ])),
    ]);
  }
}
