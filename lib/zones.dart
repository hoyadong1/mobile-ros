import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'map_geometry.dart';
import 'ros_client.dart';

/// What a zone does: keep the robot out, or slow it down.
enum ZoneKind { keepout, slow }

/// A rectangle on the map (map frame, metres) the robot keeps out of or slows down in.
class Zone {
  const Zone(this.kind, this.x0, this.y0, this.x1, this.y1, {this.percent = 30});

  final ZoneKind kind;
  final double x0, y0, x1, y1;
  /// For [ZoneKind.slow]: the speed allowed, in percent of the robot's maximum (1–99).
  final int percent;

  double get left => x0 < x1 ? x0 : x1;
  double get right => x0 < x1 ? x1 : x0;
  double get bottom => y0 < y1 ? y0 : y1;
  double get top => y0 < y1 ? y1 : y0;
  bool contains(double x, double y) => x >= left && x <= right && y >= bottom && y <= top;

  Map<String, dynamic> toJson() => {'kind': kind.name, 'x0': x0, 'y0': y0, 'x1': x1, 'y1': y1, 'percent': percent};
  static Zone? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = ZoneKind.values.where((k) => k.name == j['kind']).firstOrNull;
    final c = [j['x0'], j['y0'], j['x1'], j['y1']];
    if (kind == null || c.any((v) => v is! num)) return null;
    return Zone(kind, (c[0] as num).toDouble(), (c[1] as num).toDouble(), (c[2] as num).toDouble(),
        (c[3] as num).toDouble(), percent: ((j['percent'] as num?) ?? 30).toInt().clamp(1, 99));
  }
}

/// The zones drawn for one robot (saved on this phone, by robot like places).
class ZoneBook extends ChangeNotifier {
  ZoneBook(this.robot);
  final String robot;
  List<Zone> _zones = const [];
  bool _loaded = false;
  List<Zone> get zones => _zones;
  bool get loaded => _loaded;
  String get _key => 'zones:$robot';

  Future<void> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      final list = raw == null ? const [] : jsonDecode(raw) as List;
      _zones = [for (final z in list) ?Zone.fromJson(z)];
    } catch (_) {
      _zones = const [];
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _save() async {
    notifyListeners();
    try {
      await (await SharedPreferences.getInstance()).setString(_key, jsonEncode([for (final z in _zones) z.toJson()]));
    } catch (_) { /* kept for this session */ }
  }

  Future<void> add(Zone zone) {
    _zones = [..._zones, zone];
    return _save();
  }

  Future<void> remove(Zone zone) {
    _zones = [for (final z in _zones) if (!identical(z, zone)) z];
    return _save();
  }
}

/// A Nav2 costmap filter as its filter info server describes it (nav2_msgs/CostmapFilterInfo): which
/// mask topic it reads and how mask values turn into what it does (value = base + multiplier × cell).
class FilterInfo {
  const FilterInfo({required this.type, required this.maskTopic, this.base = 0, this.multiplier = 1});

  /// 0 keepout, 1 speed limit in percent, 2 speed limit in m/s, 3 binary.
  final int type;
  final String maskTopic;
  final double base, multiplier;

  bool get isKeepout => type == 0;
  bool get isSpeedPercent => type == 1;

  static FilterInfo? fromMessage(Map<String, dynamic> msg) {
    final type = msg['type'], topic = msg['filter_mask_topic'];
    if (type is! num || topic is! String || topic.isEmpty) return null;
    return FilterInfo(type: type.toInt(), maskTopic: topic, base: (msg['base'] as num?)?.toDouble() ?? 0,
        multiplier: (msg['multiplier'] as num?)?.toDouble() ?? 1);
  }

  /// The mask cell value that makes this filter do [value] (100 = keep out, or a speed percentage).
  int cellFor(double value) {
    if (multiplier == 0) return 0;
    return ((value - base) / multiplier).round().clamp(0, 100);
  }
}

/// The shape of the map a mask must match.
typedef MaskGrid = ({int width, int height, double resolution, Pose2D origin, String frame});

/// The mask for [kind] on [grid]: cells inside a zone of that kind say what [info] needs (100 = keep out, or
/// the zone's speed percentage); every other cell is 0, which both filters read as "nothing here". Where slow
/// zones overlap, the slower one wins.
List<int> zoneMask(List<Zone> zones, ZoneKind kind, MaskGrid grid, FilterInfo info) {
  final cells = List<int>.filled(grid.width * grid.height, 0);
  final mine = [for (final z in zones) if (z.kind == kind) z];
  if (mine.isEmpty) return cells;
  final r = grid.resolution;
  for (var j = 0; j < grid.height; j++) {
    for (var i = 0; i < grid.width; i++) {
      final p = grid.origin.apply((i + 0.5) * r, (j + 0.5) * r);
      int? value;
      for (final z in mine) {
        if (!z.contains(p.x, p.y)) continue;
        final v = kind == ZoneKind.keepout ? info.cellFor(100) : info.cellFor(z.percent.toDouble());
        value = value == null ? v : (kind == ZoneKind.slow ? (v < value ? v : value) : v);
      }
      if (value != null) cells[j * grid.width + i] = value;
    }
  }
  return cells;
}

