import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ros_client.dart';

/// What a person's own button does.
enum ButtonKind { publish, service, routine }

/// A button a developer made for this robot: send one message, call a service, or run a saved routine.
/// Kept per robot; it can be handed to the assistant as a tool when the person allows it.
@immutable
class RobotButton {
  const RobotButton({required this.id, required this.name, required this.kind, required this.target,
    this.type = '', this.payload = const {}, this.forAssistant = false});

  final String id, name;
  final ButtonKind kind;
  /// The topic, service, or routine id.
  final String target;
  /// The message or service type (publish, service).
  final String type;
  /// The message, or the service request.
  final Map<String, dynamic> payload;
  /// The assistant may press it (never for a button that drives the robot; see [moves]).
  final bool forAssistant;

  /// Sends a velocity or a navigation goal: such a button moves the robot outside the assistant's checked
  /// skills, so it is only ever pressed by a person.
  bool get moves {
    if (kind != ButtonKind.publish) return false;
    final t = type.replaceFirst('/msg/', '/');
    return t.startsWith('geometry_msgs/Twist') || t == 'geometry_msgs/PoseStamped' ||
        target.contains('cmd_vel') || target.endsWith('goal_pose') || t.startsWith('trajectory_msgs/');
  }

  bool get usableByAssistant => forAssistant && !moves;

  RobotButton copyWith({String? name, bool? forAssistant}) => RobotButton(id: id, name: name ?? this.name, kind: kind,
      target: target, type: type, payload: payload, forAssistant: forAssistant ?? this.forAssistant);

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'kind': kind.name, 'target': target, 'type': type,
    'payload': payload, if (forAssistant) 'assistant': true};

  static RobotButton? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = ButtonKind.values.where((k) => k.name == j['kind']).firstOrNull;
    final id = j['id'], name = j['name'], target = j['target'];
    if (kind == null || id is! String || name is! String || name.trim().isEmpty || target is! String || target.isEmpty) {
      return null;
    }
    final payload = j['payload'];
    return RobotButton(id: id, name: name.trim(), kind: kind, target: target, type: '${j['type'] ?? ''}',
        payload: payload is Map ? Map<String, dynamic>.from(payload) : const {}, forAssistant: j['assistant'] == true);
  }

  /// Does what the button says over [ros]; a routine button is run by [runRoutine]. Returns a short result.
  Future<String> press(RosClient ros, {Future<void> Function(String routineId)? runRoutine}) async {
    switch (kind) {
      case ButtonKind.publish:
        final publisher = ros.advertise(target, type);
        // Give the bridge a moment to set the publisher up before the one message goes out.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        publisher.publish(payload);
        await Future<void>.delayed(const Duration(milliseconds: 300));
        publisher.close();
        return 'Sent to $target.';
      case ButtonKind.service:
        final answer = await ros.callService(target, payload);
        return answer.isEmpty ? 'Called $target.' : 'Called $target: ${jsonEncode(answer)}';
      case ButtonKind.routine:
        if (runRoutine == null) throw StateError('Routines run from the workspace.');
        await runRoutine(target);
        return 'Ran the routine.';
    }
  }
}

/// The buttons of one robot, in the order they were made.
class ButtonBook extends ChangeNotifier {
  ButtonBook(this.robot);
  final String robot;

  List<RobotButton> _buttons = const [];
  bool _loaded = false;
  List<RobotButton> get buttons => _buttons;
  bool get loaded => _loaded;
  String get _key => 'buttons:$robot';

  static int _made = 0;
  /// Unique even for several made in the same microsecond (an import makes them back to back).
  static String newId() => '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_made++).toRadixString(36)}';

  RobotButton? find(String name) =>
      _buttons.where((b) => b.name.trim().toLowerCase() == name.trim().toLowerCase()).firstOrNull;

  Future<void> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      _buttons = fromJsonList(raw == null ? const [] : jsonDecode(raw));
    } catch (_) {
      _buttons = const [];
    }
    _loaded = true;
    notifyListeners();
  }

  /// Adds [button], or replaces the one with its id or its name.
  Future<void> save(RobotButton button) async {
    final key = button.name.trim().toLowerCase();
    _buttons = [for (final b in _buttons) if (b.id != button.id && b.name.trim().toLowerCase() != key) b, button];
    notifyListeners();
    await _persist();
  }

  Future<void> remove(String id) async {
    _buttons = [for (final b in _buttons) if (b.id != id) b];
    notifyListeners();
    await _persist();
  }

  /// The buttons as JSON, to keep or share; [importJson] reads it back (adding to, or replacing by name).
  String exportJson() => const JsonEncoder.withIndent('  ').convert([for (final b in _buttons) b.toJson()]);

  Future<int> importJson(String text) async {
    final list = fromJsonList(jsonDecode(text));
    for (final b in list) {
      await save(RobotButton(id: newId(), name: b.name, kind: b.kind, target: b.target, type: b.type,
          payload: b.payload, forAssistant: b.forAssistant));
    }
    return list.length;
  }

  static List<RobotButton> fromJsonList(Object? list) => [if (list is List) for (final j in list) ?RobotButton.fromJson(j)];

  Future<void> _persist() async {
    try {
      await (await SharedPreferences.getInstance()).setString(_key, jsonEncode([for (final b in _buttons) b.toJson()]));
    } catch (_) {}
  }
}
