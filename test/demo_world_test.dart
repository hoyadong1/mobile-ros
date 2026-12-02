import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:ros_tester/demo/demo_world.dart';

void main() {
  DemoWorld world() => DemoWorld(autoTick: false);

  void drive(DemoWorld w, double linear, double angular, double seconds) {
    for (var t = 0.0; t < seconds; t += 0.05) {
      w.command(linear, angular);
      w.step(0.05);
    }
  }

  test('the home has outside walls, free rooms and doors a robot fits through', () {
    final w = world();
    expect(w.occupied(-4.97, 0), isTrue);
    expect(w.occupied(6, 0), isTrue, reason: 'outside the map counts as a wall');
    expect(w.fits(DemoWorld.start.x, DemoWorld.start.y), isTrue);
    for (final door in [(1.0, -1.8), (1.0, 2.5), (3.0, 0.5), (-1.95, 1.0)]) {
      expect(w.fits(door.$1, door.$2), isTrue, reason: 'door at $door');
    }
    for (final room in DemoWorld.rooms) {
      final c = room.center;
      expect(w.roomAt(c.x, c.y)?.id, room.id);
    }
    expect(w.roomAt(DemoWorld.start.x, DemoWorld.start.y)?.id, 'living');
  });

  test('drives forward with limited acceleration and top speed', () {
    final w = world();
    w.command(1.0, 0); // more than the robot can do
    w.step(0.05);
    expect(w.linear, closeTo(DemoWorld.linearAccel * 0.05, 1e-9));
    drive(w, 1.0, 0, 2);
    expect(w.linear, DemoWorld.maxLinear);
    expect(w.x, greaterThan(DemoWorld.start.x + 0.3));
    expect(w.y, closeTo(DemoWorld.start.y, 1e-9));
    expect(w.travelled, closeTo(w.x - DemoWorld.start.x, 1e-6));
  });

  test('turns in place and counts the turning', () {
    final w = world();
    drive(w, 0, 1.0, 3);
    expect(w.x, DemoWorld.start.x);
    expect(w.turned, greaterThan(2.5));
    expect(w.yaw, closeTo(math.atan2(math.sin(w.turned), math.cos(w.turned)), 1e-9));
  });

  test('stops when the commands stop, as with a real command timeout', () {
    var now = DateTime(2026, 12, 2);
    final w = DemoWorld(autoTick: false, clock: () => now);
    w.command(0.2, 0);
    for (var i = 0; i < 40; i++) {
      now = now.add(const Duration(milliseconds: 50));
      w.step(0.05);
    }
    expect(w.linear, 0, reason: 'no command for 2 s');
  });

  test('the collision monitor slows the robot near a wall and stops it just before', () {
    final w = world();
    w.place(-4.3, 0, math.pi); // facing the west wall, 0.4 m from its edge
    drive(w, 0.26, 0, 0.5);
    expect(w.collisionAction, 2, reason: 'slowing down');
    expect(w.linear, lessThanOrEqualTo(DemoWorld.maxLinear * 0.4 + 1e-9));
    drive(w, 0.26, 0, 6);
    expect(w.collisionAction, 1, reason: 'stopped');
    expect(w.linear, 0);
    expect(w.bumps, 0, reason: 'it never touched the wall');
    expect(w.clearanceAhead(), inInclusiveRange(0.0, DemoWorld.stopClearance + 0.03));
    drive(w, -0.1, 0, 1); // backing away is allowed
    expect(w.x, greaterThan(-4.9 + DemoWorld.robotRadius + 0.1));
  });

  test('without the collision monitor in the way (a turn), walls still cannot be passed', () {
    final w = world();
    w.place(-4.68, 0, math.pi / 2); // right next to the west wall, driving along it
    drive(w, 0.26, 0.3, 4); // curving into it
    expect(w.fits(w.x, w.y), isTrue);
  });

  test('the laser sees the wall ahead at the right distance', () {
    final w = world();
    w.place(-4.0, -1.5, math.pi); // facing west; the wall's inside face is at x = -4.9
    final ranges = w.scan();
    expect(ranges, hasLength(DemoWorld.scanBeams));
    final ahead = ranges[DemoWorld.scanBeams ~/ 2]!; // index 180 = straight ahead
    final scannerX = -4.0 - DemoWorld.scanOffsetX; // the laser sits 6.4 cm behind the centre
    expect(ahead, closeTo(scannerX - -4.9, 0.05));
    expect(ranges.whereType<double>().every((r) => r >= DemoWorld.scanRangeMin && r <= DemoWorld.scanRangeMax), isTrue);
  });

  test('the battery runs down slowly, faster when driving', () {
    final a = world(), b = world();
    drive(a, 0, 0, 10);
    drive(b, 0.26, 0, 10);
    expect(a.battery, lessThan(0.87));
    expect(b.battery, lessThan(a.battery));
  });

  test('runs while a connection is attached and stops after the last one', () async {
    final w = DemoWorld();
    w.attach();
    w.attach();
    await Future<void>.delayed(const Duration(milliseconds: 160));
    final ran = w.elapsed;
    expect(ran, greaterThan(0));
    w.detach();
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(w.elapsed, greaterThan(ran), reason: 'one connection is still open');
    w.detach();
    final stopped = w.elapsed;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(w.elapsed, stopped);
  });
}
