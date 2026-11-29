import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import '../app_language.dart';

/// A small compass for a goal's heading, drawn the way the map shows it (0° points right, counter-clockwise
/// positive). Dragging anywhere on it points the arrow at the finger.
class HeadingDial extends StatelessWidget {
  const HeadingDial({super.key, required this.yaw, required this.onChanged, this.size = 64});
  final double yaw;
  final ValueChanged<double> onChanged;
  final double size;

  void _point(Offset local) {
    final c = Offset(size / 2, size / 2);
    final d = local - c;
    if (d.distance < 4) return;
    // Screen y grows downward, map y upward. Snapped to 5°: a finger is not more precise than that.
    final deg = (math.atan2(-d.dy, d.dx) * 180 / math.pi / 5).round() * 5;
    onChanged(deg * math.pi / 180);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Semantics(label: context.strings.arrivalHeading((yaw * 180 / math.pi).round()), child: GestureDetector(
      onPanDown: (d) => _point(d.localPosition),
      onPanUpdate: (d) => _point(d.localPosition),
      child: SizedBox(width: size, height: size, child: CustomPaint(
        painter: _HeadingDialPainter(yaw, cs.primary, cs.outlineVariant, cs.surfaceContainerHighest))),
    ));
  }
}

class _HeadingDialPainter extends CustomPainter {
  _HeadingDialPainter(this.yaw, this.arrow, this.ring, this.fill);
  final double yaw;
  final Color arrow, ring, fill;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 2;
    canvas.drawCircle(c, r, Paint()..color = fill);
    canvas.drawCircle(c, r, Paint()..color = ring..style = PaintingStyle.stroke..strokeWidth = 2);
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      final o = c + Offset(math.cos(a), -math.sin(a)) * (r - 4);
      canvas.drawCircle(o, i.isEven ? 2.2 : 1.4, Paint()..color = ring);
    }
    final dir = Offset(math.cos(yaw), -math.sin(yaw));
    final tip = c + dir * (r - 6);
    final side = Offset(-dir.dy, dir.dx);
    final path = Path()
      ..moveTo(tip.dx, tip.dy)
      ..lineTo((c + side * 7 - dir * 6).dx, (c + side * 7 - dir * 6).dy)
      ..lineTo((c - dir * 2).dx, (c - dir * 2).dy)
      ..lineTo((c - side * 7 - dir * 6).dx, (c - side * 7 - dir * 6).dy)
      ..close();
    canvas.drawPath(path, Paint()..color = arrow);
  }

  @override
  bool shouldRepaint(covariant _HeadingDialPainter old) =>
      old.yaw != yaw || old.arrow != arrow || old.ring != ring || old.fill != fill;
}
