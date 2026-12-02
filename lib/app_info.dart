import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;

/// The app's version as in pubspec.yaml (test/app_info_test.dart fails when they differ).
const appVersion = '2.4.1+21';

/// One line a person can attach to a letter about a problem: app version, system and language. Nothing about
/// the person, the robot or the network.
String diagnosticLine(String languageCode) {
  final system = kIsWeb ? 'web' : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}'.split('\n').first;
  final line = 'Mobile ROS $appVersion · $system · $languageCode';
  return line.length > 100 ? line.substring(0, 100) : line;
}
