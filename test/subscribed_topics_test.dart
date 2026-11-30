import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/link_watch.dart';
import 'package:ros_tester/ros_connection.dart';

void main() {
  test('a topic stays subscribed while any of its subscriptions does', () {
    final s = SubscribedTopics()..add('/tf', 'a')..add('tf', 'b');
    expect(s.has('/tf'), isTrue);
    expect(s.remove('/tf', 'a'), isTrue, reason: 'b still reads it');
    expect(s.has('tf'), isTrue);
    expect(s.remove('/tf', 'b'), isFalse);
    expect(s.has('/tf'), isFalse);
    s..add('/scan', 'x')..add('/scan', 'y');
    expect(s.remove('/scan', null), isFalse, reason: 'rosbridge: no id ends every subscription');
    expect(s.has('/scan'), isFalse);
  });

  test("messages still in flight after an unsubscribe do not make a steady topic that then 'stops'", () {
    // The bug: /tf (45 Hz) unsubscribed, five more messages arrive, the link watch took them for a steady
    // topic and, when they ended, closed a healthy connection as lost.
    final watch = LinkWatch(), subscribed = SubscribedTopics()..add('/tf', 'probe');
    final t0 = DateTime(2026);
    void receive(String topic, DateTime at) {
      if (subscribed.has(topic)) watch.sample(topic, at);
    }
    for (var i = 0; i < 20; i++) {
      receive('/tf', t0.add(Duration(milliseconds: 22 * i)));
    }
    subscribed.remove('/tf', 'probe');
    watch.forget('/tf');
    for (var i = 20; i < 26; i++) {
      receive('/tf', t0.add(Duration(milliseconds: 22 * i)));
    }
    expect(watch.silent(t0.add(const Duration(seconds: 5))), isFalse);
  });
}
