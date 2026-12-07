import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'app_theme.dart';
import 'control/camera_feed.dart';
import 'drive_command.dart';
import 'map_glance.dart' show cameraTopics;
import 'panels.dart';
import 'plotting.dart';
import 'robot_profile.dart';
import 'robot_session.dart';
import 'ros_connection.dart';
import 'widgets/control_stick.dart';

/// The value at [path] in a decoded message, of any type (`a.b[2].c`), or null.
Object? readValue(Object? msg, String path) {
  Object? v = msg;
  for (final part in RegExp(r'([^.\[\]]+)|\[(\d+)\]').allMatches(path)) {
    if (part.group(2) != null) {
      final i = int.parse(part.group(2)!);
      if (v is! List || i >= v.length) return null;
      v = v[i];
    } else {
      if (v is! Map) return null;
      v = v[part.group(1)];
    }
  }
  return v;
}

/// Every field a value tile can show (numbers, text, true/false), by path; long arrays are skipped.
Map<String, Object> valueFields(Object? msg, {String prefix = '', int maxArray = 12}) {
  final out = <String, Object>{};
  void walk(Object? v, String path) {
    if (v is Map) {
      for (final e in v.entries) {
        walk(e.value, path.isEmpty ? '${e.key}' : '$path.${e.key}');
      }
    } else if (v is List) {
      if (v.length <= maxArray) {
        for (var i = 0; i < v.length; i++) {
          walk(v[i], '$path[$i]');
        }
      }
    } else if (v is num || v is String || v is bool) {
      if (path.isNotEmpty) out[path] = v!;
    }
  }
  walk(msg, prefix);
  return out;
}

/// `twist.twist.linear.x` -> `linear.x`: enough to tell fields apart on a small tile.
String _short(String field) {
  final parts = field.split('.');
  return parts.length <= 2 ? field : parts.sublist(parts.length - 2).join('.');
}

String _show(Object? v) => switch (v) {
      null => '—',
      double d => d.abs() >= 1000 || d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toStringAsFixed(2),
      _ => '$v',
    };

/// The developer's own screens for this robot.
class PanelsPage extends StatefulWidget {
  const PanelsPage({super.key, required this.session, required this.connectionFactory});
  final RobotSession session;
  final RosConnection Function(String, String) connectionFactory;

  @override
  State<PanelsPage> createState() => _PanelsPageState();
}

class _PanelsPageState extends State<PanelsPage> {
  PanelBook get book => widget.session.panels;

  @override
  void initState() {
    super.initState();
    book.load();
  }

  Future<String?> _askName(String initial) async {
    final c = TextEditingController(text: initial);
    final s = context.strings;
    return showDialog<String>(context: context, builder: (context) => AlertDialog(
      title: Text(s.screenName),
      content: TextField(key: const Key('panel-name'), controller: c, autofocus: true),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(s.cancel)),
        FilledButton(key: const Key('panel-name-ok'), onPressed: () => Navigator.pop(context, c.text.trim()),
            child: Text(s.save)),
      ],
    ));
  }

  Future<void> _new() async {
    final name = await _askName('');
    if (name == null || name.isEmpty || !mounted) return;
    final p = RobotPanel(id: PanelBook.newId(), name: name);
    await book.save(p);
    if (mounted) _open(p, editing: true);
  }

  Future<void> _import() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    RobotPanel? p;
    try { p = await book.importJson(text); } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(p == null ? context.strings.screenImportFailed : context.strings.screenImported(p.name))));
  }

  void _open(RobotPanel p, {bool editing = false}) => Navigator.push(context, MaterialPageRoute<void>(
      builder: (_) => PanelView(session: widget.session, panelId: p.id, connectionFactory: widget.connectionFactory,
          startEditing: editing)));

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    return Scaffold(
      appBar: AppBar(title: Text(s.myScreens), actions: [
        IconButton(key: const Key('panel-import'), tooltip: s.importScreen, icon: const Icon(Icons.content_paste_go),
            onPressed: _import),
      ]),
      floatingActionButton: FloatingActionButton.extended(key: const Key('panel-new'), onPressed: _new,
          icon: const Icon(Icons.add), label: Text(s.newScreen)),
      body: ListenableBuilder(listenable: book, builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          for (final p in book.panels) Card(child: ListTile(key: Key('panel-${p.id}'),
              leading: const Icon(Icons.dashboard_customize_outlined), title: Text(p.name),
              subtitle: Text(s.tileCount(p.tiles.length)), trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(p))),
        ],
      )),
    );
  }
}

