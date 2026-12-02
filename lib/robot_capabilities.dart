import 'navigation_goal.dart' show RosVersion, detectRosVersion;
import 'ros_connection.dart';
import 'topic_discovery.dart';

/// What the robot offers, read once from rosapi: its topics (with types), action servers and nodes,
/// plus topic choices made from them. Screens that used to run this discovery each on their own
/// (control, map) share one snapshot per session, and later the AI agent reads its skill list from it.
///
/// Every rosapi call is optional: a robot without rosapi (or an old one) gives empty lists, and the
/// screens fall back to conventional names as before.
class RobotCapabilities {
  RobotCapabilities({required this._connection, this.topics, this.actionServers = const [],
      this.nodes = const [], this.services = const [], this.distro, this.namespace = '', this.sharesNetwork = false,
      this.urdfNames = const {}, DateTime? discoveredAt})
      : rosVersion = detectRosVersion(topics),
        discoveredAt = discoveredAt ?? DateTime.now();

  /// Asks rosapi for topics, action servers, nodes, services and the ROS distribution.
  static Future<RobotCapabilities> discover(RosConnection connection) async {
    Map<String, dynamic>? topics;
    try {
      topics = await connection.call('/rosapi/topics');
    } catch (_) {}
    var actions = <String>[];
    try {
      actions = List<String>.from((await connection.call('/rosapi/action_servers'))['action_servers'] as List? ?? const []);
    } catch (_) {} // ROS 1 or an older rosapi
    var nodes = <String>[];
    try {
      nodes = List<String>.from((await connection.call('/rosapi/nodes'))['nodes'] as List? ?? const []);
    } catch (_) {}
    var services = <String>[];
    try {
      services = List<String>.from((await connection.call('/rosapi/services'))['services'] as List? ?? const []);
    } catch (_) {}
    String? distro;
    try {
      final answer = await connection.call('/rosapi/get_ros_version');
      final name = '${answer['distro'] ?? ''}'.trim().toLowerCase();
      if (RegExp(r'^[a-z]+$').hasMatch(name)) distro = name;
    } catch (_) {} // ROS 1, an older rosapi, or a bridge without it (Zenoh, Foxglove)
    final urdfNames = await _readUrdfNames(connection, nodes);
    return RobotCapabilities(connection: connection, topics: topics, actionServers: actions, nodes: nodes,
        services: services, distro: distro, urdfNames: urdfNames);
  }

  /// The robot's own name, from the `<robot name="...">` of its URDF: asked of each robot_state_publisher
  /// (one per robot) as a parameter. Keyed by that node's name. Best effort: a robot without one, or without
  /// rosapi (no node list), simply has no name here.
  static Future<Map<String, String>> _readUrdfNames(RosConnection connection, List<String> nodes) async {
    final publishers = nodes.where((n) => n == '/robot_state_publisher' || n.endsWith('/robot_state_publisher')).take(8);
    // All at once: a robot that does not answer costs one wait, not one per robot.
    final found = await Future.wait([for (final node in publishers) () async {
      try {
        final answer = await connection.call('$node/get_parameters', {'names': ['robot_description']})
            .timeout(const Duration(seconds: 2));
        final values = answer['values'];
        final text = values is List && values.isNotEmpty && values.first is Map ? '${(values.first as Map)['string_value'] ?? ''}' : '';
        final name = urdfRobotName(text);
        return name == null ? null : MapEntry(node, name);
      } catch (_) {
        return null;
      }
    }()]);
    return {for (final e in found) if (e != null) e.key: e.value};
  }

  final RosConnection _connection;

  /// The raw /rosapi/topics answer ({topics: [...], types: [...]}), or null if rosapi did not answer.
  final Map<String, dynamic>? topics;
  final List<String> actionServers;
  final List<String> nodes;
  /// Service names (rosapi), e.g. `/local_costmap/clear_entirely_local_costmap`; empty when unknown.
  final List<String> services;
  /// The ROS 2 distribution in lower case (`humble`, `jazzy`, `kilted`, `lyrical`, …) when the robot says.
  final String? distro;
  /// The robot this snapshot is about, e.g. `/robot1`, or '' for a robot at the root (see [scoped]).
  final String namespace;
  /// Whether other robots were found on the same connection. Topics outside every robot's namespace
  /// (a stray `/scan`) then cannot be said to be this robot's.
  final bool sharesNetwork;
  final RosVersion rosVersion;
  final DateTime discoveredAt;

  /// Robot names read from URDFs, by robot_state_publisher node (see [robotName]).
  final Map<String, String> urdfNames;

  /// What this robot calls itself (`turtlebot3_waffle`): its URDF name. At the root, the only one found;
  /// inside a namespace, that namespace's own.
  String? get robotName => namespace.isEmpty
      ? (urdfNames['/robot_state_publisher'] ?? (urdfNames.length == 1 ? urdfNames.values.first : null))
      : urdfNames['$namespace/robot_state_publisher'];

  final _picks = <String, Future<String?>>{};

  List<String> get topicNames => (topics?['topics'] as List?)?.map((t) => '$t').toList() ?? const [];

