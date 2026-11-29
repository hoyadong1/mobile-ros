import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../message_schema.dart';

/// What is typed into a message's fields: one text per field, nested messages flattened by path
/// (`linear/x`). Arrays are typed as JSON; uint8/byte arrays also as plain text.
class MessageForm {
  final Map<String, TextEditingController> controllers = {};

  /// The path of [key] under [prefix] (`linear` + `x` → `linear/x`).
  static String path(String prefix, String key) => prefix.isEmpty ? key : '$prefix/$key';

  /// [value] as it is shown in the field.
  static String fieldText(FieldDef field, Object? value) =>
      field.isArray && value is! String ? const JsonEncoder.withIndent('  ').convert(value) : formatPrimitive(value);

  static bool _isBytes(FieldDef field) => field.type == 'uint8' || field.type == 'byte' || field.type == 'octet';

  /// Fills the fields from [message] (missing fields take the schema's defaults). Replaces what was there.
  void seed(MessageSchema schema, Map<String, dynamic> message) {
    clear();
    void visit(String type, Map<String, dynamic> values, String prefix) {
      final definition = schema.def(type);
      if (definition == null) return;
      for (final field in definition.fields) {
        final at = path(prefix, field.name);
        final value = values[field.name] ?? schema.defaultField(field);
        if (!field.isArray && schema.isMessage(field.type) && value is Map) {
          visit(field.type, Map<String, dynamic>.from(value), at);
        } else {
          controllers[at] = TextEditingController(text: fieldText(field, value));
        }
      }
    }
    visit(schema.root, message, '');
  }

  /// The text of [field] as the schema reads it: arrays parsed from JSON (byte arrays may stay text).
  static dynamic _raw(FieldDef field, String text) {
    if (!field.isArray) return text;
    if (_isBytes(field) && text.isNotEmpty && !text.trimLeft().startsWith('[')) return text;
    if (text.trim().isEmpty) return <dynamic>[];
    return jsonDecode(text);
  }

  /// Every field as typed, nested like the message (not yet converted to numbers and booleans).
  Map<String, dynamic> raw(MessageSchema schema, [String type = '', String prefix = '']) {
    final definition = schema.def(type.isEmpty ? schema.root : type)!;
    return {
      for (final field in definition.fields)
        field.name: !field.isArray && schema.isMessage(field.type)
            ? raw(schema, field.type, path(prefix, field.name))
            : _raw(field, controllers[path(prefix, field.name)]?.text ?? ''),
    };
  }

  /// The message to publish; throws FormatException naming the first field that does not fit its type.
  Map<String, dynamic> message(MessageSchema schema) => schema.coerce(raw(schema));

  /// What is wrong with [value] for [field] at [path], or null when it fits. The field already shows its
  /// name, so the schema's "linear/x: " prefix is dropped; an error without a message gives [otherwise].
  static String? validate(MessageSchema schema, FieldDef field, String path, String? value, {required String otherwise}) {
    try {
      schema.coerceField(field, _raw(field, value ?? ''), path);
      return null;
    } catch (error) {
      return error is FormatException ? error.message.toString().replaceFirst('$path: ', '') : otherwise;
    }
  }

  void clear() {
    for (final controller in controllers.values) {
      controller.dispose();
    }
    controllers.clear();
  }
}

/// The fields of [type] in [schema] for [form]: nested messages as expandable cards, a short all-number
/// message (x, y, z, w) on one row, booleans as a choice, and the message's constants as chips.
class MessageFields extends StatelessWidget {
  const MessageFields({super.key, required this.schema, required this.form, required this.enabled,
      required this.selectedType, this.type, this.prefix = '', this.depth = 0, this.parents = const {}});

  final MessageSchema schema;
  final MessageForm form;
  /// False while repeating: the message being sent is not changed under it.
  final bool enabled;
  /// Part of each field's key, so changing the type gives fresh fields.
  final String selectedType;
  /// The message type shown (the schema's root by default) and where its fields live in [form].
  final String? type;
  final String prefix;
  final int depth;
  final Set<String> parents;