/// One of the developer's screens: tiles in a grid, or, while editing, a list to add, order, widen and remove.
class PanelView extends StatefulWidget {
  const PanelView({super.key, required this.session, required this.panelId, required this.connectionFactory,
    this.startEditing = false});
  final RobotSession session;
  final String panelId;
  final RosConnection Function(String, String) connectionFactory;
  final bool startEditing;

  @override
  State<PanelView> createState() => PanelViewState();
}

class PanelViewState extends State<PanelView> {
  late bool editing = widget.startEditing;
  PanelBook get book => widget.session.panels;
  RobotPanel? get panel => book.byId(widget.panelId);

  Future<void> _update(List<PanelTile> tiles) async {
    final p = panel;
    if (p != null) await book.save(p.copyWith(tiles: tiles));
  }

  static IconData icon(TileKind k) => switch (k) {
        TileKind.value => Icons.pin_outlined,
        TileKind.plot => Icons.show_chart,
        TileKind.camera => Icons.videocam_outlined,
        TileKind.button => Icons.smart_button_outlined,
        TileKind.stick => Icons.gamepad_outlined,
      };

  String _kindName(TileKind k) => switch (k) {
        TileKind.value => context.strings.tileValue,
        TileKind.plot => context.strings.tilePlot,
        TileKind.camera => context.strings.tileCamera,
        TileKind.button => context.strings.tileButton,
        TileKind.stick => context.strings.tileStick,
      };

  String _describe(PanelTile t) => switch (t.kind) {
        TileKind.button => widget.session.buttons.buttons.where((b) => b.id == t.buttonId).firstOrNull?.name ?? '—',
        TileKind.stick => widget.session.drive.profile?.commandTopic ?? 'cmd_vel',
        _ => [t.topic, if (t.field.isNotEmpty) t.field].join(' · '),
      };

  Future<void> _add() async {
    final tile = await showModalBottomSheet<PanelTile>(context: context, isScrollControlled: true, showDragHandle: true,
        builder: (_) => _AddTileSheet(session: widget.session));
    final p = panel;
    if (tile != null && p != null) await _update([...p.tiles, tile]);
  }

