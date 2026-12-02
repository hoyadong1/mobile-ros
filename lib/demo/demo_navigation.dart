import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'demo_world.dart';

/// How a demo navigation goal ended, as action_msgs/GoalStatus codes.
enum DemoGoalEnd {
  succeeded(4),
  canceled(5),
  aborted(6);

  const DemoGoalEnd(this.code);
  final int code;
}

/// One goal the demo's Nav2 is working on.
class DemoGoal {
  DemoGoal(this.x, this.y, this.yaw, {this.onProgress, this.onEnd});
  final double x, y, yaw;
  /// Called a few times a second while driving: metres left along the path.
  final void Function(DemoGoal goal)? onProgress;
  /// Called once when the goal ends, with a reason for an abort.
  final void Function(DemoGoal goal, DemoGoalEnd end, String reason)? onEnd;

  List<({double x, double y})> path = const [];
  int _next = 0;
  double distanceLeft = 0;
  double started = 0;
  int recoveries = 0;
  bool _done = false;
  bool get done => _done;
}

/// The demo robot's navigation: a small Nav2. Plans on the map with A* (robot size and keep-out zones
/// included), follows the path, slows down in slow zones, tries again once when stuck, and reports
/// progress and the end like NavigateToPose. One goal at a time; a new goal replaces the old one.
class DemoNavigator {
  DemoNavigator(this.world);
  final DemoWorld world;

  /// The planning grid: one cell = [_cell] metres.
  static const _cell = 0.1;
  static const _cols = 100, _rows = 80;
  static const _clearance = DemoWorld.robotRadius + 0.05;
  Uint8List? _free; // 1 = the robot fits there
  /// Keep-out and speed masks as sent by the app (same size as the map), or null.
  Int8List? _keepout, _speed;

  DemoGoal? _goal;
  DemoGoal? get goal => _goal;
  /// The last planned path, for /plan.
  List<({double x, double y})> lastPath = const [];
  /// Bumped whenever [lastPath] changes.
  int pathVersion = 0;
  DateTime? _manualAt;

  /// A person drove the robot directly (joystick): navigation stays off the wheels for a moment.
  void manualCommand() => _manualAt = world.now();

  /// The keep-out mask (nav_msgs/OccupancyGrid data, 100 = keep out) or null to clear it.
  void setKeepout(List<int>? data) {
    _keepout = _mask(data);
    _free = null;
  }

  /// The speed mask (cell = speed percentage, 0 = no limit) or null.
  void setSpeed(List<int>? data) => _speed = _mask(data);

  static Int8List? _mask(List<int>? data) {
    if (data == null || data.length != DemoWorld.width * DemoWorld.height) return null;
    return Int8List.fromList([for (final v in data) v.clamp(-1, 100)]);
  }

  int _mapIndex(double x, double y) {
    final c = ((x - DemoWorld.originX) / DemoWorld.resolution).floor(),
        r = ((y - DemoWorld.originY) / DemoWorld.resolution).floor();
    if (c < 0 || r < 0 || c >= DemoWorld.width || r >= DemoWorld.height) return -1;
    return r * DemoWorld.width + c;
  }

  bool _kept(double x, double y) {
    final k = _keepout;
    if (k == null) return false;
    final i = _mapIndex(x, y);
    return i >= 0 && k[i] >= 100;
  }

  /// Whether the robot may be at ([x], [y]): it fits, and it does not touch a keep-out zone.
  bool allowed(double x, double y) {
    if (!world.fits(x, y, radius: _clearance)) return false;
    if (_keepout == null) return true;
    if (_kept(x, y)) return false;
    for (var i = 0; i < 8; i++) {
      final a = i * math.pi / 4;
      if (_kept(x + _clearance * math.cos(a), y + _clearance * math.sin(a))) return false;
    }
    return true;
  }

  /// The speed limit (0…1) where the robot is: 1 outside slow zones.
  double speedFactorAt(double x, double y) {
    final s = _speed;
    if (s == null) return 1;
    final i = _mapIndex(x, y);
    if (i < 0) return 1;
    final v = s[i];
    return v <= 0 ? 1 : (v / 100).clamp(0.1, 1.0).toDouble();
  }

  Uint8List _freeGrid() => _free ??= Uint8List.fromList([
        for (var r = 0; r < _rows; r++)
          for (var c = 0; c < _cols; c++) allowed(_cx(c), _cy(r)) ? 1 : 0,
      ]);

  static double _cx(int c) => DemoWorld.originX + (c + 0.5) * _cell;
  static double _cy(int r) => DemoWorld.originY + (r + 0.5) * _cell;
  static int _col(double x) => ((x - DemoWorld.originX) / _cell).floor().clamp(0, _cols - 1);
  static int _row(double y) => ((y - DemoWorld.originY) / _cell).floor().clamp(0, _rows - 1);

