import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// Words people read belong in lib/l10n (five languages). This catches English written straight into a
/// widget, which every language then shows in English (found twice on the map screen of a real tablet).
final _uiString = RegExp(r"(?:\bText\(|tooltip:\s*|semanticLabel:\s*|labelText:\s*|hintText:\s*|helperText:\s*|"
    r"_roundButton\([^,]+,\s*)(?:const\s+)?'((?:[^'\\]|\\.)*)'");
/// The first branch of a condition written inside Text(...) or a tooltip: `Text(on ? 'English' : other)`.
final _conditionalText = RegExp(r"(?:\bText\(|tooltip:\s*)[^'(),]*\?\s*'((?:[^'\\]|\\.)*)'");
/// And the second branch: `Text(on ? other : 'English')`, `tooltip: on ? other : 'English'`.
final _elseText = RegExp(r"(?:\bText\(|tooltip:\s*)[^'(),]*\?[^'():,]*:\s*'((?:[^'\\]|\\.)*)'");

/// What stays as written: names, units, ROS types, paths and addresses (the same in every language).
bool _allowed(String text) =>
    text.contains('/') || text == 'Mobile ROS' || text.startsWith('MJPEG') || text.startsWith('ALT ') || text.contains('m/s');

/// [text] without its `${...}` and `$name` parts (nested braces included).
String _withoutInterpolation(String text) {
  final out = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    if (text[i] == r'$' && i + 1 < text.length && text[i + 1] == '{') {
      var depth = 0;
      for (i++; i < text.length; i++) {
        if (text[i] == '{') depth++;
        if (text[i] == '}' && --depth == 0) break;
      }
    } else if (text[i] == r'$') {
      while (i + 1 < text.length && RegExp(r'\w').hasMatch(text[i + 1])) { i++; }
    } else {
      out.write(text[i]);
    }
  }
  return out.toString();
}

void main() {
  test('every language has every message (no English fallback hiding in one language)', () {
    Set<String> keys(String language) => (jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync()) as Map<String, dynamic>)
        .keys.where((k) => !k.startsWith('@')).toSet();
    final english = keys('en');
    for (final language in ['ko', 'ja', 'zh', 'es']) {
      final other = keys(language);
      expect(english.difference(other), isEmpty, reason: 'missing in app_$language.arb');
      expect(other.difference(english), isEmpty, reason: 'only in app_$language.arb');
    }
  });
  test('no English words written straight into widgets', () {
    final offenders = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final path = file.path.replaceAll(r'\', '/');
      if (!path.endsWith('.dart') || path.contains('/l10n/')) continue;
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final match in [..._uiString.allMatches(lines[i]), ..._conditionalText.allMatches(lines[i]), ..._elseText.allMatches(lines[i])]) {
          final text = match.group(1)!;
          if (_allowed(text)) continue;
          if (RegExp('[a-z]{3,}').hasMatch(_withoutInterpolation(text))) offenders.add('$path:${i + 1}: $text');
        }
      }
    }
    expect(offenders, isEmpty, reason: 'Put these words in lib/l10n/app_*.arb and use context.strings.');
  });
}
