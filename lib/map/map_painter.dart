import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import '../app_theme.dart';
import '../costmap_layer.dart' show CostmapOverlay;
import '../map_geometry.dart';
import '../zones.dart';

/// Occupancy colours, calm like a floor plan: unknown is see-through (the page shows), free floor is the
/// lightest tone, walls are the strongest, and intermediate costs shade from floor towards blue.
class MapPalette {
  const MapPalette({required this.background, required this.floor, required this.wall, required this.cost});
  final Color background, floor, wall, cost;

  static const light = MapPalette(background: Color(0xFFE6ECF2), floor: Color(0xFFFFFFFF),
    wall: Color(0xFF34465A), cost: Color(0xFF9CC3EA));
  static const dark = MapPalette(background: Color(0xFF0B1218), floor: Color(0xFF223140),
    wall: Color(0xFFC3D2DF), cost: Color(0xFF3F6A93));
  static MapPalette of(BuildContext context) => context.isDark ? dark : light;

  /// Colour of one cell; null = unknown (transparent).
  Color? cell(int value) => value == -1 ? null
      : value <= 0 ? floor
      : value >= 100 ? wall
      : Color.lerp(floor, cost, 0.35 + 0.65 * value / 100)!;

  /// RGBA bytes for every occupancy value -1..100, so rasterising a large map does no per-cell Color work.
  Uint8List rgbaTable() {
    final table = Uint8List(102 * 4);
    for (var v = -1; v <= 100; v++) {
      final c = cell(v), i = (v + 1) * 4;
      if (c == null) continue; // all zero: transparent
      table[i] = (c.r * 255).round();
      table[i + 1] = (c.g * 255).round();
      table[i + 2] = (c.b * 255).round();
      table[i + 3] = 255;
    }
    return table;
  }
}

/// Square window (in grid cells, y counted from the map bottom) around the known cells plus a margin,
/// so a large SLAM canvas with a small explored area opens framed on what is known. Falls back to the
/// whole map when nothing is known.
Rect knownArea(List<int> cells, int width, int height, double resolution) {
  var minX = width, minY = height, maxX = -1, maxY = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (cells[y * width + x] == -1) continue;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
    }
  }
  if (maxX < 0) return Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  final margin = math.max(2, (0.5 / resolution).round()); // ~0.5 m around the explored area
  final minSide = (2.0 / resolution).ceil(); // never zoom closer than a 2 m window
  var side = math.max(math.max(maxX - minX, maxY - minY) + 1 + 2 * margin, minSide);
  side = math.min(side, math.max(width, height));
  final w = math.min(side, width).toDouble(), h = math.min(side, height).toDouble();
  final cx = (minX + maxX + 1) / 2, cy = (minY + maxY + 1) / 2;
  final left = (cx - w / 2).clamp(0.0, width - w), bottom = (cy - h / 2).clamp(0.0, height - h);
  return Rect.fromLTWH(left, bottom, w, h);
}

class MapPainter extends CustomPainter {
  MapPainter({required this.image, required this.mapData, required this.width, required this.height,
    required this.resolution, required this.origin, required this.robot, required this.goal,
    this.goalActive = false, this.path = const [], this.scan = const [], this.dragAnchor, this.dragYaw,
    this.setPose = false, this.places = const [], this.fleetRobots = const [], this.pendingPose,
    this.palette = MapPalette.light, this.previewScan = const [], this.costmaps = const [], this.zones = const [],
    this.zoneCorner});

  /// Keepout (red) and slow (amber) zones, and the first corner of one being drawn.
  final List<Zone> zones;
  final math.Point<double>? zoneCorner;


  /// Nav2's costmaps, drawn over the grid and under everything else.
  final List<CostmapOverlay> costmaps;

  /// The laser as it would sit with the robot at [pendingPose] (Set pose), drawn in purple.
  final List<math.Point<double>> previewScan;

  final MapPalette palette;

