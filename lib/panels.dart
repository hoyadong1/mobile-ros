import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What one tile of a developer's own screen shows or does.
enum TileKind { value, plot, camera, button, stick }

/// One tile: a value or a graph of a field of a topic, a camera, one of the robot's buttons, or a joystick.
@immutable
class PanelTile {
  const PanelTile({required this.id, required this.kind, this.topic = '', this.field = '', this.buttonId = '',
    this.wide = false});
  final String id;
  final TileKind kind;
  final String topic;
  /// A path in the message (`twist.twist.linear.x`, `ranges[0]`) for a value or a graph.
  final String field;
  final String buttonId;
  /// Two columns wide instead of one.
  final bool wide;

  PanelTile copyWith({bool? wide}) =>
      PanelTile(id: id, kind: kind, topic: topic, field: field, buttonId: buttonId, wide: wide ?? this.wide);

  Map<String, Object?> toJson() => {'id': id, 'kind': kind.name,
    if (topic.isNotEmpty) 'topic': topic, if (field.isNotEmpty) 'field': field,
    if (buttonId.isNotEmpty) 'button': buttonId, if (wide) 'wide': true};

  static PanelTile? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = TileKind.values.where((k) => k.name == j['kind']).firstOrNull;
    if (kind == null || j['id'] is! String) return null;
    return PanelTile(id: j['id'] as String, kind: kind, topic: '${j['topic'] ?? ''}', field: '${j['field'] ?? ''}',
        buttonId: '${j['button'] ?? ''}', wide: j['wide'] == true);
  }
}

/// A screen the developer laid out for this robot.
@immutable
class RobotPanel {
  const RobotPanel({required this.id, required this.name, this.tiles = const []});
  final String id, name;
  final List<PanelTile> tiles;

  RobotPanel copyWith({String? name, List<PanelTile>? tiles}) =>
      RobotPanel(id: id, name: name ?? this.name, tiles: tiles ?? this.tiles);

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'tiles': [for (final t in tiles) t.toJson()]};

  static RobotPanel? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['name'] is! String || (j['name'] as String).trim().isEmpty) return null;
    final tiles = j['tiles'];
    return RobotPanel(id: j['id'] as String, name: (j['name'] as String).trim(),
        tiles: [if (tiles is List) for (final t in tiles) ?PanelTile.fromJson(t)]);
  }
}

/// The screens of one robot.
class PanelBook extends ChangeNotifier {
  PanelBook(this.robot);
  final String robot;
  List<RobotPanel> _panels = const [];
  bool _loaded = false;
  List<RobotPanel> get panels => _panels;
  bool get loaded => _loaded;
  String get _key => 'panels:$robot';

  static int _made = 0;
  static String newId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_made++).toRadixString(36)}';

  RobotPanel? byId(String id) => _panels.where((p) => p.id == id).firstOrNull;

  Future<void> load() async {
    if (_loaded) return;
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      _panels = fromJsonList(raw == null ? const [] : jsonDecode(raw));
    } catch (_) {
      _panels = const [];
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> save(RobotPanel panel) async {
    final i = _panels.indexWhere((p) => p.id == panel.id);
    _panels = i < 0 ? [..._panels, panel] : [..._panels.sublist(0, i), panel, ..._panels.sublist(i + 1)];
    notifyListeners();
    await _persist();
  }

  Future<void> remove(String id) async {
    _panels = [for (final p in _panels) if (p.id != id) p];
    notifyListeners();
    await _persist();
  }

  /// One screen as JSON, to share; [importJson] adds it (with fresh ids) to this robot.
  String exportJson(RobotPanel panel) => const JsonEncoder.withIndent('  ').convert(panel.toJson());

  Future<RobotPanel?> importJson(String text) async {
    final p = RobotPanel.fromJson(jsonDecode(text));
    if (p == null) return null;
    final copy = RobotPanel(id: newId(), name: p.name,
        tiles: [for (final t in p.tiles) PanelTile(id: newId(), kind: t.kind, topic: t.topic, field: t.field,
            buttonId: t.buttonId, wide: t.wide)]);
    await save(copy);
    return copy;
  }

  static List<RobotPanel> fromJsonList(Object? list) => [if (list is List) for (final j in list) ?RobotPanel.fromJson(j)];

  Future<void> _persist() async {
    try {
      await (await SharedPreferences.getInstance()).setString(_key, jsonEncode([for (final p in _panels) p.toJson()]));
    } catch (_) {}
  }
}
