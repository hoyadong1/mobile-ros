import 'collision_watch.dart' show collisionTopicIn;
import 'costmap_layer.dart' show CostmapKind, costmapTopicIn;
import 'diagnostics.dart' show pickDiagnosticsTopic;
import 'docking.dart' show dockActionsIn;
import 'mapping.dart' show loadMapService;
import 'nav_activity.dart' show behaviorTreeLogTopic;
import 'nav_tools.dart';
import 'navigation_goal.dart' show RosVersion;
import 'patrol.dart' show followWaypointsIn;
import 'robot_capabilities.dart';
import 'robot_profile.dart' show isTwistStamped;

/// What one robot supports, decided in one place from one discovery snapshot: the ROS distribution, how it
/// takes velocity commands, and which parts of Nav2 and its tooling run on it. Screens and the assistant read
/// this instead of each searching the topic, action and service lists again, and a new ROS distribution
/// (a renamed action, a new message type) is handled here.
///
/// Everything is what the robot advertises; nothing is assumed from the distribution name alone.
class RobotSupport {
  const RobotSupport({
    this.rosVersion = RosVersion.ros2,
    this.distro,
    this.commandTopic,
    this.commandStamped = false,
    this.navigateToPose,
    this.behaviorTreeLog,
    this.followWaypoints,
    this.dock,
    this.undock,
    this.navTools = NavTools.none,
    this.loadMap,
    this.localCostmap,
    this.globalCostmap,
    this.collisionMonitor,
    this.diagnostics,
    this.localizationPose,
    this.costmapFilterInfo = const [],
  });

  factory RobotSupport.from(RobotCapabilities caps) {
    final ns = caps.namespace;
    final names = caps.topicNames;
    final types = [for (final t in (caps.topics?['types'] as List? ?? const [])) '$t'.replaceFirst('/msg/', '/')];
    final topicTypes = {for (var i = 0; i < names.length && i < types.length; i++) names[i]: types[i]};
    // The command topic people drive: `<ns>/cmd_vel` when there is one, else the only velocity topic.
    final velocity = [
      for (final e in topicTypes.entries)
        if (e.value == 'geometry_msgs/Twist' || isTwistStamped(e.value)) e.key,
    ]..sort();
    final command = topicTypes.containsKey('$ns/cmd_vel') ? '$ns/cmd_vel'
        : velocity.where((t) => t.endsWith('/cmd_vel')).firstOrNull ?? (velocity.length == 1 ? velocity.first : null);
    final navigate = caps.rosVersion == RosVersion.ros1 ? null : caps.actionNamed('navigate_to_pose');
    final treeLog = navigate == null ? null : behaviorTreeLogTopic(navigate);
    final (:dock, :undock) = dockActionsIn(caps.actionServers, namespace: ns);
    return RobotSupport(
      rosVersion: caps.rosVersion,
      distro: caps.distro,
      commandTopic: command,
      commandStamped: command != null && isTwistStamped(topicTypes[command]),
      navigateToPose: navigate,
      behaviorTreeLog: treeLog != null && topicTypes.containsKey(treeLog) ? treeLog : null,
      followWaypoints: followWaypointsIn(caps.actionServers, namespace: ns),
      dock: dock,
      undock: undock,
      navTools: navToolsIn(caps.services, namespace: ns),
      loadMap: loadMapService(caps.services, namespace: ns),
      localCostmap: costmapTopicIn(topicTypes, CostmapKind.local, namespace: ns),
      globalCostmap: costmapTopicIn(topicTypes, CostmapKind.global, namespace: ns),
      collisionMonitor: collisionTopicIn(topicTypes, namespace: ns),
      diagnostics: pickDiagnosticsTopic(topicTypes),
      localizationPose: _amclPose(topicTypes, ns),
      costmapFilterInfo: [for (final e in topicTypes.entries)
        if (e.value == 'nav2_msgs/CostmapFilterInfo' && (ns.isEmpty || e.key.startsWith('$ns/') || e.key.split('/').length == 2)) e.key]..sort(),
    );
  }

  static String? _amclPose(Map<String, String> topicTypes, String ns) {
    final name = '$ns/amcl_pose';
    return topicTypes[name] == 'geometry_msgs/PoseWithCovarianceStamped' ? name : null;
  }

  final RosVersion rosVersion;
  /// `humble`, `jazzy`, `kilted`, `lyrical`, … when the robot's rosapi says; null otherwise.
  final String? distro;
  /// The velocity command topic, and whether it takes `geometry_msgs/TwistStamped` (Nav2 and ros2_control
  /// from Kilted on) rather than `Twist`.
  final String? commandTopic;
  final bool commandStamped;
  /// Nav2's NavigateToPose action, and the behavior tree log next to it (what Nav2 is doing on a trip).
  final String? navigateToPose, behaviorTreeLog;
  /// Nav2's FollowWaypoints action (patrol).
  final String? followWaypoints;
  /// Nav2 docking (Jazzy on): DockRobot and UndockRobot.
  final String? dock, undock;
  /// Costmap clearing services.
  final NavTools navTools;
  /// map_server's LoadMap service.
  final String? loadMap;
  /// The costmap topics (shown as map layers).
  final String? localCostmap, globalCostmap;
  /// Nav2 collision_monitor's state topic.
  final String? collisionMonitor;
  /// /diagnostics_agg or /diagnostics.
  final String? diagnostics;
  /// AMCL's pose on the map (`amcl_pose`): with odometry, the robot on the map without /tf.
  final String? localizationPose;
  /// Nav2 costmap filter info topics (keepout, speed): zones drawn in the app become their masks.
  final List<String> costmapFilterInfo;
  bool get hasZoneFilters => costmapFilterInfo.isNotEmpty;

  bool get hasNav2 => navigateToPose != null;
  bool get canPatrol => followWaypoints != null;
  bool get canDock => dock != null || undock != null;

  /// e.g. "ROS 2 Jazzy", "ROS 2", "ROS 1".
  String get rosLabel {
    if (rosVersion == RosVersion.ros1) return 'ROS 1';
    final d = distro;
    return d == null || d.isEmpty ? 'ROS 2' : 'ROS 2 ${d[0].toUpperCase()}${d.substring(1)}';
  }

  /// For logs, tests and support: what was found, one line each.
  Map<String, Object?> toJson() => {
    'ros': rosLabel,
    'commandTopic': commandTopic,
    'commandStamped': commandStamped,
    'navigateToPose': navigateToPose,
    'behaviorTreeLog': behaviorTreeLog,
    'followWaypoints': followWaypoints,
    'dock': dock,
    'undock': undock,
    'clearLocalCostmap': navTools.clearLocal,
    'clearGlobalCostmap': navTools.clearGlobal,
    'loadMap': loadMap,
    'localCostmap': localCostmap,
    'globalCostmap': globalCostmap,
    'collisionMonitor': collisionMonitor,
    'diagnostics': diagnostics,
    'localizationPose': localizationPose,
    'costmapFilterInfo': costmapFilterInfo,
  };
}
