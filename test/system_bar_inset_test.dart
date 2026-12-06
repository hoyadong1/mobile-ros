import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ros_tester/widgets/system_bar_inset.dart';

void main() {
  testWidgets('screens end above the system navigation bar; with the bar hidden they use the full height',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<Rect> listArea(double bar) async {
      await tester.pumpWidget(MediaQuery(
        data: MediaQueryData(size: const Size(800, 1200), padding: EdgeInsets.only(top: 24, bottom: bar),
            viewPadding: EdgeInsets.only(top: 24, bottom: bar)),
        child: MaterialApp(
          builder: (context, child) => SystemBarInset(child: child!),
          home: Scaffold(
            floatingActionButton: FloatingActionButton.extended(onPressed: () {}, label: const Text('Save')),
            body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                children: [for (var i = 0; i < 30; i++) SizedBox(height: 60, child: Text('item $i'))])),
        ),
      ));
      return tester.getRect(find.byType(Scaffold));
    }
    expect((await listArea(48)).bottom, 1200 - 48, reason: 'the task bar keeps its own strip');
    expect(tester.getRect(find.byType(FloatingActionButton)).bottom, lessThanOrEqualTo(1200 - 48));
    expect((await listArea(0)).bottom, 1200);
  });
}
