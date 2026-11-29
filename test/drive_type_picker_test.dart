import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ros_tester/control/drive_type_picker.dart';
import 'package:ros_tester/robot_profile.dart';

void main() {
  testWidgets('the type picked stays picked while the screen behind redraws (odometry, camera)', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final suggested = RobotProfile.defaults(DriveType.differential, commandTopic: '/cmd_vel');
    RobotProfile? chosen;
    late StateSetter redraw;
    var frames = 0;
    await tester.pumpWidget(MaterialApp(home: StatefulBuilder(builder: (context, setState) {
      redraw = setState;
      frames++;
      return Scaffold(body: Stack(children: [Text('frame $frames'), DriveTypePicker(suggested: suggested, onChoose: (p) => chosen = p)]));
    })));
    await tester.tap(find.byKey(const Key('type-holonomic')));
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      redraw(() {});
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('profile-continue')));
    expect(chosen?.drive, DriveType.holonomic, reason: 'it used to fall back to the suggestion on every redraw');
    expect(chosen?.commandTopic, '/cmd_vel', reason: 'the suggested command topic is kept');
  });
}
