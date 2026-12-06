import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';

import 'app_language.dart';

/// The app icon's long-press menu on Android: Stop every robot, and connect to one of the recent robots.
/// The items open the app the way the home widget does (mobileros://stop, mobileros://connect?robot=N), so
/// lib/robot_widget.dart handles them.
class AppShortcuts {
  AppShortcuts._();
  static const _channel = MethodChannel('mobile_ros/shortcuts');
  static String _last = '';

  /// The menu items for these recent robots (by their titles, most recent first).
  static List<Map<String, String>> items(List<String> robots) => [
        {'id': 'stop', 'label': appStrings.stopRobots, 'uri': 'mobileros://stop'},
        for (var i = 0; i < robots.length && i < 3; i++)
          {'id': 'connect$i', 'label': appStrings.connectTo(robots[i]), 'uri': 'mobileros://connect?robot=$i'},
      ];

  /// Updates the menu when it changed (Android limits how often apps may do this).
  static Future<void> update(List<String> robots) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final list = items(robots);
    final key = list.map((m) => '${m['id']}=${m['label']}').join('|');
    if (key == _last) return;
    _last = key;
    try {
      await _channel.invokeMethod<bool>('set', {'items': list});
    } catch (_) {}
  }
}