  /// A path from the robot to ([gx], [gy]) through free space, or null when there is none.
  List<({double x, double y})>? plan(double gx, double gy) {
    final free = _freeGrid();
    var goal = _row(gy) * _cols + _col(gx);
    // Like Nav2's planner tolerance (0.5 m): a goal just inside an obstacle's margin goes to the nearest
    // place the robot fits.
    final exact = free[goal] == 1;
    if (!exact) goal = _nearestFree(free, goal) ?? -1;
    if (goal < 0) return null;
    var start = _row(world.y) * _cols + _col(world.x);
    if (free[start] == 0) start = _nearestFree(free, start) ?? start;
    final cost = Float64List(_cols * _rows)..fillRange(0, _cols * _rows, double.infinity);
    final from = Int32List(_cols * _rows)..fillRange(0, _cols * _rows, -1);
    double h(int i) {
      final dx = (i % _cols - goal % _cols).abs(), dy = (i ~/ _cols - goal ~/ _cols).abs();
      return (math.max(dx, dy) + (math.sqrt2 - 1) * math.min(dx, dy)).toDouble();
    }

    final open = SplayTreeSet<(double, int)>((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    cost[start] = 0;
    open.add((h(start), start));
    while (open.isNotEmpty) {
      final (_, i) = open.first;
      open.remove(open.first);
      if (i == goal) break;
      final c = i % _cols, r = i ~/ _cols;
      for (var dr = -1; dr <= 1; dr++) {
        for (var dc = -1; dc <= 1; dc++) {
          if (dr == 0 && dc == 0) continue;
          final nc = c + dc, nr = r + dr;
          if (nc < 0 || nr < 0 || nc >= _cols || nr >= _rows) continue;
          final n = nr * _cols + nc;
          if (free[n] == 0) continue;
          // No cutting corners past a wall.
          if (dr != 0 && dc != 0 && (free[r * _cols + nc] == 0 || free[nr * _cols + c] == 0)) continue;
          final step = dr != 0 && dc != 0 ? math.sqrt2 : 1.0;
          final next = cost[i] + step;
          if (next >= cost[n]) continue;
          if (cost[n].isFinite) open.remove((cost[n] + h(n), n));
          cost[n] = next;
          from[n] = i;
          open.add((next + h(n), n));
        }
      }
    }
    if (from[goal] == -1 && goal != start) return null;
    final cells = <int>[];
    for (var i = goal; i != -1; i = from[i]) {
      cells.add(i);
      if (i == start) break;
    }
    final points = [for (final i in cells.reversed) (x: _cx(i % _cols), y: _cy(i ~/ _cols))];
    if (exact) points[points.length - 1] = (x: gx, y: gy);
    return _shorten(points);
  }

  int? _nearestFree(Uint8List free, int from) {
    final c0 = from % _cols, r0 = from ~/ _cols;
    for (var d = 1; d <= 5; d++) { // up to 0.5 m
      for (var dr = -d; dr <= d; dr++) {
        for (var dc = -d; dc <= d; dc++) {
          final c = c0 + dc, r = r0 + dr;
          if (c >= 0 && r >= 0 && c < _cols && r < _rows && free[r * _cols + c] == 1) return r * _cols + c;
        }
      }
    }
    return null;
  }

  bool _lineFree(({double x, double y}) a, ({double x, double y}) b) {
    final d = math.sqrt((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y));
    final n = math.max(1, (d / 0.05).ceil());
    for (var i = 0; i <= n; i++) {
      final t = i / n;
      if (!allowed(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)) return false;
    }
    return true;
  }

  /// Drops points a straight line can skip, so the robot drives straight instead of along cell steps.
  List<({double x, double y})> _shorten(List<({double x, double y})> points) {
    if (points.length <= 2) return points;
    final out = [points.first];
    var i = 0;
    while (i < points.length - 1) {
      var j = points.length - 1;
      while (j > i + 1 && !_lineFree(points[i], points[j])) {
        j--;
      }
      out.add(points[j]);
      i = j;
    }
    return out;
  }

  static double _length(List<({double x, double y})> path, double fromX, double fromY, int next) {
    var d = 0.0, px = fromX, py = fromY;
    for (var i = next; i < path.length; i++) {
      d += math.sqrt((path[i].x - px) * (path[i].x - px) + (path[i].y - py) * (path[i].y - py));
      px = path[i].x;
      py = path[i].y;
    }
    return d;
  }

  /// Starts driving to [goal]; a goal already running ends as canceled (replaced).
  void start(DemoGoal goal) {
    final old = _goal;
    if (old != null && !old._done) _end(old, DemoGoalEnd.canceled, 'Replaced by a new goal');
    _goal = goal;
    goal.started = world.elapsed;
    final path = plan(goal.x, goal.y);
    if (path == null) {
      _end(goal, DemoGoalEnd.aborted, 'No valid path to the goal');
      return;
    }
    _setPath(goal, path);
  }

  void _setPath(DemoGoal goal, List<({double x, double y})> path) {
    goal.path = path;
    goal._next = path.length > 1 ? 1 : 0;
    goal.distanceLeft = _length(path, world.x, world.y, goal._next);
    lastPath = path;
    pathVersion++;
    _progressAt = world.elapsed;
    _progressLeft = goal.distanceLeft;
  }

  /// Stops [goal] (or whatever runs when null). The robot stops.
  void cancel([DemoGoal? goal]) {
    final g = _goal;
    if (g == null || g._done || (goal != null && goal != g)) return;
    _end(g, DemoGoalEnd.canceled, '');
  }

  void _end(DemoGoal goal, DemoGoalEnd end, String reason) {
    if (goal._done) return;
    goal._done = true;
    _backingUntil = null;
    if (end == DemoGoalEnd.succeeded) world.goalsReached++;
    if (_goal == goal) {
      _goal = null;
      world.command(0, 0);
    }
    goal.onEnd?.call(goal, end, reason);
  }

  double _progressAt = 0, _progressLeft = 0;
  int _ticks = 0;
  /// Recovery under way: backing up until this world time (Nav2's backup behaviour), then plan again.
  double? _backingUntil;

  /// One step of following the path: runs before the world moves.
  void update(double dt) {
    final g = _goal;
    if (g == null || g._done) return;
    final manual = _manualAt;
    if (manual != null && world.now().difference(manual) < DemoWorld.commandTimeout) return;
    // Reached the next point (or the last one): move on.
    // Move on only at a path point: the straight lines between them are what was checked to be clear, and
    // cutting a corner early (at a door frame) runs the robot into the wall.
    while (g._next < g.path.length - 1 && _dist(g.path[g._next]) < 0.1) {
      g._next++;
    }
    final backing = _backingUntil;
    if (backing != null) {
      if (world.elapsed < backing) {
        world.command(-0.1, 0);
        return;
      }
      _backingUntil = null;
      final again = plan(g.x, g.y);
      if (again == null) {
        _end(g, DemoGoalEnd.aborted, 'No valid path to the goal');
        return;
      }
      _setPath(g, again);
    }
    final target = g.path[g._next];
    final last = g._next == g.path.length - 1;
    final d = _dist(target);
    g.distanceLeft = _length(g.path, world.x, world.y, g._next);
    if (last && d < 0.12) {
      final turn = _wrap(g.yaw - world.yaw);
      if (turn.abs() < 0.12) {
        _end(g, DemoGoalEnd.succeeded, '');
        return;
      }
      world.command(0, (2.0 * turn).clamp(-1.0, 1.0));
    } else {
      final heading = _wrap(math.atan2(target.y - world.y, target.x - world.x) - world.yaw);
      final limit = DemoWorld.maxLinear * speedFactorAt(world.x, world.y);
      // Turn on the spot when off course, so the robot stays on the checked line; slow toward each point
      // (it may be a corner) and toward the goal.
      final linear = heading.abs() > 0.3
          ? 0.0
          : limit * (1 - heading.abs() / 0.6) * math.min(1.0, d / 0.5 + 0.25);
      world.command(linear, (2.5 * heading).clamp(-DemoWorld.maxAngular, DemoWorld.maxAngular));
    }
    // Stuck: no progress for 6 s. Like Nav2's recoveries: back up a little and plan again, twice, then
    // give up.
    if (g.distanceLeft < _progressLeft - 0.1) {
      _progressLeft = g.distanceLeft;
      _progressAt = world.elapsed;
    } else if (world.elapsed - _progressAt > 6) {
      if (g.recoveries >= 2) {
        _end(g, DemoGoalEnd.aborted, 'The robot is stuck');
        return;
      }
      g.recoveries++;
      _backingUntil = world.elapsed + 1.5;
      _progressAt = world.elapsed + 1.5;
    }
    if (++_ticks % 5 == 0) g.onProgress?.call(g);
  }

  double _dist(({double x, double y}) p) => math.sqrt((p.x - world.x) * (p.x - world.x) + (p.y - world.y) * (p.y - world.y));
  static double _wrap(double a) => math.atan2(math.sin(a), math.cos(a));
}