  Future<void> _menu(String value) async {
    final p = panel;
    if (p == null) return;
    final s = context.strings;
    if (value == 'share') {
      await Clipboard.setData(ClipboardData(text: book.exportJson(p)));
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(s.screenCopied)));
    } else if (value == 'delete') {
      await book.remove(p.id);
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    return ListenableBuilder(listenable: book, builder: (context, _) {
      final p = panel;
      if (p == null) return const Scaffold();
      return Scaffold(
        appBar: AppBar(title: Text(p.name), actions: [
          IconButton(key: const Key('panel-edit'), tooltip: editing ? s.doneEditing : s.editScreen,
              icon: Icon(editing ? Icons.check : Icons.edit_outlined), onPressed: () => setState(() => editing = !editing)),
          PopupMenuButton<String>(key: const Key('panel-menu'), onSelected: _menu, itemBuilder: (_) => [
            PopupMenuItem(value: 'share', child: Text(s.shareScreen)),
            PopupMenuItem(value: 'delete', child: Text(s.delete)),
          ]),
        ]),
        floatingActionButton: editing ? FloatingActionButton.extended(key: const Key('panel-add-tile'), onPressed: _add,
            icon: const Icon(Icons.add), label: Text(s.addTile)) : null,
        body: editing ? _editor(p) : _grid(p),
      );
    });
  }

  Widget _editor(RobotPanel p) => ReorderableListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        onReorderItem: (from, to) {
          final tiles = [...p.tiles];
          tiles.insert(to, tiles.removeAt(from));
          _update(tiles);
        },
        children: [
          for (final t in p.tiles) Card(key: ValueKey(t.id), child: ListTile(
            leading: Icon(icon(t.kind)), title: Text(_kindName(t.kind)),
            subtitle: Text(_describe(t), maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: context.strings.wideTile, icon: Icon(t.wide ? Icons.view_agenda_outlined : Icons.crop_square),
                  onPressed: () => _update([for (final o in p.tiles) o.id == t.id ? o.copyWith(wide: !o.wide) : o])),
              IconButton(tooltip: context.strings.delete, icon: const Icon(Icons.delete_outline),
                  onPressed: () => _update([for (final o in p.tiles) if (o.id != t.id) o])),
              const SizedBox(width: 24),
            ]),
          )),
        ],
      );

  Widget _grid(RobotPanel p) => LayoutBuilder(builder: (context, box) {
        if (p.tiles.isEmpty) {
          return Center(child: TextButton.icon(onPressed: () => setState(() => editing = true),
              icon: const Icon(Icons.add), label: Text(context.strings.addTile)));
        }
        const gap = 12.0, pad = 16.0;
        final columns = box.maxWidth >= 900 ? 4 : box.maxWidth >= 560 ? 3 : 2;
        final cell = (box.maxWidth - pad * 2 - gap * (columns - 1)) / columns;
        return SingleChildScrollView(padding: const EdgeInsets.all(pad), child: Wrap(spacing: gap, runSpacing: gap, children: [
          for (final t in p.tiles) SizedBox(
            key: Key('tile-${t.id}'),
            width: t.wide && columns > 1 ? cell * 2 + gap : cell,
            height: cell * (t.kind == TileKind.value || t.kind == TileKind.button ? 0.6 : 1),
            child: Card(margin: EdgeInsets.zero, clipBehavior: Clip.antiAlias, child: _tile(t)),
          ),
        ]));
      });

  Widget _tile(PanelTile t) => switch (t.kind) {
        TileKind.value => _ValueTile(session: widget.session, tile: t),
        TileKind.plot => _PlotTile(session: widget.session, tile: t),
        TileKind.camera => _CameraTile(session: widget.session, tile: t, connectionFactory: widget.connectionFactory),
        TileKind.button => _ButtonTile(session: widget.session, tile: t),
        TileKind.stick => _StickTile(session: widget.session),
      };
}

class _ValueTile extends StatefulWidget {
  const _ValueTile({required this.session, required this.tile});
  final RobotSession session;
  final PanelTile tile;
  @override
  State<_ValueTile> createState() => _ValueTileState();
}

class _ValueTileState extends State<_ValueTile> {
  StreamSubscription<Map<String, dynamic>>? _sub;
  Object? value;

  @override
  void initState() {
    super.initState();
    _sub = widget.session.ros.subscribe(widget.tile.topic, throttleRate: 200).listen((m) {
      final v = readValue(m, widget.tile.field);
      if (mounted && v != value) setState(() => value = v);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  // Large text on a small phone: the whole tile shrinks to fit rather than spill out of its box.
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(12), child: FittedBox(
      fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(widget.tile.field.isEmpty ? widget.tile.topic : _short(widget.tile.field),
              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: context.muted)),
          const SizedBox(height: 4),
          FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft,
              child: Text(_show(value is num ? (value as num).toDouble() : value),
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800))),
        ])));
}

class _PlotTile extends StatefulWidget {
  const _PlotTile({required this.session, required this.tile});
  final RobotSession session;
  final PanelTile tile;
  @override
  State<_PlotTile> createState() => _PlotTileState();
}

class _PlotTileState extends State<_PlotTile> {
  StreamSubscription<Map<String, dynamic>>? _sub;
  final values = <double>[];

  @override
  void initState() {
    super.initState();
    _sub = widget.session.ros.subscribe(widget.tile.topic, throttleRate: 100).listen((m) {
      final v = readPath(m, widget.tile.field);
      if (v == null || !mounted) return;
      setState(() {
        values.add(v);
        if (values.length > 150) values.removeAt(0);
      });
    }, onError: (_) {});
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(_short(widget.tile.field), maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: context.muted))),
            Text(values.isEmpty ? '—' : _show(values.last), style: const TextStyle(fontWeight: FontWeight.w800)),
          ]),
          const SizedBox(height: 8),
          Expanded(child: CustomPaint(size: Size.infinite,
              painter: _Spark(values, Theme.of(context).colorScheme.primary))),
        ]));
}