  final ui.Image? image; // pre-rendered grid; null until the first rasterisation finishes
  final List<int> mapData;
  final int width, height;
  final double resolution;
  final Pose2D origin;
  final Pose2D? robot, goal;

  /// Where the person says the robot is (Set pose), drawn in purple until confirmed.
  final Pose2D? pendingPose;
  final bool goalActive, setPose;
  final List<math.Point<double>> path, scan;
  final Offset? dragAnchor;
  final double? dragYaw;
  /// Saved places, drawn as labelled pins.
  final List<(String, Pose2D)> places;
  /// Named robots whose poses are already expressed in this map's frame.
  final List<(String, Pose2D)> fleetRobots;

  bool get showRobot => robot != null;

  Offset _px(Size size, double x, double y) {
    final p = worldToScreen(x, y, size.width, size.height, width, height, resolution, origin.x, origin.y, origin.yaw);
    return Offset(p.x, p.y);
  }

  /// Screen angle of a world heading (screen y points down; the map origin may be rotated).
  double _screenAngle(double yaw) => -(yaw - origin.yaw);

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / width;
    final grid = image;
    if (grid != null) {
      canvas.drawImageRect(grid, Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), Offset.zero & size,
          // Smoothed so walls read as lines, not stair-stepped pixels.
          Paint()..filterQuality = FilterQuality.medium);
    } else {
      final paint = Paint();
      final clip = canvas.getLocalClipBounds();
      final x0 = math.max(0, (clip.left / cell).floor()), x1 = math.min(width, (clip.right / cell).ceil());
      final r0 = math.max(0, (clip.top / cell).floor()), r1 = math.min(height, (clip.bottom / cell).ceil());
      for (var row = r0; row < r1; row++) {
        for (var x = x0; x < x1; x++) {
          final c = palette.cell(mapData[(height - 1 - row) * width + x]);
          if (c == null) continue;
          paint.color = c;
          canvas.drawRect(Rect.fromLTWH(x * cell, row * cell, cell, cell), paint);
        }
      }
    }
    final metre = cell / resolution; // canvas px per metre
    for (final c in costmaps) {
      final (topLeft, topRight, bottomLeft) = c.corners();
      final p0 = _px(size, topLeft.x, topLeft.y), p1 = _px(size, topRight.x, topRight.y);
      final p2 = _px(size, bottomLeft.x, bottomLeft.y);
      final w = c.width.toDouble(), h = c.height.toDouble();
      // Picture pixels → canvas: the picture's own x and y axes land on the vectors p0→p1 and p0→p2.
      final m = Float64List.fromList([
        (p1.dx - p0.dx) / w, (p1.dy - p0.dy) / w, 0, 0,
        (p2.dx - p0.dx) / h, (p2.dy - p0.dy) / h, 0, 0,
        0, 0, 1, 0,
        p0.dx, p0.dy, 0, 1,
      ]);
      canvas.save();
      canvas.transform(m);
      canvas.drawImageRect(c.image, Rect.fromLTWH(0, 0, w, h), Rect.fromLTWH(0, 0, w, h),
          Paint()..filterQuality = FilterQuality.low);
      canvas.restore();
    }

    for (final z in zones) {
      final keep = z.kind == ZoneKind.keepout;
      final color = keep ? const Color(0xFFC62828) : const Color(0xFFEF8F00);
      final a = _px(size, z.left, z.top), b = _px(size, z.right, z.bottom);
      final rect = Rect.fromPoints(a, b);
      canvas.drawRect(rect, Paint()..color = color.withValues(alpha: 0.22));
      canvas.drawRect(rect, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = math.max(1.5, 0.03 * metre));
    }
    final corner = zoneCorner;
    if (corner != null) {
      canvas.drawCircle(_px(size, corner.x, corner.y), math.max(5.0, 0.08 * metre), Paint()..color = const Color(0xFFC62828));
    }

    if (scan.isNotEmpty) {
      final dots = Paint()..color = const Color(0xFFFF6D3F).withValues(alpha: 0.75)..strokeCap = StrokeCap.round
        ..strokeWidth = math.max(1.6, 0.035 * metre);
      canvas.drawPoints(ui.PointMode.points, [for (final p in scan) _px(size, p.x, p.y)], dots);
    }
    if (previewScan.isNotEmpty) {
      final dots = Paint()..color = const Color(0xFF8E24AA).withValues(alpha: 0.85)..strokeCap = StrokeCap.round
        ..strokeWidth = math.max(2.0, 0.045 * metre);
      canvas.drawPoints(ui.PointMode.points, [for (final p in previewScan) _px(size, p.x, p.y)], dots);
    }
    if (path.length > 1) {
      final line = ui.Path()..moveTo(_px(size, path.first.x, path.first.y).dx, _px(size, path.first.x, path.first.y).dy);
      for (final p in path.skip(1)) {
        final o = _px(size, p.x, p.y);
        line.lineTo(o.dx, o.dy);
      }
      canvas.drawPath(line, Paint()..style = PaintingStyle.stroke..color = const Color(0xCC1E88E5)
        ..strokeWidth = math.max(2.5, 0.06 * metre)..strokeJoin = StrokeJoin.round..strokeCap = StrokeCap.round);
    }
    // Labels never sit on each other: one that would overlap an earlier one moves down below it (two
    // places saved at almost the same spot both stay readable).
    final taken = <Rect>[];
    for (final (name, at) in places) {
      final o = _px(size, at.x, at.y);
      final r = math.max(5.0, 0.1 * metre);
      canvas.drawCircle(o, r, Paint()..color = const Color(0xFF6A1B9A));
      canvas.drawCircle(o, r, Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 1.5);
      final label = TextPainter(text: TextSpan(text: name, style: TextStyle(color: const Color(0xFF4A148C),
          fontSize: math.max(10.0, 0.25 * metre), fontWeight: FontWeight.w700,
          shadows: const [Shadow(color: Colors.white, blurRadius: 3)])), textDirection: TextDirection.ltr)..layout();
      var box = Rect.fromLTWH(o.dx - label.width / 2, o.dy + r + 2, label.width, label.height);
      for (var i = 0; i < 8 && taken.any((t) => t.overlaps(box)); i++) {
        box = box.shift(Offset(0, label.height));
      }
      taken.add(box);
      label.paint(canvas, box.topLeft);
    }
    final g = goal;
    if (g != null) {
      _marker(canvas, _px(size, g.x, g.y), _screenAngle(g.yaw), math.max(9.0, 0.18 * metre),
        goalActive ? const Color(0xFF2E7D32) : const Color(0xFF43A047));
    }

    final anchor = dragAnchor;
    if (anchor != null) {
      final yaw = dragYaw;
      final color = setPose ? const Color(0xFF8E24AA) : const Color(0xFF43A047);
      if (yaw == null) {
        canvas.drawCircle(anchor, math.max(8.0, 0.2 * metre), Paint()..color = color.withValues(alpha: 0.5));
      } else {
        _arrow(canvas, anchor, _screenAngle(yaw), math.max(14.0, 0.4 * metre), color, flag: true);
      }
    }
    final r = robot;
    if (r != null) {
      _marker(canvas, _px(size, r.x, r.y), _screenAngle(r.yaw), math.max(10.0, 0.22 * metre),
        const Color(0xFF1565C0), halo: true);
    }
    final pp = pendingPose; // above the robot: it is what the person is editing
    if (pp != null) {
      _marker(canvas, _px(size, pp.x, pp.y), _screenAngle(pp.yaw), math.max(10.0, 0.22 * metre),
        const Color(0xFF8E24AA), halo: true);
    }
    // Markers first, then name tags in pills that move aside when two robots stand close together.
    final radius = math.max(10.0, 0.22 * metre);
    for (final (_, pose) in fleetRobots) {
      _marker(canvas, _px(size, pose.x, pose.y), _screenAngle(pose.yaw), radius, const Color(0xFF1565C0), halo: true);
    }
    final placed = <Rect>[];
    for (final (name, pose) in fleetRobots) {
      final at = _px(size, pose.x, pose.y);
      final label = TextPainter(text: TextSpan(text: name, style: const TextStyle(
        color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)), textDirection: TextDirection.ltr)..layout();
      final w = label.width + 12, h = label.height + 4;
      final options = [
        Rect.fromLTWH(at.dx - w / 2, at.dy + radius + 4, w, h), // below
        Rect.fromLTWH(at.dx - w / 2, at.dy - radius - 4 - h, w, h), // above
        Rect.fromLTWH(at.dx + radius + 4, at.dy - h / 2, w, h), // right
        Rect.fromLTWH(at.dx - radius - 4 - w, at.dy - h / 2, w, h), // left
      ];
      final box = options.firstWhere((r) => !placed.any((p) => p.overlaps(r)), orElse: () => options.first);
      placed.add(box);
      canvas.drawRRect(RRect.fromRectAndRadius(box, Radius.circular(h / 2)),
          Paint()..color = const Color(0xFF1565C0).withValues(alpha: 0.92));
      label.paint(canvas, box.topLeft + const Offset(6, 2));
    }
  }

  /// A disc with a white chevron pointing along its heading (robot: blue with a halo; goal: green).
  void _marker(Canvas canvas, Offset at, double angle, double radius, Color color, {bool halo = false}) {
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.rotate(angle);
    if (halo) canvas.drawCircle(Offset.zero, radius * 1.6, Paint()..color = color.withValues(alpha: 0.16));
    {
      // A beam in the facing direction (as map apps do), readable at any size and angle.
      final beam = ui.Path()
        ..moveTo(0, 0)
        ..arcTo(Rect.fromCircle(center: Offset.zero, radius: radius * 3.2), -0.42, 0.84, false)
        ..close();
      canvas.drawPath(beam, Paint()..shader = ui.Gradient.radial(Offset.zero, radius * 3.2,
          [color.withValues(alpha: 0.45), color.withValues(alpha: 0)]));
    }
    canvas.drawCircle(Offset.zero, radius, Paint()..color = color);
    canvas.drawCircle(Offset.zero, radius, Paint()..color = Colors.white..style = PaintingStyle.stroke
      ..strokeWidth = math.max(2.0, radius * 0.16));
    final chevron = ui.Path()
      // Long and slim (the point is much farther out than the back corners), so at no angle can the
      // back be read as the point.
      ..moveTo(radius * 0.8, 0)
      ..lineTo(-radius * 0.45, -radius * 0.34)
      ..lineTo(-radius * 0.18, 0)
      ..lineTo(-radius * 0.45, radius * 0.34)
      ..close();
    canvas.drawPath(chevron, Paint()..color = Colors.white);
    canvas.restore();
  }

  /// A heading marker: a disc (robot body) or a flag dot, with an arrow along [angle].
  void _arrow(Canvas canvas, Offset at, double angle, double radius, Color color, {bool flag = false}) {
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.rotate(angle);
    final fill = Paint()..color = color;
    final outline = Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = math.max(2.0, radius * 0.18);
    if (flag) {
      canvas.drawCircle(Offset.zero, radius * 0.55, fill);
      canvas.drawCircle(Offset.zero, radius * 0.55, outline);
    }
    final tip = ui.Path()
      ..moveTo(radius * 1.7, 0)
      ..lineTo(radius * 0.55, -radius * 0.55)
      ..lineTo(radius * 0.55, radius * 0.55)
      ..close();
    canvas.drawPath(tip, fill);
    canvas.drawPath(tip, outline);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
