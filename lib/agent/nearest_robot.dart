import 'dart:math';
import '../map_geometry.dart';

/// A robot that could take a trip: its name, where it is on the map (null when unknown) and where the trip
/// would take it.
typedef TripCandidate = ({String robot, Pose2D? at, Pose2D target});

/// The robot to send when the person says "whichever robot is closest": the free robot nearest its target
/// in a straight line. Robots whose position is unknown are passed over while any position is known; with
/// none known there is no answer (the person picks). Ties go to the first listed.
///
/// Straight-line distance, not the route length: two robots on either side of a wall can come out the
/// wrong way round. Good enough to pick among robots in one open area.
String? nearestRobot(List<TripCandidate> candidates) {
  String? best;
  var bestDistance = double.infinity;
  for (final c in candidates) {
    final at = c.at;
    if (at == null) continue;
    final d = sqrt(pow(at.x - c.target.x, 2) + pow(at.y - c.target.y, 2));
    if (d < bestDistance) {
      best = c.robot;
      bestDistance = d;
    }
  }
  return best;
}

/// The value of a fleet skill's `robot` argument that means "the nearest free robot".
const nearestRobotValue = 'nearest';

/// Fleet skills that take a robot somewhere on the map, so "nearest" means something for them.
const tripSkills = {'go_to_place', 'navigate_to'};
