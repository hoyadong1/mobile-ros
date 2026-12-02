import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'demo_navigation.dart';
import 'missions.dart';

/// What an occupied cell of the demo home is made of: how tall it is and its colour, for the camera.
enum DemoMaterial {
  none(0, 0),
  wall(2.4, 0xE6DCCB),
  sofa(0.45, 0x3B6FB6),
  table(0.45, 0x8B5A2B),
  counter(0.9, 0x9AA0A6),
  island(0.9, 0xF2F2F2),
  bed(0.5, 0x8E6BBF),
  desk(0.75, 0x6D4C41),
  pillar(2.4, 0x8A8F96);

  const DemoMaterial(this.height, this.rgb);
  final double height;
  final int rgb;
}

/// A named part of the demo home, for missions ("drive to the kitchen") and saved places.
class DemoRoom {
  const DemoRoom(this.id, this.minX, this.minY, this.maxX, this.maxY);
  /// Stable id (`living`, `kitchen`, `bedroom`, `study`); the screen shows a translated name.
  final String id;
  final double minX, minY, maxX, maxY;
  bool contains(double x, double y) => x >= minX && x <= maxX && y >= minY && y <= maxY;
  ({double x, double y}) get center => (x: (minX + maxX) / 2, y: (minY + maxY) / 2);
}

/// The robot nobody has to own: a small home on a map, a differential-drive robot the size of a
/// TurtleBot3 Waffle, its laser and battery, moved forward in real time. Everything the demo connection
/// sends is read from here, and everything it receives (velocity commands) lands here, so several
/// connections (each tool screen opens its own) see the same robot.
///
/// Map coordinates in metres; the map spans x -5…5, y -4…4 with the origin in the middle of the home.
class DemoWorld {
  DemoWorld({DateTime Function()? clock, this.autoTick = true}) : _clock = clock ?? DateTime.now {
    _buildHome();
  }

  final DateTime Function() _clock;
  /// The robot's Nav2: drives it to goals (runs before each step).
  late final navigator = DemoNavigator(this);
  /// The missions judged on this world (see [DemoMissions]).
  late final missions = DemoMissions(this);
  /// Whether the world moves on its own (a 20 Hz timer while a connection is open). Tests turn it off
  /// and call [tick] themselves.
  final bool autoTick;

  // ---------------------------------------------------------------- the map

  static const resolution = 0.05, originX = -5.0, originY = -4.0;
  static const width = 200, height = 160;
  /// Row-major from the bottom-left corner, as nav_msgs/OccupancyGrid: 0 free, 100 occupied.
  final grid = Int8List(width * height);
  /// What fills each occupied cell (a [DemoMaterial] index), for the camera.
  final material = Uint8List(width * height);

  static const rooms = [
    DemoRoom('living', -5, -4, 1, 1),
    DemoRoom('kitchen', 1, -4, 5, 0.5),
    DemoRoom('bedroom', 1, 0.5, 5, 4),
    DemoRoom('study', -5, 1, 1, 4),
  ];

  DemoRoom? roomAt(double x, double y) {
    for (final r in rooms) {
      if (r.contains(x, y)) return r;
    }
    return null;
  }

  void _fill(double x0, double y0, double x1, double y1, [DemoMaterial what = DemoMaterial.wall]) {
    final c0 = ((x0 - originX) / resolution).floor().clamp(0, width - 1);
    final c1 = ((x1 - originX) / resolution).ceil().clamp(0, width);
    final r0 = ((y0 - originY) / resolution).floor().clamp(0, height - 1);
    final r1 = ((y1 - originY) / resolution).ceil().clamp(0, height);
    for (var r = r0; r < r1; r++) {
      for (var c = c0; c < c1; c++) {
        grid[r * width + c] = 100;
        material[r * width + c] = what.index;
      }
    }
  }

  void _clear(double x0, double y0, double x1, double y1) {
    final c0 = ((x0 - originX) / resolution).floor().clamp(0, width - 1);
    final c1 = ((x1 - originX) / resolution).ceil().clamp(0, width);
    final r0 = ((y0 - originY) / resolution).floor().clamp(0, height - 1);
    final r1 = ((y1 - originY) / resolution).ceil().clamp(0, height);
    for (var r = r0; r < r1; r++) {
      for (var c = c0; c < c1; c++) {
        grid[r * width + c] = 0;
        material[r * width + c] = 0;
      }
    }
  }