  /// Topics of [type], ROS 1 or ROS 2 spelling.
  List<String> topicsOfType(String type) => _topicsOfType(topics, type);

  /// The type the robot lists for [topic], or null when it is not there.
  String? typeOf(String topic) {
    final names = (topics?['topics'] as List?) ?? const [];
    final types = (topics?['types'] as List?) ?? const [];
    final i = names.indexOf(topic);
    return i >= 0 && i < types.length ? '${types[i]}' : null;
  }

  /// A velocity command topic to write to: Twist first, else TwistStamped (Nav2 and ros2_control set up
  /// stamped, the default from Kilted on).
  Future<String?> pickVelocityCommand() async =>
      await pick('geometry_msgs/Twist', 'cmd_vel', role: TopicRole.write) ??
      await pick('geometry_msgs/TwistStamped', 'cmd_vel', role: TopicRole.write);

  /// The topic of [type] to use, preferring the [conventional] name and skipping topics nobody
  /// publishes (for [TopicRole.read]) or listens (for [TopicRole.write]) on. See [pickTopic].
  /// Answers are remembered, so screens asking the same question share one set of rosapi calls.
  Future<String?> pick(String type, String conventional, {TopicRole role = TopicRole.read}) =>
      _picks.putIfAbsent('$type|$conventional|${role.name}',
          // In a robot's namespace its own `<ns>/odom` ranks first, before a shared `/odom`.
          () => pickTopic(_connection, topics, type,
              namespace.isEmpty ? conventional : '${namespace.substring(1)}/$conventional', role: role));

  /// The first action server named [name] or ending in `/name` (e.g. `navigate_to_pose`).
  String? actionNamed(String name) =>
      actionServers.where((a) => a == '/$name' || a.endsWith('/$name')).firstOrNull;

  Duration get age => DateTime.now().difference(discoveredAt);

  /// The robots on this network, by namespace: a namespace with a velocity command topic
  /// (`<ns>/cmd_vel`, Twist) or an arm trajectory topic next to its odometry or joint states. '' is a
  /// robot at the root (plain `/cmd_vel`). Ordered by name; empty when nothing looks like a robot.
  List<String> robotNamespaces() {
    final names = topicNames.toSet();
    final found = <String>{};
    for (final t in [...topicsOfType('geometry_msgs/Twist'), ...topicsOfType('geometry_msgs/TwistStamped'),
      ...topicsOfType('trajectory_msgs/JointTrajectory')]) {
      final slash = t.lastIndexOf('/');
      var ns = t.substring(0, slash);
      // e.g. /robot1/arm_controller/joint_trajectory: the robot is the first segment.
      if (!names.contains('$ns/odom') && !names.contains('$ns/joint_states')) {
        final first = t.indexOf('/', 1);
        ns = first > 0 ? t.substring(0, first) : '';
      }
      if (names.contains('$ns/odom') || names.contains('$ns/joint_states')) found.add(ns);
    }
    return found.toList()..sort();
  }

  /// This snapshot seen from one robot: its own topics, action servers and nodes (under [ns]) plus the
  /// shared ones that belong to no robot in [robots]. Everything that picks topics from the snapshot
  /// (driving, map, navigation, summary) then finds that robot's `/robot1/cmd_vel`, `/robot1/map`, …
  RobotCapabilities scoped(String ns, List<String> robots) {
    final others = [for (final r in robots) if (r != ns && r.isNotEmpty) '$r/'];
    bool mine(String name) => ns.isNotEmpty
        ? name.startsWith('$ns/') || !others.any(name.startsWith)
        : !others.any(name.startsWith);
    final list = (topics?['topics'] as List?)?.map((t) => '$t').toList() ?? const <String>[];
    final types = (topics?['types'] as List?)?.map((t) => '$t').toList() ?? const <String>[];
    final keep = [for (var i = 0; i < list.length && i < types.length; i++) if (mine(list[i])) i];
    return RobotCapabilities(
      connection: _connection,
      topics: topics == null ? null : {
        ...topics!,
        'topics': [for (final i in keep) list[i]],
        'types': [for (final i in keep) types[i]],
      },
      actionServers: [for (final a in actionServers) if (mine(a)) a],
      nodes: [for (final n in nodes) if (mine(n)) n],
      services: [for (final v in services) if (mine(v)) v],
      distro: distro,
      namespace: ns,
      urdfNames: urdfNames,
      sharesNetwork: robots.length > 1,
      discoveredAt: discoveredAt,
    );
  }
}

List<String> _topicsOfType(Map<String, dynamic>? topics, String type) => topicsOfType(topics, type);

/// The name in `<robot name="...">` of a URDF, or null when there is none or it says nothing ("robot").
String? urdfRobotName(String urdf) {
  final name = RegExp(r'<robot\s[^>]*?\bname\s*=\s*"([^"]+)"').firstMatch(urdf)?.group(1)?.trim();
  if (name == null || name.isEmpty || const {'robot', 'urdf', 'model'}.contains(name.toLowerCase())) return null;
  return name;
}