  @override
  Widget build(BuildContext context) {
    final type = this.type ?? schema.root;
    final definition = schema.def(type);
    if (definition == null || parents.contains(type)) return Text(context.strings.recursiveField);
    final nextParents = {...parents, type};
    final compact = definition.fields.isNotEmpty && definition.fields.length <= 4 &&
        definition.fields.every((f) => !f.isArray && (isIntType(f.type) || isFloatType(f.type)));
    if (compact) {
      // x / y / z (/ w) side by side instead of one tall field per line.
      return Padding(padding: const EdgeInsets.only(top: 4), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < definition.fields.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: _field(context, definition.fields[i], definition, compact: true)),
        ],
      ]));
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final field in definition.fields)
        if (!field.isArray && schema.isMessage(field.type))
          Padding(
            padding: EdgeInsets.only(left: depth == 0 ? 0 : 12, bottom: 10),
            child: Card(margin: EdgeInsets.zero, child: ExpansionTile(
              initiallyExpanded: depth == 0,
              title: Text(field.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(normalizeType(field.type), overflow: TextOverflow.ellipsis),
              childrenPadding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
              children: [
                MessageFields(schema: schema, form: form, enabled: enabled, selectedType: selectedType,
                  type: field.type, prefix: MessageForm.path(prefix, field.name), depth: depth + 1, parents: nextParents),
              ],
            )),
          )
        else
          _field(context, field, definition),
    ]);
  }

  Widget _field(BuildContext context, FieldDef field, TypeDef parent, {bool compact = false}) {
    final path = MessageForm.path(prefix, field.name);
    final controller = form.controllers[path]!;
    final hint = field.isArray
        ? (field.arrayLen > 0 ? context.strings.exactlyItems(field.arrayLen) : context.strings.jsonArray)
        : null; // scalar types are in the label
    final label = compact ? field.name : '${field.name}  ·  ${field.type}';
    final name = field.name.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
    final constants = parent.constants.entries.where((entry) =>
        name.isNotEmpty && entry.key.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '').contains(name)).toList();

    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 4 : 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (isBoolType(field.type))
          DropdownButtonFormField<String>(
            key: ValueKey('field:$path:$selectedType'),
            initialValue: controller.text == 'true' || controller.text == 'false' ? controller.text : null,
            decoration: InputDecoration(labelText: label, helperText: hint),
            items: [
              DropdownMenuItem(value: 'true', child: Text(context.strings.trueLabel)),
              DropdownMenuItem(value: 'false', child: Text(context.strings.falseLabel)),
            ],
            validator: (value) => value == null ? context.strings.chooseTrueFalse : null,
            onChanged: !enabled ? null : (value) {
              if (value != null) controller.text = value;
            },
          )
        else
          TextFormField(
            key: ValueKey('field:$path:$selectedType'),
            controller: controller,
            enabled: enabled,
            minLines: field.isArray ? 2 : 1,
            maxLines: field.isArray ? 5 : 1,
            keyboardType: field.isArray ? TextInputType.multiline
                : isStringType(field.type) ? TextInputType.text
                : TextInputType.numberWithOptions(decimal: isFloatType(field.type), signed: !field.type.startsWith('u')),
            decoration: InputDecoration(labelText: label, helperText: hint, isDense: compact, errorMaxLines: 2,
              alignLabelWithHint: field.isArray),
            // Re-check while typing, so a corrected value clears its error at once.
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (value) => MessageForm.validate(schema, field, path, value, otherwise: context.strings.enterValidValue),
          ),
        if (constants.isNotEmpty)
          Padding(padding: const EdgeInsets.only(top: 4), child: Wrap(spacing: 6, runSpacing: 4, children: [
            for (final constant in constants)
              ActionChip(label: Text(constant.key), onPressed: !enabled ? null : () => controller.text = constant.value),
          ])),
      ]),
    );
  }
}