/// An OccupancyGrid message carrying [cells] on [grid].
Map<String, dynamic> maskMessage(List<int> cells, MaskGrid grid) => {
  'header': {'frame_id': grid.frame, 'stamp': {'sec': 0, 'nanosec': 0}},
  'info': {
    'map_load_time': {'sec': 0, 'nanosec': 0},
    'resolution': grid.resolution, 'width': grid.width, 'height': grid.height,
    'origin': {
      'position': {'x': grid.origin.x, 'y': grid.origin.y, 'z': 0.0},
      'orientation': {'x': 0.0, 'y': 0.0, 'z': math.sin(grid.origin.yaw / 2), 'w': math.cos(grid.origin.yaw / 2)},
    },
  },
  'data': cells,
};

/// Sends a robot the masks of its Nav2 keepout and speed filters from a [ZoneBook]: reads the filters'
/// info topics, and on every change of zones (or of the map) publishes each filter's mask, latched, so
/// Nav2 picks it up whenever it (re)starts. A robot without these filters gets nothing.
class ZoneSync {
  ZoneSync(this.ros, this.book, {required this.infoTopics});

  final RosClient ros;
  final ZoneBook book;
  /// The robot's filter info topics (nav2_msgs/CostmapFilterInfo). Which is which comes from each
  /// message's type: 0 keepout, 1 or 2 speed.
  final List<String> infoTopics;

  FilterInfo? keepout, speed;
  /// Called when the robot's filters became known (to offer the zone kinds it supports).
  VoidCallback? changed;
  MaskGrid? _grid;
  final _subs = <StreamSubscription<Map<String, dynamic>>>[];
  final _publishers = <String, RosPublisher>{};

  /// Whether the robot can take zones of [kind].
  bool supports(ZoneKind kind) => kind == ZoneKind.keepout ? keepout != null : speed?.isSpeedPercent == true;

  void start() {
    for (final topic in infoTopics) {
      _subs.add(ros.subscribe(topic).listen((msg) {
        final info = FilterInfo.fromMessage(msg);
        if (info == null) return;
        if (info.isKeepout) {
          keepout = info;
        } else if (info.type == 1 || info.type == 2) {
          speed = info;
        }
        changed?.call();
        send();
      }, onError: (_) {}));
    }
    book.addListener(send);
  }

  /// Takes the mask grid from [topic] (the robot's map), now and whenever the map changes.
  void followMap(String topic) {
    _subs.add(ros.subscribe(topic, throttleRate: 5000).listen((msg) {
      try {
        final info = msg['info'] as Map, o = info['origin'] as Map;
        final q = o['orientation'] as Map;
        setGrid((width: info['width'] as int, height: info['height'] as int,
            resolution: (info['resolution'] as num).toDouble(),
            origin: Pose2D(((o['position'] as Map)['x'] as num).toDouble(), ((o['position'] as Map)['y'] as num).toDouble(),
                yawOf(q)),
            frame: '${(msg['header'] as Map?)?['frame_id'] ?? 'map'}'.replaceFirst(RegExp('^/'), '')));
      } catch (_) {}
    }, onError: (_) {}));
  }

  /// The map the masks are drawn on (they must match it cell for cell).
  void setGrid(MaskGrid grid) {
    final old = _grid;
    _grid = grid;
    if (old == null || old.width != grid.width || old.height != grid.height || old.resolution != grid.resolution ||
        old.origin.x != grid.origin.x || old.origin.y != grid.origin.y) {
      send();
    }
  }

  void send() {
    final grid = _grid;
    if (grid == null) return;
    for (final (info, kind) in [(keepout, ZoneKind.keepout), (speed, ZoneKind.slow)]) {
      if (info == null || (kind == ZoneKind.slow && !info.isSpeedPercent)) continue;
      final pub = _publishers.putIfAbsent(info.maskTopic,
          () => ros.advertise(info.maskTopic, 'nav_msgs/msg/OccupancyGrid', latch: true));
      try {
        pub.publish(maskMessage(zoneMask(book.zones, kind, grid, info), grid));
      } catch (_) { /* connection closing */ }
    }
  }

  void dispose() {
    book.removeListener(send);
    for (final s in _subs) {
      s.cancel();
    }
    for (final p in _publishers.values) {
      p.close();
    }
  }
}
