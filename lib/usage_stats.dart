import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_info.dart';
import 'app_language.dart';

/// Usage statistics: counts of which screens are opened and which problems happen, sent once a day, only after the
/// person said yes (asked once, first launch; changeable in the menu). Counts only: no robot address or name, map,
/// position, conversation, email or account. The server (`/api/stats`) accepts only these names.
class UsageStats {
  UsageStats._();
  static final instance = UsageStats._();

  /// The only things ever counted (the server checks the same list).
  static const names = {
    'screen_workspace', 'screen_control', 'screen_map', 'screen_assistant', 'screen_status', 'screen_incidents',
    'screen_explorer', 'screen_params', 'screen_publish',
    'connect_fail', 'link_lost', 'link_lost_moving', 'stop_pressed',
    'nav_succeeded', 'nav_failed', 'nav_canceled',
    // 2.5.1 (the server accepts these since 12/06): the demo robot and the first run.
    'demo_open', 'demo_mission_done', 'demo_real_robot', 'onboarding_demo', 'onboarding_connect', 'onboarding_skip',
    'connect_help', 'connect_ok',
  };

  static const _consentKey = 'usage_stats_consent', _countsKey = 'usage_stats_counts', _sentKey = 'usage_stats_sent';
  static const _server = String.fromEnvironment('CLOUD_SERVER', defaultValue: 'https://mobile-ros.com');

  /// null: not asked yet. Nothing is counted or sent unless true.
  bool? consent;
  final counts = <String, int>{};
  int _sentAt = 0;
  Timer? _saving;

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      consent = p.getBool(_consentKey);
      _sentAt = p.getInt(_sentKey) ?? 0;
      counts.clear();
      if (consent == true) {
        final saved = jsonDecode(p.getString(_countsKey) ?? '{}');
        if (saved is Map) {
          for (final e in saved.entries) {
            if (names.contains(e.key) && e.value is int) counts['${e.key}'] = e.value as int;
          }
        }
      }
    } catch (_) {}
  }

  void count(String name) {
    if (consent != true || !names.contains(name)) return;
    counts[name] = (counts[name] ?? 0) + 1;
    _saving ??= Timer(const Duration(seconds: 5), () { _saving = null; _save(); });
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_countsKey, jsonEncode(counts));
    } catch (_) {}
  }

  Future<void> setConsent(bool allowed) async {
    consent = allowed;
    if (!allowed) counts.clear();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_consentKey, allowed);
      if (!allowed) await p.remove(_countsKey);
    } catch (_) {}
  }

  /// The report as sent: the person's language and phone, and the counts. Nothing that says who.
  Map<String, dynamic> report() {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final scale = dispatcher.textScaleFactor;
    return {
      'v': 1,
      'app': appVersion,
      'os': kIsWeb ? 'web' : Platform.operatingSystem,
      'lang': appLocale.value.toLanguageTag(),
      'device': dispatcher.locale.languageCode,
      'text': scale >= 1.8 ? 'xlarge' : scale >= 1.3 ? 'large' : 'normal',
      'counts': Map<String, int>.of(counts),
    };
  }

  /// Sends the counts when allowed, at most once a day. Failures are ignored; the counts are kept for next time.
  Future<void> flush({http.Client? client, DateTime? now, String server = _server}) async {
    if (consent != true || counts.isEmpty) return;
    final time = (now ?? DateTime.now()).millisecondsSinceEpoch;
    if (time - _sentAt < const Duration(hours: 20).inMilliseconds) return;
    final c = client ?? http.Client();
    try {
      final response = await c.post(Uri.parse(server).resolve('/api/stats'),
          headers: {'content-type': 'application/json'}, body: jsonEncode(report()))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode ~/ 100 != 2) return;
      counts.clear();
      _sentAt = time;
      final p = await SharedPreferences.getInstance();
      await p.setInt(_sentKey, time);
      await p.remove(_countsKey);
    } catch (_) {
      // Offline or the server is busy: try again next launch.
    } finally {
      if (client == null) c.close();
    }
  }
}
