import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../app_theme.dart';
import '../mapping.dart' show defaultMapName, mapFileName;

/// Asks for a map name (it owns its text controller, so closing animations never touch a disposed one).
class SaveMapDialog extends StatefulWidget {
  const SaveMapDialog({super.key, required this.onRobot});
  final bool onRobot;

  @override
  State<SaveMapDialog> createState() => _SaveMapDialogState();
}

class _SaveMapDialogState extends State<SaveMapDialog> {
  late final controller = TextEditingController(text: defaultMapName(DateTime.now()));

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    key: const Key('save-map-dialog'),
    title: Text(context.strings.saveMap),
    content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      TextField(key: const Key('save-map-name'), controller: controller, autofocus: true,
        decoration: InputDecoration(labelText: context.strings.name)),
      const SizedBox(height: 12),
      Text(widget.onRobot
          ? context.strings.savedOnRobotAndPhone
          : context.strings.savedOnPhoneOnly,
        style: TextStyle(color: context.muted)),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(context.strings.cancel)),
      FilledButton(key: const Key('save-map-confirm'),
        onPressed: () => Navigator.pop(context, mapFileName(controller.text)), child: Text(context.strings.save)),
    ],
  );
}

class PlaceNameDialog extends StatefulWidget {
  const PlaceNameDialog({super.key});

  @override
  State<PlaceNameDialog> createState() => _PlaceNameDialogState();
}

class _PlaceNameDialogState extends State<PlaceNameDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.strings.saveAsPlace),
    content: TextField(key: const Key('place-name'), controller: _name, autofocus: true,
      decoration: InputDecoration(labelText: context.strings.name, hintText: context.strings.placeHint,
        border: const OutlineInputBorder()),
      onSubmitted: (v) => Navigator.pop(context, v)),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(context.strings.cancel)),
      FilledButton(key: const Key('place-save'), onPressed: () => Navigator.pop(context, _name.text),
        child: Text(context.strings.save)),
    ],
  );
}

/// Names the map shown as a floor and the map file on the robot that loads it; owns its text fields
/// (they live through the closing animation).
class FloorNameDialog extends StatefulWidget {
  const FloorNameDialog(this.name, this.mapFile, {super.key});
  final String name, mapFile;

  @override
  State<FloorNameDialog> createState() => _FloorNameDialogState();
}

class _FloorNameDialogState extends State<FloorNameDialog> {
  late final name = TextEditingController(text: widget.name);
  late final file = TextEditingController(text: widget.mapFile);

  @override
  void dispose() {
    name.dispose();
    file.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.strings.floor),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      TextField(key: const Key('floor-name-field'), controller: name, autofocus: true,
        decoration: InputDecoration(labelText: context.strings.name, hintText: context.strings.floorHint)),
      const SizedBox(height: 8),
      TextField(key: const Key('floor-map-field'), controller: file,
        decoration: InputDecoration(labelText: context.strings.floorMapFile,
          hintText: '/home/ubuntu/maps/1f.yaml', helperText: context.strings.floorMapFileHelp)),
    ]),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(context.strings.cancel)),
      FilledButton(onPressed: () => Navigator.pop(context, (name.text, file.text)), child: Text(context.strings.save)),
    ]);
}

/// Asks for the dock's name in the robot's dock database. Owns its text controller: the field is still
/// built while the dialog closes, so the controller cannot be disposed by whoever opened it.
class DockNameDialog extends StatefulWidget {
  const DockNameDialog({super.key, required this.initial});

  final String initial;

  @override
  State<DockNameDialog> createState() => _DockNameDialogState();
}

class _DockNameDialogState extends State<DockNameDialog> {
  late final controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.strings.dockAtCharger),
    // The hint is plain text below the field, in a scrollable body: a helper line would be cut at large text.
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(key: const Key('dock-name'), controller: controller, autofocus: true,
          decoration: InputDecoration(labelText: context.strings.dockName)),
        const SizedBox(height: 8),
        Text(context.strings.dockNameHint, style: TextStyle(fontSize: 12, color: context.muted)),
      ])),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(context.strings.cancel)),
      FilledButton(key: const Key('dock-go'), onPressed: () => Navigator.pop(context, controller.text.trim()),
        child: Text(context.strings.go)),
    ]);
}
