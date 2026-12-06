import 'package:material_ui/material_ui.dart';

import 'app_language.dart';
import 'robot_buttons.dart';

/// Asks for a name (and whether the assistant may press it) and saves [draft] into [book]. Returns whether it
/// was saved.
Future<bool> saveAsButton(BuildContext context, ButtonBook book, RobotButton draft) async {
  final name = TextEditingController(text: draft.name);
  var forAssistant = false;
  final saved = await showDialog<bool>(context: context, builder: (context) {
    final s = context.strings;
    return StatefulBuilder(builder: (context, setState) => AlertDialog(
      title: Text(s.saveAsButton),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(key: const Key('button-name'), controller: name, autofocus: true,
            decoration: InputDecoration(labelText: s.buttonName)),
        if (!draft.moves) SwitchListTile(key: const Key('button-assistant'), contentPadding: EdgeInsets.zero,
            title: Text(s.buttonForAssistant), value: forAssistant, onChanged: (v) => setState(() => forAssistant = v)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(s.cancel)),
        FilledButton(key: const Key('button-save'), onPressed: () {
          if (name.text.trim().isNotEmpty) Navigator.pop(context, true);
        }, child: Text(s.save)),
      ],
    ));
  });
  if (saved != true) return false;
  await book.save(RobotButton(id: draft.id, name: name.text.trim(), kind: draft.kind, target: draft.target,
      type: draft.type, payload: draft.payload, forAssistant: forAssistant));
  return true;
}

/// The workspace's row of the developer's own buttons: a tap does it, a long press offers to let the assistant
/// use it or to delete it. Nothing shows until a button exists.
class RobotButtonsRow extends StatelessWidget {
  const RobotButtonsRow({super.key, required this.book, required this.press});
  final ButtonBook book;
  final Future<String> Function(RobotButton button) press;

  static IconData icon(ButtonKind k) => switch (k) {
        ButtonKind.publish => Icons.send_outlined,
        ButtonKind.service => Icons.settings_remote_outlined,
        ButtonKind.routine => Icons.playlist_play,
      };

  Future<void> _run(BuildContext context, RobotButton b) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final s = context.strings;
    try {
      await press(b);
      messenger?..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(s.buttonDone(b.name))));
    } catch (e) {
      messenger?..hideCurrentSnackBar()..showSnackBar(SnackBar(content: Text(s.buttonFailed(b.name, '$e'))));
    }
  }

  Future<void> _options(BuildContext context, RobotButton b) async {
    final s = context.strings;
    await showModalBottomSheet<void>(context: context, showDragHandle: true, builder: (context) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (!b.moves) StatefulBuilder(builder: (context, setState) => SwitchListTile(
          key: const Key('button-assistant-toggle'), title: Text(s.buttonForAssistant),
          value: book.find(b.name)?.forAssistant ?? b.forAssistant,
          onChanged: (v) async {
            await book.save(b.copyWith(forAssistant: v));
            setState(() {});
          })),
        ListTile(key: const Key('button-delete'), leading: const Icon(Icons.delete_outline), title: Text(s.delete),
          onTap: () async {
            Navigator.pop(context);
            await book.remove(b.id);
          }),
      ]),
    ));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: book, builder: (context, _) {
        if (book.buttons.isEmpty) return const SizedBox.shrink();
        return Padding(padding: const EdgeInsets.only(top: 12), child: Wrap(spacing: 8, runSpacing: 8, children: [
          for (final b in book.buttons)
            GestureDetector(
              onLongPress: () => _options(context, b),
              child: ActionChip(key: Key('robot-button-${b.id}'), avatar: Icon(icon(b.kind), size: 18),
                  label: Text(b.name), onPressed: () => _run(context, b)),
            ),
        ]));
      });
}
