import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ros_tester/usage_stats.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final stats = UsageStats.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await stats.load();
  });

  test('nothing is counted or sent before the person says yes', () async {
    expect(stats.consent, isNull);
    stats.count('screen_map');
    expect(stats.counts, isEmpty);
    var calls = 0;
    await stats.flush(client: MockClient((r) async { calls++; return http.Response('{}', 200); }));
    expect(calls, 0);
  });

  test('after yes: only known names are counted; the report holds counts and phone facts, nothing about the person', () async {
    await stats.setConsent(true);
    stats.count('screen_map');
    stats.count('screen_map');
    stats.count('link_lost');
    stats.count('robot 192.168.0.7'); // not on the list: dropped
    Map<String, dynamic>? sent;
    String? path;
    await stats.flush(server: 'https://example.test', client: MockClient((r) async {
      sent = jsonDecode(r.body) as Map<String, dynamic>;
      path = r.url.path;
      return http.Response('{"ok":true}', 200);
    }));
    expect(path, '/api/stats');
    expect(sent!['counts'], {'screen_map': 2, 'link_lost': 1});
    expect(sent!.keys.toSet(), {'v', 'app', 'os', 'lang', 'device', 'text', 'counts'});
    expect(stats.counts, isEmpty, reason: 'sent counts are cleared');
  });

  test('at most one report a day; a failed send keeps the counts', () async {
    await stats.setConsent(true);
    stats.count('stop_pressed');
    final t0 = DateTime(2026, 12, 2, 9);
    await stats.flush(now: t0, client: MockClient((r) async => http.Response('busy', 503)));
    expect(stats.counts, {'stop_pressed': 1}, reason: 'failed: kept for next time');
    var calls = 0;
    final ok = MockClient((r) async { calls++; return http.Response('{}', 200); });
    await stats.flush(now: t0, client: ok);
    expect(calls, 1);
    stats.count('stop_pressed');
    await stats.flush(now: t0.add(const Duration(hours: 5)), client: ok);
    expect(calls, 1, reason: 'too soon');
    await stats.flush(now: t0.add(const Duration(hours: 21)), client: ok);
    expect(calls, 2);
  });

  test('saying no clears what was counted and stops counting', () async {
    await stats.setConsent(true);
    stats.count('screen_map');
    await stats.setConsent(false);
    expect(stats.counts, isEmpty);
    stats.count('screen_map');
    expect(stats.counts, isEmpty);
  });
}