class _Spark extends CustomPainter {
  _Spark(this.values, this.color);
  final List<double> values;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    var lo = values.reduce((a, b) => a < b ? a : b), hi = values.reduce((a, b) => a > b ? a : b);
    if (hi - lo < 1e-9) { lo -= 1; hi += 1; }
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = size.width * i / (values.length - 1), y = size.height * (1 - (values[i] - lo) / (hi - lo));
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(path, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_Spark old) => true;
}

class _CameraTile extends StatefulWidget {
  const _CameraTile({required this.session, required this.tile, required this.connectionFactory});
  final RobotSession session;
  final PanelTile tile;
  final RosConnection Function(String, String) connectionFactory;
  @override
  State<_CameraTile> createState() => _CameraTileState();
}

class _CameraTileState extends State<_CameraTile> {
  late final CameraFeed _feed = CameraFeed(connectionFactory: widget.connectionFactory, ip: widget.session.ip,
      port: widget.session.port)..addListener(_changed);
  void _changed() { if (mounted) setState(() {}); }

  @override
  void initState() {
    super.initState();
    final base = widget.session.drive.profile ?? RobotProfile.defaults(DriveType.differential);
    _feed.connect(base.copyWith(cameraSource: CameraSource.rosImage, cameraTopic: widget.tile.topic));
  }

  @override
  void dispose() {
    _feed.removeListener(_changed);
    _feed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(color: Colors.black, child: _feed.image == null
      ? const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
      : RawImage(image: _feed.image, fit: BoxFit.contain));
}

class _ButtonTile extends StatelessWidget {
  const _ButtonTile({required this.session, required this.tile});
  final RobotSession session;
  final PanelTile tile;

  @override
  Widget build(BuildContext context) {
    final b = session.buttons.buttons.where((b) => b.id == tile.buttonId).firstOrNull;
    if (b == null) return const Center(child: Text('—'));
    return Padding(padding: const EdgeInsets.all(8), child: FilledButton(
      key: Key('panel-button-${b.id}'),
      onPressed: () async {
        final messenger = ScaffoldMessenger.maybeOf(context);
        final s = context.strings;
        try {
          await b.press(session.ros, runRoutine: (id) async {});
          messenger?..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(s.buttonDone(b.name))));
        } catch (e) {
          messenger?..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(s.buttonFailed(b.name, '$e'))));
        }
      },
      child: Text(b.name, maxLines: 2, textAlign: TextAlign.center),
    ));
  }
}

/// Drives through the session's drive controller (the same as the drive screen: STOP and the person win, a
/// released stick stops), at the slow preset.
class _StickTile extends StatefulWidget {
  const _StickTile({required this.session});
  final RobotSession session;
  @override
  State<_StickTile> createState() => _StickTileState();
}

