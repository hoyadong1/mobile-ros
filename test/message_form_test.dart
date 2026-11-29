import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/message_schema.dart';
import 'package:ros_tester/publish/message_form.dart';

MessageSchema bundled(String type) =>
    MessageSchema.fromLegacy(type, jsonDecode(File('assets/message_types.json').readAsStringSync()) as Map);

void main() {
  test('a Twist is one field per number, nested by path, and back to a message', () {
    final schema = bundled('geometry_msgs/Twist');
    final form = MessageForm()..seed(schema, schema.defaults());
    addTearDown(form.clear);
    expect(form.controllers.keys, containsAll(['linear/x', 'linear/y', 'angular/z']));
    form.controllers['linear/x']!.text = '0.2';
    form.controllers['angular/z']!.text = '-0.5';
    final message = form.message(schema);
    expect(message['linear']['x'], 0.2);
    expect(message['angular']['z'], -0.5);
    expect(message['linear']['y'], 0.0);
  });

  test('seeding again replaces the fields with the given message', () {
    final schema = bundled('geometry_msgs/Twist');
    final form = MessageForm()..seed(schema, schema.defaults());
    addTearDown(form.clear);
    form.seed(schema, {'linear': {'x': 1.5}, 'angular': {}});
    expect(form.controllers['linear/x']!.text, MessageForm.fieldText(schema.def(schema.root)!.fields.first, 1.5));
    expect(form.message(schema)['linear']['x'], 1.5);
  });

  test('a field that does not fit says why, without repeating its own name', () {
    final schema = bundled('geometry_msgs/Twist');
    final x = schema.def('geometry_msgs/Twist')!.fields.first;
    final linear = schema.def(x.type)!.fields.first;
    expect(MessageForm.validate(schema, linear, 'linear/x', '0.3', otherwise: '?'), isNull);
    final error = MessageForm.validate(schema, linear, 'linear/x', 'fast', otherwise: '?');
    expect(error, isNotNull);
    expect(error, isNot(startsWith('linear/x:')));
  });

  test('paths join nested names', () {
    expect(MessageForm.path('', 'linear'), 'linear');
    expect(MessageForm.path('pose/position', 'x'), 'pose/position/x');
  });
}
