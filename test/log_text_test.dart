import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ros_tester/agent/audit_log.dart';
import 'package:ros_tester/agent/log_text.dart';
import 'package:ros_tester/l10n/generated/app_localizations.dart';
import 'package:ros_tester/navigation_goal.dart' show RosVersion;
import 'package:ros_tester/robot_summary.dart';

void main() {
  final ko = lookupAppLocalizations(const Locale('ko'));
  final en = lookupAppLocalizations(const Locale('en'));

  test("the assistant's history reads in the app language; anything unknown stays as recorded", () {
    expect(logLineIn(AuditKind.instruction, 'Run routine "patrol" 3 times', ko), '루틴 "patrol" 3번 실행');
    expect(logLineIn(AuditKind.note, 'Routine "patrol": 1 steps.', ko), '루틴 "patrol": 1단계');
    expect(logLineIn(AuditKind.call, 'move(distance_m: 0.2, speed: slow)', ko), '앞뒤로 이동 · 0.2 m · 느림');
    expect(logLineIn(AuditKind.call, 'rotate(angle_deg: 90) (speed capped)', ko), '제자리 회전 · 90° (speed capped)');
    expect(logLineIn(AuditKind.result, 'Moved 0.21 m forward.', ko), '앞으로 0.21 m 이동했어요.');
    expect(logLineIn(AuditKind.result, 'Turned 89° left.', ko), '왼쪽으로 89° 돌았어요.');
    expect(logLineIn(AuditKind.result, 'Stopped.', ko), '정지했어요.');
    expect(logLineIn(AuditKind.result, 'Took a picture with the camera (/cam/image_raw). It is attached.', ko), '사진을 찍었어요.');
    expect(logLineIn(AuditKind.result, 'Battery and log summary: Battery: 80 %.\n\nLog warnings and errors: none.', ko),
        '로그·진단·최근 기록을 살펴봤어요.');
    expect(logLineIn(AuditKind.result,
        'Found 2: 원기둥 on the left, about 1.9 m away (map -0.18, 0.01); 의자 ahead.', ko), '2개 찾았어요: 원기둥 · 왼쪽 · 1.9 m, 의자 · 앞');
    expect(logLineIn(AuditKind.result, 'Did not find a cat in the picture.', ko), isNot(contains('Did not')));
    expect(logLineIn(AuditKind.result, 'Arrived at kitchen.', ko), 'kitchen에 도착했어요.');
    expect(logLineIn(AuditKind.result,
        'Stopped after 0.05 m of 0.2 m: the robot did not get there in time (blocked or slipping?).', ko),
        '0.2 m 중 0.05 m 가고 멈췄어요. 제시간에 도착하지 못했어요(막혔거나 미끄러졌을 수 있어요).');
    expect(logLineIn(AuditKind.result, 'Something new happened.', ko), 'Something new happened.');
    expect(logLineIn(AuditKind.instruction, '앞으로 가', ko), '앞으로 가', reason: 'what the person typed');
    expect(logLineIn(AuditKind.result, 'Moved 0.21 m forward.', en), 'Moved 0.21 m forward.');
  });

  test('the robot kind and its features read in the app language; the assistant keeps English', () {
    const s = RobotSummary(robotKind: RobotKind.turnsInPlace, rosVersion: RosVersion.ros2, features: [
      RobotFeature('lidar', 'LiDAR', ['/scan']),
      RobotFeature('camera', 'Camera', ['/image']),
    ]);
    expect(s.kind, 'Mobile robot (turns in place)');
    expect(s.kindIn(ko), '이동 로봇(제자리 회전)');
    expect(s.features[1].labelIn(ko), '카메라');
    expect(s.assistantCan(ko), contains('카메라로 보기'));
    expect(s.assistantCan(en), contains('look through the camera'));
  });

  test("the assistant's own errors and results are shown in the app language too", () {
    expect(logLineIn(AuditKind.note, 'Interrupted by stop.', ko), '정지로 중단했어요.');
    expect(logLineIn(AuditKind.result, 'Learned: "커피" means go to the kitchen.', ko), '배웠어요: "커피"는 go to the kitchen이라는 뜻이에요.');
    expect(logLineIn(AuditKind.result, 'Made the tool tour (3 steps).', ko), '도구 tour을(를) 만들었어요 (3단계).');
    expect(logLineIn(AuditKind.result, '"가" is a word for moving; it cannot mean something else.', ko),
        '"가"는 이동에 쓰는 말이라 다른 뜻으로 바꿀 수 없어요.');
    expect(agentTextIn('The fleet is still working.', ko), '로봇들이 아직 작업 중이에요.', reason: 'outside the history too');
    expect(agentTextIn('The fleet is still working.', en), 'The fleet is still working.');
    expect(agentTextIn('rosbridge said no', ko), 'rosbridge said no', reason: "a robot's own text stays as it is");
  });
}
