import 'app_language.dart';
import 'l10n/generated/app_localizations.dart';
import 'navigation_goal.dart' show RosVersion;
import 'robot_capabilities.dart';
import 'robot_profile.dart';
import 'robot_support.dart';

/// One thing the robot can do or sense, as found on the network.
class RobotFeature {
  const RobotFeature(this.id, this.label, this.topics);

  final String id;
  final String label;
  /// Where it was found (topics or action servers). Empty means not detected.
  final List<String> topics;

  bool get detected => topics.isNotEmpty;

  /// [label] in the app's language.
  String labelIn(AppLocalizations s) => switch (id) {
    'drive' => s.featureDrive, 'odometry' => s.featureOdometry, 'map' => s.featureMap,
    'navigation' => s.featureNavigation, 'lidar' => s.featureLidar, 'camera' => s.featureCamera,
    'depth' => s.featureDepth, 'imu' => s.featureImu, 'battery' => s.featureBattery, 'gps' => s.featureGps,
    'arm' => s.featureArm, 'flight' => s.featureFlight, 'patrol' => s.featurePatrol, 'docking' => s.featureDocking,
    'collision' => s.featureCollisionMonitor, 'diagnostics' => s.featureDiagnostics, _ => label,
  };
}

/// What kind of body the robot has.
enum RobotKind {
  manipulator, noDrive, turnsInPlace, anyDirection, carLike, drone, arm, fixed;

  /// English, as the assistant and the English introduction read it.
  String get english => switch (this) {
    manipulator => 'Mobile manipulator (base + arm)',
    noDrive => 'Robot (no drive topic found)',
    turnsInPlace => 'Mobile robot (turns in place)',
    anyDirection => 'Mobile robot (moves in any direction)',
    carLike => 'Mobile robot (car-like steering)',
    drone => 'Drone',
    arm => 'Robot arm',
    fixed => 'Robot without a mobile base',
  };

  String labelIn(AppLocalizations s) => switch (this) {
    manipulator => s.kindManipulator, noDrive => s.kindNoDrive, turnsInPlace => s.kindTurnsInPlace,
    anyDirection => s.kindAnyDirection, carLike => s.kindCarLike, drone => s.kindDrone, arm => s.kindArm,
    fixed => s.kindFixed,
  };
}

/// A robot kind that was saved as text (in English, or in the language in use then) shown in the language in
/// use now. Anything else, such as a model or a name the user typed, comes back unchanged.
String localizedKindName(String saved, AppLocalizations s) {
  if (saved.isEmpty) return saved;
  for (final kind in RobotKind.values) {
    if (saved == kind.english) return kind.labelIn(s);
    for (final locale in AppLocalizations.supportedLocales) {
      if (saved == kind.labelIn(lookupAppLocalizations(locale))) return kind.labelIn(s);
    }
  }
  return saved;
}

/// What the connected robot is and what it can do, from what it advertises (rosapi topics, action
/// servers, nodes). Only what was found is claimed: anything not seen is "not detected", never guessed.
class RobotSummary {
  const RobotSummary({required this.robotKind, required this.rosVersion, required this.features, this.model, this.robotName,
      this.topicCount = 0, this.nodeCount = 0, this.actionCount = 0, this.discovered = true, this._ros});

  final RobotKind robotKind;
  /// Plain description of the body in English, e.g. "Mobile robot (turns in place)".
  String get kind => robotKind.english;
  /// The same in the app's language ([strings], or the chosen language).
  String kindIn([AppLocalizations? strings]) => robotKind.labelIn(strings ?? appStrings);
  /// A known robot model recognised from node or topic names (e.g. "TurtleBot3"), if any.
  final String? model;
  /// What the robot calls itself (its URDF name, e.g. "turtlebot3_waffle"), when it says.
  final String? robotName;
  final RosVersion rosVersion;
  final String? _ros;
  /// "ROS 2 Jazzy" when the robot named its distribution, else "ROS 2" or "ROS 1".
  String get ros => _ros ?? (rosVersion == RosVersion.ros1 ? 'ROS 1' : 'ROS 2');
  final List<RobotFeature> features;
  final int topicCount, nodeCount, actionCount;
  /// False when the robot did not answer discovery (no rosapi): then little is known.
  final bool discovered;

  RobotFeature? feature(String id) => features.where((f) => f.id == id).firstOrNull;
  bool has(String id) => feature(id)?.detected ?? false;

  /// What the AI assistant will be able to do with this robot, in plain words.
  List<String> assistantCan([AppLocalizations? strings]) {
    final s = strings ?? appStrings;
    return [
      if (has('drive')) robotKind == RobotKind.carLike ? s.canDriveSteer : s.canDriveTurn,
      if (has('navigation')) s.canGoToPlaces,
      if (has('camera')) s.canLook,
      s.canReportStatus,
      s.canRunRoutines,
    ];
  }

  static const _models = <(String, String)>[
    ('turtlebot4', 'TurtleBot4'), ('turtlebot3', 'TurtleBot3'), ('turtlebot', 'TurtleBot'),
    ('husky', 'Clearpath Husky'), ('jackal', 'Clearpath Jackal'), ('husarion', 'Husarion'), ('rosbot', 'Husarion ROSbot'),
    ('go2', 'Unitree Go2'), ('spot', 'Boston Dynamics Spot'), ('ur_', 'Universal Robots arm'),
    ('panda', 'Franka Panda'), ('fr3', 'Franka FR3'), ('xarm', 'UFACTORY xArm'), ('doosan', 'Doosan arm'),
    ('kinova', 'Kinova arm'), ('px4', 'PX4 drone'), ('mavros', 'MAVROS drone'),
  ];

