import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/app_shortcuts.dart';
import 'package:ros_tester/robot_widget.dart';

void main() {
  test('the app icon menu: Stop first, then the three most recent robots', () {
    final items = AppShortcuts.items(['Lab bot', 'Arm', 'Drone', 'Old one']);
    expect([for (final i in items) i['id']], ['stop', 'connect0', 'connect1', 'connect2']);
    expect(items[0]['uri'], 'mobileros://stop');
    expect(items[2]['uri'], 'mobileros://connect?robot=1');
    expect(items[2]['label'], 'Connect: Arm');
    expect(AppShortcuts.items(const []).single['id'], 'stop');
  });

  test('shortcut, tile and widget taps become the same actions', () {
    expect(RobotWidget.actionOf(Uri.parse('mobileros://stop')), 'stop');
    expect(RobotWidget.actionOf(Uri.parse('mobileros://connect')), 'connect');
    expect(RobotWidget.actionOf(Uri.parse('mobileros://connect?robot=2')), 'connect:2');
    expect(RobotWidget.actionOf(Uri.parse('mobileros://run?routine=abc')), 'run:abc');
  });
}
