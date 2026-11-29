import 'dart:math';
import 'map_geometry.dart';

/// The robot on the map from its localization's pose topic (Nav2 AMCL's `amcl_pose`) and its odometry,
/// without /tf.
///
/// /tf is most of what a small live map costs (about 18 KB/s of 45 messages a second on a TurtleBot3,
/// 83 % of the home map's traffic) although the map needs one thing from it: where the robot is on the
/// map. AMCL says that itself, on `amcl_pose`, each time it updates; between updates odometry carries the
/// pose on. AMCL's pose is matched with the odometry pose of the same moment, so a late or slow update
/// does not pull the robot back.
class LocalizedPose {
  LocalizedPose({this.history = const Duration(seconds: 5)});

  /// How much odometry is kept to match a localization update with.
  final Duration history;

  final _odometry = <(double, Pose2D)>[];
  Pose2D? _odom;
  Pose2D? _mapToOdom;
  /// A localization that came before any odometry (AMCL's last pose arrives at once on subscribing).
  (double?, Pose2D)? _waiting;
  String? mapFrame;

  /// The robot on the map, once localization has spoken and odometry is coming; null before.
  Pose2D? get pose {
    final odom = _odom, correction = _mapToOdom;
    return odom == null || correction == null ? null : correction.compose(odom);
  }

  /// A `nav_msgs/Odometry` message.
  void onOdometry(Map<String, dynamic> msg) {
    final p = (msg['pose'] as Map)['pose'] as Map;
    final pose = _pose(p);
    _odom = pose;
    final stamp = stampOf(msg);
    if (stamp != null) _odometry.add((stamp, pose));
    final waiting = _waiting;
    if (waiting != null) {
      _waiting = null;
      _correct(waiting.$2, _odometryAt(waiting.$1) ?? pose);
    }
    if (stamp == null) return;
    final oldest = stamp - history.inMicroseconds / 1e6;
    _odometry.removeWhere((s) => s.$1 < oldest);
  }

  /// A `geometry_msgs/PoseWithCovarianceStamped` (AMCL's `amcl_pose`): the robot on the map at its stamp.
  void onLocalization(Map<String, dynamic> msg) {
    final onMap = _pose((msg['pose'] as Map)['pose'] as Map);
    mapFrame = '${(msg['header'] as Map?)?['frame_id'] ?? 'map'}'.replaceFirst(RegExp('^/'), '');
    final stamp = stampOf(msg);
    // Odometry of that moment; an older pose (AMCL updates only after the robot moved some distance)
    // takes the robot's pose now, which is off by less than that distance until the next update.
    final then = _odometryAt(stamp) ?? _odom;
    if (then == null) {
      _waiting = (stamp, onMap);
      return;
    }
    _correct(onMap, then);
  }

  void _correct(Pose2D onMap, Pose2D odomThen) => _mapToOdom = onMap.compose(inverse(odomThen));

  Pose2D? _odometryAt(double? stamp) {
    if (stamp == null || _odometry.isEmpty) return null;
    var best = _odometry.first;
    for (final s in _odometry) {
      if ((s.$1 - stamp).abs() < (best.$1 - stamp).abs()) best = s;
    }
    // Odometry far from that moment says nothing about it.
    return (best.$1 - stamp).abs() <= 0.5 ? best.$2 : null;
  }

  static Pose2D _pose(Map p) => Pose2D((p['position']['x'] as num).toDouble(), (p['position']['y'] as num).toDouble(),
      p['orientation'] is Map ? yawOf(p['orientation'] as Map) : 0);

  /// A message's header stamp in seconds (ROS 2 sec/nanosec or ROS 1 secs/nsecs), or null.
  static double? stampOf(Map<String, dynamic> msg) {
    final s = (msg['header'] as Map?)?['stamp'];
    if (s is! Map) return null;
    final sec = s['sec'] ?? s['secs'], nano = s['nanosec'] ?? s['nsecs'] ?? 0;
    if (sec is! num || nano is! num) return null;
    return sec.toDouble() + nano.toDouble() / 1e9;
  }
}

/// The pose that undoes [p]: p ∘ inverse(p) is the identity.
Pose2D inverse(Pose2D p) {
  final c = cos(p.yaw), s = sin(p.yaw);
  return Pose2D(-(c * p.x + s * p.y), -(-s * p.x + c * p.y), normalizeAngle(-p.yaw));
}
