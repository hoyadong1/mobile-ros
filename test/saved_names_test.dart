import 'dart:ui' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/l10n/generated/app_localizations.dart';
import 'package:ros_tester/robot_capabilities.dart';
import 'package:ros_tester/robot_summary.dart';
import 'support/fake_ros_connection.dart';

void main() {
  urdfTests();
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

void urdfTests() {
  test('the robot name comes from the URDF root, and generic names say nothing', () {
    expect(urdfRobotName('<?xml version="1.0" ?>\n<robot name="turtlebot3_waffle" xmlns:xacro="x">'), 'turtlebot3_waffle');
    expect(urdfRobotName('<robot version="1" name = "husky_a200">'), 'husky_a200');
    expect(urdfRobotName('<robot name="robot">'), isNull);
    expect(urdfRobotName('<robot_state name="x">'), isNull);
    expect(urdfRobotName(''), isNull);
  });

  test('discovery asks each robot_state_publisher for robot_description and names the robot', () async {
    final robot = FakeConnection()
      ..serviceResponses['/rosapi/nodes'] = {'nodes': ['/robot_state_publisher', '/amcl']}
      ..serviceResponses['/robot_state_publisher/get_parameters'] = {
        'values': [{'type': 4, 'string_value': '<robot name="turtlebot3_waffle">'}]};
    final caps = await RobotCapabilities.discover(robot);
    expect(caps.robotName, 'turtlebot3_waffle');
    expect(RobotSummary.from(caps).model, 'TurtleBot3', reason: 'the URDF name also tells the model');
    expect(robot.calls.any((c) => c.$1 == '/robot_state_publisher/get_parameters'
        && (c.$2['names'] as List).contains('robot_description')), isTrue);
  });

  test('a robot without a robot_state_publisher simply has no name', () async {
    final caps = await RobotCapabilities.discover(FakeConnection());
    expect(caps.robotName, isNull);
  });
}
