import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;

/// The app's version as in pubspec.yaml (test/app_info_test.dart fails when they differ).
const appVersion = '2.5.0+22';

/// One line a person can attach to a letter about a problem: app version, system and language. Nothing about
/// the person, the robot or the network.
String diagnosticLine(String languageCode, {String? system}) {
  system ??= kIsWeb ? 'web' : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'.split('\n').first;
  // Long system strings (a Linux kernel build) are cut, never the language at the end.
  final head = 'Mobile ROS $appVersion · ', tail = ' · $languageCode';
  final room = 100 - head.length - tail.length;
  return '$head${system.length > room ? system.substring(0, room < 0 ? 0 : room) : system}$tail';
}
