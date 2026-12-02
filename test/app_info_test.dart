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
}