  void _buildHome() {
    const t = 0.1; // wall thickness
    // Outside walls.
    _fill(-5, -4, 5, -4 + t);
    _fill(-5, 4 - t, 5, 4);
    _fill(-5, -4, -5 + t, 4);
    _fill(5 - t, -4, 5, 4);
    // Inside walls, with doors.
    _fill(1 - t / 2, -4, 1 + t / 2, 4); // living/study | kitchen/bedroom
    _clear(1 - t, -2.3, 1 + t, -1.3); // door living ↔ kitchen
    _clear(1 - t, 2.0, 1 + t, 3.0); // door study ↔ bedroom
    _fill(1, 0.5 - t / 2, 5, 0.5 + t / 2); // kitchen | bedroom
    _clear(2.5, 0.5 - t, 3.5, 0.5 + t); // door kitchen ↔ bedroom
    _fill(-5, 1 - t / 2, 1, 1 + t / 2); // living | study
    _clear(-2.5, 1 - t, -1.4, 1 + t); // door living ↔ study
    // Furniture.
    _fill(-4.6, -3.7, -2.6, -3.0, DemoMaterial.sofa);
    _fill(-1.6, -1.3, -0.6, -0.5, DemoMaterial.table); // coffee table
    _fill(3.7, -3.9, 4.9, -1.6, DemoMaterial.counter); // kitchen counter
    _fill(2.2, -3.0, 3.0, -2.3, DemoMaterial.island); // kitchen island
    _fill(3.2, 2.1, 4.9, 3.9, DemoMaterial.bed);
    _fill(-4.9, 3.1, -3.7, 3.9, DemoMaterial.desk);
    _fill(-0.7, 2.3, -0.3, 2.7, DemoMaterial.pillar);
  }

  /// What is at ([x], [y]): null for free space (outside the map is a wall).
  DemoMaterial? materialAt(double x, double y) {
    final c = ((x - originX) / resolution).floor(), r = ((y - originY) / resolution).floor();
    if (c < 0 || r < 0 || c >= width || r >= height) return DemoMaterial.wall;
    final i = r * width + c;
    return grid[i] >= 50 ? DemoMaterial.values[material[i]] : null;
  }

  /// Whether the map is occupied at ([x], [y]); outside the map counts as occupied.
  bool occupied(double x, double y) {
    final c = ((x - originX) / resolution).floor(), r = ((y - originY) / resolution).floor();
    if (c < 0 || r < 0 || c >= width || r >= height) return true;
    return grid[r * width + c] >= 50;
  }

  /// Whether a round robot of [radius] fits at ([x], [y]).
  bool fits(double x, double y, {double radius = robotRadius}) {
    if (occupied(x, y)) return false;
    for (var i = 0; i < 16; i++) {
      final a = i * math.pi / 8;
      if (occupied(x + radius * math.cos(a), y + radius * math.sin(a))) return false;
    }
    return true;
  }

  /// Distance to the first occupied cell from ([x], [y]) along [angle], or null past [maxRange].
  double? raycast(double x, double y, double angle, {double maxRange = scanRangeMax}) {
    const step = resolution / 2;
    final dx = math.cos(angle) * step, dy = math.sin(angle) * step;
    var px = x, py = y;
    for (var d = step; d <= maxRange; d += step) {
      px += dx;
      py += dy;
      if (occupied(px, py)) return d;
    }
    return null;
  }

  // ---------------------------------------------------------------- the robot

  static const robotRadius = 0.2, maxLinear = 0.26, maxAngular = 1.82;
  static const linearAccel = 1.0, angularAccel = 3.0;
  static const scanRangeMin = 0.12, scanRangeMax = 3.5, scanBeams = 360;
  /// How long a velocity command keeps the robot moving (the real robots' command timeout).
  static const commandTimeout = Duration(milliseconds: 500);
  static const start = (x: -3.0, y: -1.5, yaw: 0.0);

  double x = start.x, y = start.y, yaw = start.yaw;
  /// Current speeds (after acceleration limits) and the last commanded ones.
  double linear = 0, angular = 0;
  double _wantLinear = 0, _wantAngular = 0;
  DateTime? _commandAt;
  /// Times the robot ran into something (the drive stops instead of going through).
  int bumps = 0;
  /// Total distance driven and total turning in radians (both always growing), for missions.
  double travelled = 0, turned = 0;
  /// Battery charge 0…1.
  double battery = 0.87;

  /// Navigation goals reached and patrols finished with every stop (for missions).
  int goalsReached = 0, patrolsFinished = 0;

  /// Nav2's collision monitor: what it does now (nav2_msgs/CollisionMonitorState action_type: 0 nothing,
  /// 1 stop, 2 slow down) and the zone that decided.
  int collisionAction = 0;
  String collisionPolygon = '';
  static const stopClearance = 0.12, slowClearance = 0.4;

  /// Free space in front of the robot, within its own width (the strip it would sweep driving straight
  /// on), like a collision monitor's footprint polygon: a wall beside the path, such as a door frame being
  /// passed, does not count.
  double clearanceAhead() {
    var nearest = double.infinity;
    final c = math.cos(yaw), s = math.sin(yaw);
    for (var i = -4; i <= 4; i++) {
      final lateral = robotRadius * i / 4;
      // Start on the robot's front edge at this offset and look straight ahead.
      final edge = math.sqrt(math.max(0, robotRadius * robotRadius - lateral * lateral));
      final sx = x - s * lateral + c * edge, sy = y + c * lateral + s * edge;
      final d = raycast(sx, sy, yaw, maxRange: 1.0);
      if (d != null) nearest = math.min(nearest, d);
    }
    return nearest;
  }

