import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/app_info.dart';

void main() {
  test('appVersion is the version in pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.split(':').last.trim(), appVersion);
  });
  test('the attached line is one short line with no personal details', () {
    final line = diagnosticLine('ko');
    expect(line.contains('\n'), isFalse);
    expect(line.length, lessThanOrEqualTo(100));
    expect(line, startsWith('Mobile ROS $appVersion'));
    expect(line, endsWith('ko'));
  });
  test('a very long system string is cut, and the language is still at the end', () {
    final line = diagnosticLine('ko', system: 'Linux 7.0.0-1020-azure #21~24.04.2-Ubuntu SMP PREEMPT Tue Nov 10 01:36:32 UTC 2026 x86_64 more');
    expect(line.length, lessThanOrEqualTo(100));
    expect(line, endsWith(' · ko'));
    expect(line, startsWith('Mobile ROS $appVersion · Linux'));
  });
}
