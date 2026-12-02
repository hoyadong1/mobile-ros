import 'dart:ui' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/l10n/generated/app_localizations.dart';
import 'package:ros_tester/robot_summary.dart';

void main() {
  final ko = lookupAppLocalizations(const Locale('ko'));
  final en = lookupAppLocalizations(const Locale('en'));

  test('a robot kind saved in English or another language is shown in the language in use', () {
    expect(localizedKindName('Mobile robot (turns in place)', ko), ko.kindTurnsInPlace);
    expect(localizedKindName(en.kindDrone, ko), ko.kindDrone);
    expect(localizedKindName(ko.kindArm, en), en.kindArm);
  });

  test('a name the person typed, or a model, is left as it is', () {
    expect(localizedKindName('Lab robot', ko), 'Lab robot');
    expect(localizedKindName('TurtleBot3', ko), 'TurtleBot3');
    expect(localizedKindName('', ko), '');
  });
}
