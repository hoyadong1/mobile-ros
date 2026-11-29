import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import '../app_language.dart';
import '../message_codec.dart' show validateMessageFields;

/// Message types the person defined for robots whose rosapi cannot describe a type (or when offline),
/// kept in the app's documents folder as `{type: {fields: {...}}}`. A browser has no such folder: there
/// they last for the session.
class CustomTypeStore {
  static Future<File> _file() async => File('${(await getApplicationDocumentsDirectory()).path}/message_types.json');

  /// The saved types (empty when none). Throws FormatException when the file is not valid definitions.
  static Future<Map<String, dynamic>> load() async {
    if (kIsWeb) return {};
    final file = await _file();
    if (!await file.exists()) return {};
    final saved = Map<String, dynamic>.from(jsonDecode(await file.readAsString()) as Map);
    for (final value in saved.values) {
      if (value is! Map || value['fields'] is! Map) throw const FormatException('Invalid saved message definitions');
      validateMessageFields(Map<String, dynamic>.from(value['fields'] as Map));
    }
    return saved;
  }

  static Future<void> save(Map<String, dynamic> custom) async {
    if (kIsWeb) return;
    await (await _file()).writeAsString(jsonEncode(custom));
  }
}

/// Asks for a new type: its name and fields as JSON (`{"data": "string"}`). [taken] are the names in use.
/// Returns the name and the fields, checked.
Future<(String, Map<String, dynamic>)?> askCustomType(BuildContext context, {required Set<String> taken}) async {
  final typeController = TextEditingController();
  final fieldsController = TextEditingController(text: '{\n  "data": "string"\n}');
  final result = await showDialog<(String, Map<String, dynamic>)>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.strings.addCustomType),
      content: SizedBox(width: 520, child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: typeController,
          decoration: InputDecoration(labelText: context.strings.typeName, hintText: 'my_msgs/Status')),
        const SizedBox(height: 12),
        TextField(controller: fieldsController, minLines: 5, maxLines: 12, keyboardType: TextInputType.multiline,
          decoration: InputDecoration(labelText: context.strings.fieldsAsJson, alignLabelWithHint: true)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.strings.cancel)),
        FilledButton(
          onPressed: () {
            try {
              final name = typeController.text.trim();
              final fields = jsonDecode(fieldsController.text);
              if (name.isEmpty || fields is! Map<String, dynamic>) throw FormatException(context.strings.enterTypeAndJson);
              if (taken.contains(name)) throw FormatException(context.strings.customTypeExists(name));
              validateMessageFields(fields);
              Navigator.pop(context, (name, fields));
            } catch (error) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(context.strings.invalidCustomType(error is FormatException ? error.message : '$error'))));
            }
          },
          child: Text(context.strings.addType),
        ),
      ],
    ),
  );
  typeController.dispose();
  fieldsController.dispose();
  return result;
}

/// The person's own types, each with Delete. [onRemove] removes one and says whether that worked; the
/// list closes after a removal.
Future<void> showCustomTypes(BuildContext context, List<String> custom,
    {required Future<bool> Function(String type) onRemove}) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(context.strings.customTypes),
    content: SizedBox(width: 480, child: custom.isEmpty
        ? Text(context.strings.noCustomTypes)
        : ListView.builder(shrinkWrap: true, itemCount: custom.length, itemBuilder: (context, index) {
            final type = custom[index];
            return ListTile(title: Text(type), trailing: IconButton(
              tooltip: context.strings.deleteNamed(type),
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await onRemove(type) && context.mounted) Navigator.pop(context);
              },
            ));
          })),
    actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(context.strings.close))],
  ),
);