  /// A velocity command (geometry_msgs/Twist linear.x, angular.z), clamped to what the robot can do.
  void command(double linearX, double angularZ) {
    _wantLinear = linearX.clamp(-maxLinear, maxLinear).toDouble();
    _wantAngular = angularZ.clamp(-maxAngular, maxAngular).toDouble();
    _commandAt = _clock();
  }

  /// Puts the robot at a pose, stopped (a reset, or a test).
  void place(double px, double py, double pyaw) {
    x = px;
    y = py;
    yaw = _wrap(pyaw);
    linear = angular = _wantLinear = _wantAngular = 0;
    _commandAt = null;
  }

  static double _wrap(double a) => math.atan2(math.sin(a), math.cos(a));

  static double _toward(double value, double target, double maxStep) =>
      value + (target - value).clamp(-maxStep, maxStep);

  /// Moves the world [dt] seconds forward.
  void tick(double dt) {
    final at = _commandAt;
    final fresh = at != null && _clock().difference(at) < commandTimeout;
    var wantL = fresh ? _wantLinear : 0.0;
    final wantA = fresh ? _wantAngular : 0.0;
    // The collision monitor between the commands and the wheels: forward motion slows near something
    // ahead and stops just before it (turning and backing away stay allowed).
    if (wantL > 0 || linear > 0) {
      final clear = clearanceAhead();
      if (clear < stopClearance) {
        collisionAction = 1;
        collisionPolygon = 'FootprintStop';
        wantL = math.min(wantL, 0);
        if (linear > 0) linear = 0;
      } else if (clear < slowClearance) {
        collisionAction = 2;
        collisionPolygon = 'PolygonSlow';
        wantL = math.min(wantL, maxLinear * 0.4);
      } else {
        collisionAction = 0;
        collisionPolygon = '';
      }
    } else {
      collisionAction = 0;
      collisionPolygon = '';
    }
    linear = _toward(linear, wantL, linearAccel * dt);
    angular = _toward(angular, wantA, angularAccel * dt);
    final nyaw = _wrap(yaw + angular * dt);
    final mid = yaw + angular * dt / 2;
    final nx = x + linear * math.cos(mid) * dt, ny = y + linear * math.sin(mid) * dt;
    if (linear != 0 && !fits(nx, ny)) {
      // Ran into something: stop where it is (still allowed to turn).
      if (linear.abs() > 0.02) bumps++;
      linear = 0;
      _wantLinear = 0;
    } else {
      travelled += math.sqrt((nx - x) * (nx - x) + (ny - y) * (ny - y));
      x = nx;
      y = ny;
    }
    turned += (angular * dt).abs();
    yaw = nyaw;
    battery = math.max(0.05, battery - dt * (0.00004 + 0.0004 * linear.abs()));
    elapsed += dt;
  }

  /// Seconds of world time so far.
  double elapsed = 0;

  /// The laser's ranges (null = no return), from the laser's own position (base_scan) counter-clockwise
  /// from straight behind, as a TurtleBot3 LDS: index i is angle -π + i·2π/beams.
  List<double?> scan() {
    final sx = x + scanOffsetX * math.cos(yaw), sy = y + scanOffsetX * math.sin(yaw);
    return [
      for (var i = 0; i < scanBeams; i++)
        _clipRange(raycast(sx, sy, yaw - math.pi + i * 2 * math.pi / scanBeams)),
    ];
  }

  static double? _clipRange(double? r) => r == null || r < scanRangeMin ? null : r;

  /// Where the laser sits on the robot (base_link → base_scan), as on a TurtleBot3 Waffle.
  static const scanOffsetX = -0.064, scanHeight = 0.122;

  // ---------------------------------------------------------------- running

  final _ticks = StreamController<double>.broadcast(sync: true);
  /// One event per world step (its length in seconds), after the world moved.
  Stream<double> get ticks => _ticks.stream;
  Timer? _timer;
  int _users = 0;
  DateTime? _lastTick;

  /// A connection opened on this world: the world starts moving with the first one.
  void attach() {
    _users++;
    if (!autoTick || _timer != null) return;
    _lastTick = _clock();
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      final now = _clock();
      final dt = (now.difference(_lastTick!).inMicroseconds / 1e6).clamp(0.0, 0.2).toDouble();
      _lastTick = now;
      step(dt);
    });
  }

  /// A connection closed: the world stops with the last one (and keeps where the robot is).
  void detach() {
    if (_users > 0) _users--;
    if (_users == 0) {
      _timer?.cancel();
      _timer = null;
    }
  }

  /// Moves the world and tells the connections.
  void step(double dt) {
    navigator.update(dt);
    tick(dt);
    if (!_ticks.isClosed) _ticks.add(dt);
  }

  /// Wall-clock time for message stamps.
  DateTime now() => _clock();
}