  static String? _recognise(Iterable<String> names) {
    final all = names.map((n) => n.toLowerCase()).toList();
    for (final (key, name) in _models) {
      if (all.any((n) => n.contains(key))) return name;
    }
    return null;
  }

  /// Builds the summary from discovery and the robot profile in use (stored, or suggested from topics).
  factory RobotSummary.from(RobotCapabilities caps, {RobotProfile? profile}) {
    final p = profile ?? suggestProfile(caps.topics, actionServers: caps.actionServers, nodes: caps.nodes);
    // With several robots on the connection, a sensor topic outside this robot's namespace may be another
    // robot's (found with a base and a fixed arm side by side: the arm was shown with the base's lidar).
    // Only what is under its own namespace is claimed; the map is the exception, since robots share one.
    final ns = caps.namespace;
    final ownOnly = caps.sharesNetwork && ns.isNotEmpty;
    List<String> every(String type) => caps.topicsOfType(type);
    List<String> ofType(String type) =>
        ownOnly ? [for (final t in every(type)) if (t.startsWith('$ns/')) t] : every(type);
    // image_transport offers every camera as <topic>/compressedDepth too; that says nothing about the
    // camera being a depth camera, so such a topic counts only when its camera is one.
    const transport = '/compressedDepth';
    String camera(String t) => t.endsWith(transport) ? t.substring(0, t.length - transport.length) : t;
    bool depth(String t) => camera(t).toLowerCase().contains('depth');
    final images = [
      for (final t in [...ofType('sensor_msgs/CompressedImage'), ...ofType('sensor_msgs/Image')])
        if (!t.endsWith(transport) || depth(t)) t,
    ];
    // Navigation's own working data (costmaps, their point clouds) is not a sensor or the map.
    // Likewise MAVROS's obstacle input: a LaserScan it listens to, not a sensor it has.
    bool internal(String t) =>
        t.contains('costmap') || t.contains('clearing_endpoints') || t.contains('/mavros/obstacle/');
    List<String> real(List<String> ts) => [for (final t in ts) if (!internal(t)) t];
    final nav = [
      ?caps.actionNamed('navigate_to_pose'),
      ?caps.actionNamed('move_base'),
    ];
    final arm = p.arm == null ? const <String>[] : [p.arm!.trajectoryTopic, if (p.arm!.gripperAction.isNotEmpty) p.arm!.gripperAction];
    final support = RobotSupport.from(caps);
    final maps = real(every('nav_msgs/OccupancyGrid'))..sort((a, b) => (b == '/map' ? 1 : 0) - (a == '/map' ? 1 : 0));
    final features = <RobotFeature>[
      RobotFeature('drive', 'Driving', p.hasBase && p.commandTopic.isNotEmpty && p.drive != DriveType.aerial
          ? [p.commandTopic == support.commandTopic && support.commandStamped ? '${p.commandTopic} (TwistStamped)' : p.commandTopic]
          : const []),
      RobotFeature('odometry', 'Odometry', ofType('nav_msgs/Odometry')),
      RobotFeature('map', 'Map', maps),
      RobotFeature('navigation', 'Navigation (Nav2)', nav),
      RobotFeature('lidar', 'LiDAR', real(ofType('sensor_msgs/LaserScan'))),
      RobotFeature('camera', 'Camera', [for (final t in images) if (!depth(t)) t]),
      RobotFeature('depth', 'Depth / 3D', real([...[for (final t in images) if (depth(t)) t], ...ofType('sensor_msgs/PointCloud2')])),
      RobotFeature('imu', 'IMU', ofType('sensor_msgs/Imu')),
      RobotFeature('battery', 'Battery', ofType('sensor_msgs/BatteryState')),
      RobotFeature('gps', 'GPS', ofType('sensor_msgs/NavSatFix')),
      RobotFeature('arm', 'Arm', arm),
      RobotFeature('flight', 'Flight (MAVROS)', p.drive == DriveType.aerial ? [p.commandTopic] : const []),
      RobotFeature('patrol', 'Patrol', [?support.followWaypoints]),
      RobotFeature('docking', 'Docking', [?support.dock, ?support.undock]),
      RobotFeature('collision', 'Collision monitor', [?support.collisionMonitor]),
      RobotFeature('diagnostics', 'Diagnostics', [?support.diagnostics]),
    ];
    final kind = switch (p.drive) {
      DriveType.differential when p.arm != null => RobotKind.manipulator,
      DriveType.holonomic when p.arm != null => RobotKind.manipulator,
      DriveType.differential => p.commandTopic.isEmpty ? RobotKind.noDrive : RobotKind.turnsInPlace,
      DriveType.holonomic => RobotKind.anyDirection,
      DriveType.ackermann => RobotKind.carLike,
      DriveType.aerial => RobotKind.drone,
      DriveType.none => p.arm != null ? RobotKind.arm : RobotKind.fixed,
    };
    return RobotSummary(
      robotKind: kind,
      model: _recognise([?caps.robotName, ...caps.nodes, ...caps.topicNames]),
      robotName: caps.robotName,
      rosVersion: caps.rosVersion,
      ros: support.rosLabel,
      features: features,
      topicCount: caps.topicNames.length,
      nodeCount: caps.nodes.length,
      actionCount: caps.actionServers.length,
      discovered: caps.topics != null,
    );
  }
}
