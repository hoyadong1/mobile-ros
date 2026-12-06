import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ros_tester/widgets/map_gestures.dart';

void main() {
  testWidgets('an up-or-down drag on a map in a scrolling page moves the map, not the page; a tap still taps',
      (tester) async {
    var moved = Offset.zero;
    var taps = 0, outerTaps = 0;
    final scroll = ScrollController();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListView(controller: scroll, children: [
      GestureDetector(onTap: () => outerTaps++, child: SizedBox(height: 300, child: MapGestures(
        onScaleUpdate: (d) => moved += d.focalPointDelta,
        onTapUp: (_) => taps++,
        child: const ColoredBox(key: Key('map'), color: Colors.black)))),
      const SizedBox(height: 2000),
    ]))));

    await tester.drag(find.byKey(const Key('map')), const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(scroll.offset, 0, reason: 'the page did not scroll');
    expect(moved.dy, lessThan(-80), reason: 'the map got the drag');

    await tester.drag(find.byKey(const Key('map')), const Offset(60, 0));
    expect(moved.dx, greaterThan(30), reason: 'a few pixels go to telling a drag from a tap');

    await tester.tap(find.byKey(const Key('map')));
    expect(taps, 1);

    // Outside the map the page scrolls as usual.
    await tester.drag(find.byType(ListView), const Offset(0, -500), warnIfMissed: false);
    await tester.dragFrom(const Offset(400, 500), const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    expect(outerTaps, 0);
  });
}