class _StickTileState extends State<_StickTile> {
  Offset stick = Offset.zero;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    widget.session.prepare().then((_) {
      if (!mounted) return;
      widget.session.drive.manualInput = () {
        final p = widget.session.drive.profile;
        if (p == null || stick == Offset.zero) return DriveCommand.stop;
        return commandFor(p, SpeedPreset.slow, StickInput(leftY: stick.dy, rightX: stick.dx, leftX: stick.dx));
      };
      _ticker = Timer.periodic(const Duration(milliseconds: 100), (_) => widget.session.drive.tick());
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    _ticker?.cancel();
    widget.session.drive.manualInput = () => DriveCommand.stop;
    widget.session.drive.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(child: LayoutBuilder(builder: (context, box) => ControlStick(
        size: (box.biggest.shortestSide * 0.85).clamp(96.0, 220.0),
        onChanged: (o) {
          stick = o;
          widget.session.drive.tick();
        })));
}

/// Picks what a new tile shows: its kind, then the topic and field (from the robot's own messages), the
/// camera, or the button.
class _AddTileSheet extends StatefulWidget {
  const _AddTileSheet({required this.session});
  final RobotSession session;
  @override
  State<_AddTileSheet> createState() => _AddTileSheetState();
}

class _AddTileSheetState extends State<_AddTileSheet> {
  TileKind kind = TileKind.value;
  List<String> topics = const [], cameras = const [];
  String? topic, field;
  Map<String, Object> fields = const {};
  bool waiting = false;
  StreamSubscription<Map<String, dynamic>>? _sample;
  String? buttonId;

  @override
  void initState() {
    super.initState();
    widget.session.capabilities().then((caps) {
      if (!mounted) return;
      setState(() {
        topics = [for (final t in caps.topicNames) if (!t.startsWith('/rosout') && !t.contains('parameter_events')) t]..sort();
        cameras = cameraTopics(caps);
      });
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    _sample?.cancel();
    super.dispose();
  }

  void _pickTopic(String? t) {
    _sample?.cancel();
    setState(() { topic = t; field = null; fields = const {}; waiting = t != null; });
    if (t == null) return;
    _sample = widget.session.ros.subscribe(t, throttleRate: 500).listen((m) {
      if (!mounted) return;
      final all = kind == TileKind.plot ? numericFields(m) : valueFields(m);
      setState(() { fields = all; waiting = false; });
      _sample?.cancel();
    }, onError: (_) {});
  }

  bool get ready => switch (kind) {
        TileKind.value || TileKind.plot => topic != null && field != null,
        TileKind.camera => topic != null,
        TileKind.button => buttonId != null,
        TileKind.stick => true,
      };

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final buttons = widget.session.buttons.buttons;
    String name(TileKind k) => switch (k) {
          TileKind.value => s.tileValue, TileKind.plot => s.tilePlot, TileKind.camera => s.tileCamera,
          TileKind.button => s.tileButton, TileKind.stick => s.tileStick,
        };
    return SafeArea(child: Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final k in TileKind.values) ChoiceChip(key: Key('tile-kind-${k.name}'), avatar: Icon(PanelViewState.icon(k), size: 18),
              label: Text(name(k)), selected: kind == k, onSelected: (_) {
                _sample?.cancel();
                setState(() { kind = k; topic = null; field = null; fields = const {}; waiting = false; });
              }),
        ]),
        const SizedBox(height: 16),
        if (kind == TileKind.value || kind == TileKind.plot || kind == TileKind.camera)
          DropdownButtonFormField<String>(key: const Key('tile-topic'), isExpanded: true, initialValue: topic,
              decoration: InputDecoration(labelText: s.topicLabel),
              items: [for (final t in kind == TileKind.camera ? cameras : topics) DropdownMenuItem(value: t,
                  child: Text(t, overflow: TextOverflow.ellipsis))],
              onChanged: kind == TileKind.camera ? (t) => setState(() => topic = t) : _pickTopic),
        if ((kind == TileKind.value || kind == TileKind.plot) && topic != null) ...[
          const SizedBox(height: 12),
          if (waiting) Row(children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 8), Text(s.waitingForMessage)])
          else DropdownButtonFormField<String>(key: const Key('tile-field'), isExpanded: true, initialValue: field,
              decoration: InputDecoration(labelText: s.fieldLabel),
              items: [for (final e in fields.entries) DropdownMenuItem(value: e.key,
                  child: Text('${e.key}   ${_show(e.value is num ? (e.value as num).toDouble() : e.value)}',
                      overflow: TextOverflow.ellipsis))],
              onChanged: (f) => setState(() => field = f)),
        ],
        if (kind == TileKind.button) DropdownButtonFormField<String>(key: const Key('tile-button'), isExpanded: true,
            initialValue: buttonId, decoration: InputDecoration(labelText: s.tileButton,
                helperText: buttons.isEmpty ? s.noButtonsYet : null),
            items: [for (final b in buttons) DropdownMenuItem(value: b.id, child: Text(b.name))],
            onChanged: (b) => setState(() => buttonId = b)),
        const SizedBox(height: 16),
        FilledButton(key: const Key('tile-add'), onPressed: !ready ? null : () => Navigator.pop(context,
            PanelTile(id: PanelBook.newId(), kind: kind, topic: topic ?? '', field: field ?? '', buttonId: buttonId ?? '',
                wide: kind == TileKind.plot || kind == TileKind.camera)),
            child: Text(s.addTile)),
      ]),
    ));
  }
}
