import 'usage_stats.dart';
import 'onboarding/first_tip.dart';
import 'app_language.dart';
import 'relay_messages.dart';
import 'dart:async';
import 'app_theme.dart';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:material_ui/material_ui.dart';
import 'map_glance.dart';
import 'ros_connection.dart';
import 'cloud_session.dart' show CloudRosConnection;
import 'map_geometry.dart';
import 'navigation_goal.dart';
import 'map_topics.dart';
import 'places.dart';
import 'robot_capabilities.dart';
import 'topic_discovery.dart';
import 'widgets/throttled_rebuild.dart';
import 'controllers/navigation_controller.dart';
import 'ros_client.dart';
import 'package:flutter/foundation.dart' show compute;
import 'relocalize.dart';
import 'map3d.dart';
import 'dart:io' show Directory;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'controllers/drive_controller.dart';
import 'drive_command.dart';
import 'mapping.dart';
import 'costmap_layer.dart';
import 'nav_activity.dart';
import 'docking.dart';
import 'nav_tools.dart';
import 'patrol.dart';
import 'nav_activity_text.dart';
import 'robot_profile.dart';
import 'robot_log.dart';
import 'log_page.dart';

import 'map/dock_card.dart';
import 'map/map_dialogs.dart';
import 'map/map_painter.dart';
import 'map/patrol_card.dart';
import 'map/map_sheets.dart';
import 'map/mapping_panels.dart';
import 'map/nav_status_cards.dart';
import 'map/zone_sheet.dart';
import 'zones.dart';

export 'controllers/navigation_controller.dart' show NavMode;
export 'map/heading_dial.dart' show HeadingDial;
export 'map/nav_status_cards.dart' show NavState;
export 'map/map_painter.dart' show MapPainter, MapPalette, knownArea;


enum MapTool { goal, setPose, zone }

/// Full-screen map: pinch/drag to look around, tap (or press-and-drag for heading) to set a goal, live
/// progress and cancel through Nav2, planned path and LiDAR overlays, and AMCL initial pose.
class MapVisualizationPage extends StatefulWidget {
  final String ip;
  final String port;
  final RosConnection Function(String, String) connectionFactory;

  /// The session's shared discovery (see [RobotSession.capabilities]); without it the page
  /// discovers on its own connection.
  final Future<RobotCapabilities> Function()? capabilities;

  /// The session's zones (drawn here, sent to the robot's Nav2 filters by the session), and which kinds
  /// the robot's filters take. Null without a session: no zones.
  final ZoneBook? zones;
  final bool Function(ZoneKind kind)? zoneSupport;

  /// The session's navigation controller, shared with the AI agent: a goal keeps running (and stays
  /// visible when the page reopens) after the page closes. Without it the page makes its own.
  final NavigationController? nav;

  /// The session's saved places (shared with the AI assistant); without it the page keeps its own.
  final PlaceBook? places;

  /// Which robot on the connection (`/robot1`), '' for a robot at the root. Topic choices are saved per robot.
  final String namespace;

  /// Where this robot's choices are saved (RobotSession.storeAddress); its address when not given.
  final String? storeAddress;
  String get savedAs => storeAddress ?? '$ip:$port$namespace';

  /// Opens in "Make a map": the map grows as the robot drives (SLAM on the robot); a stick to drive, the
  /// area mapped so far, and saving. No Set pose (the mapper knows where the robot is). The page switches
  /// between this and navigating itself, and opens in it when the robot runs a mapping program.
  final bool mapping;
  final bool initial3d;
  final RobotLog? robotLog;

  /// Drives the robot with the stick in [mapping] mode (the session's controller), after [prepare].
  final DriveController? drive;
  final Future<void> Function()? prepare;

  /// Where maps are kept on the phone (default: the app's documents folder, `maps/`).
  final Future<Directory> Function()? mapFolder;

  const MapVisualizationPage({required this.ip, required this.port, super.key,
    this.connectionFactory = RosConnection.new, this.capabilities, this.zones, this.zoneSupport, this.nav, this.places, this.namespace = '', this.storeAddress,
    this.mapping = false, this.drive, this.prepare, this.mapFolder, this.initial3d = false, this.robotLog});

  @override
  State<MapVisualizationPage> createState() => MapPageState();
}

class MapPageState extends State<MapVisualizationPage> with ThrottledRebuild {
  /// Robot pose, TF, scan and plan updates redraw the map at most this often (~20 fps).
  @override
  Duration get rebuildInterval => const Duration(milliseconds: 50);

  static const cellPx = 4.0; // map pixels per grid cell inside the zoomable canvas

  RosConnection? connection;
  bool get limitedRemote => connection is CloudRosConnection;
  String? errorMessage;
  RosVersion? rosVersion; // null until detected; goals are blocked until then
  RosClient? _ros;
  /// Sends and follows goals; this page shows its state and adds the preview step before Go.
  NavigationController? nav;
  NavMode get navMode => nav?.mode ?? NavMode.goalPose;

  // occupancy grid
  List<int> mapData = [];
  int mapWidth = 0, mapHeight = 0;
  double resolution = 0.05;
  Pose2D origin = Pose2D.identity;
  String mapFrame = 'map';
  ui.Image? mapImage;
  int _mapImageGeneration = 0;
  Rect knownCells = Rect.zero;

  // robot
  final tf = TfTree();
  Pose2D? odomPose; // base in the odom frame, from /odom
  String odomFrame = 'odom', baseFrame = '';

  // overlays
  String? planTopic, scanTopic;
  String mapTopic = '/map', odomTopic = '/odom';
  String tfTopic = '/tf', tfStaticTopic = '/tf_static';
  String _initialPoseTopic = initialPoseTopic;
  String? _moveBaseAction; // a move_base action server found by discovery (ROS 1)
  Map<MapSlot, String?> automaticTopics = {};

  /// Discovery finished (so "no map topic" means the robot really has none).
  bool _discovered = false;

  /// A map topic is set but nothing arrived for a while.
  bool mapSlow = false;
  Timer? _mapSlowTimer;
  Map<MapSlot, String> topicOverrides = {};
  Map<String, dynamic>? _topicsInfo;
  List<String> _actionNames = [];
  Set<String> _subscribed = {};
  final Map<String, String> _advertised = {};
  bool showPath = true, showScan = true;

  /// Nav2's costmaps over the map (Layers menu): off until asked for, because they arrive as a grid every
  /// second or so. The topic is the robot's own, found by name among its OccupancyGrid topics.
  final costmapTopics = <CostmapKind, String?>{};
  final showCostmap = <CostmapKind, bool>{CostmapKind.local: false, CostmapKind.global: false};
  final _costmaps = <CostmapKind, Costmap?>{};
  final _costmapImages = <CostmapKind, ui.Image?>{};
  final _costmapTooLarge = <CostmapKind>{};
  List<math.Point<double>> path = [];
  List<math.Point<double>> scanPoints = [];

  // goal / navigation
  MapTool tool = MapTool.goal;
  Pose2D? goal;
  NavState navState = NavState.idle;
  double? get distanceRemaining => nav?.distanceRemaining;
  double? get etaSeconds => nav?.etaSeconds;
  double? get _startDistance => nav?.startDistance; // for the progress bar
  int get recoveries => nav?.recoveries ?? 0;
  NavActivity? get navActivity => nav?.activity;
  String? get resultDetail => nav?.detail;
  Offset? _dragAnchor; // long-press start (canvas coordinates)
  double? _dragYaw;

  // view
  final viewer = TransformationController();
  Size _viewport = Size.zero;
  bool _fitted = false;
  final GlobalKey _canvasKey = GlobalKey();

  /// Named destinations for this robot.
  late final PlaceBook placeBook = widget.places ?? PlaceBook('${widget.ip}:${widget.port}');

  @override
  void initState() {
    super.initState();
    UsageStats.instance.count('screen_map');
    placeBook.addListener(_onPlaces);
    if (!placeBook.loaded) placeBook.load();
    widget.zones?.addListener(_onZones);
    connect();
  }

  void _onZones() { if (mounted) setState(() {}); }

  void _onPlaces() {
    if (mounted) setState(() {});
  }

  /// Names the previewed goal and keeps it as a place.
  Future<void> savePlace(Pose2D at) async {
    final name = await showDialog<String>(context: context, builder: (_) => const PlaceNameDialog());
    if (name == null || name.trim().isEmpty || !mounted) return;
    await placeBook.save(Place(name.trim(), at.x, at.y, yaw: at.yaw, frame: mapFrame));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(context.strings.placeSaved(name.trim()))));
  }

  /// The map file last saved on the robot from here: what a floor made now would load.
  String? _savedOnRobot;
  Future<String?>? _loader;
  bool switchingFloor = false;

  /// A round through several saved places (Nav2 FollowWaypoints), when the robot has that action.
  PatrolController? patrol;

  /// Driving to the charger and off it (Nav2 docking server), when the robot has one.
  DockController? dock;

  String get _dockIdKey => 'dock_id:${widget.ip}:${widget.port}${widget.namespace}';

  /// Asks for the dock's name in the robot's dock database (remembered), then docks.
  Future<void> _openDock() async {
    String remembered = '';
    try {
      remembered = (await SharedPreferences.getInstance()).getString(_dockIdKey) ?? '';
    } catch (_) {}
    if (!mounted) return;
    final name = await showDialog<String>(context: context,
      builder: (_) => DockNameDialog(initial: dock?.dockId ?? remembered));
    if (name == null || name.isEmpty || !mounted) return;
    try {
      await (await SharedPreferences.getInstance()).setString(_dockIdKey, name);
    } catch (_) {}
    nav?.cancel();
    patrol?.cancel();
    setState(() { goal = null; navState = NavState.idle; });
    try {
      unawaited(dock!.dockAt(name));
    } catch (e) {
      if (mounted) setState(() => errorMessage = context.strings.sendGoalFailed('$e'));
    }
  }

  void _undock() {
    nav?.cancel();
    patrol?.cancel();
    setState(() { goal = null; navState = NavState.idle; });
    try {
      unawaited(dock!.undock());
    } catch (e) {
      setState(() => errorMessage = context.strings.sendGoalFailed('$e'));
    }
  }

  /// Patrols the places the person picks (see [pickPatrol]).
  Future<void> _openPatrolSetup() async {
    final picked = await pickPatrol(context, [for (final p in placeBook.usable) if (p.frame == mapFrame) p]);
    if (picked == null || !mounted) return;
    final (:stops, :loop) = picked;
    nav?.cancel(); // one thing at a time: a single trip and a round would pull the robot two ways
    setState(() { goal = null; navState = NavState.idle; });
    try {
      unawaited(patrol!.start(stops, frame: mapFrame, loop: loop));
    } catch (e) {
      setState(() => errorMessage = context.strings.sendGoalFailed('$e'));
    }
  }

  /// What Nav2 offers to un-stick the robot (clear the costmaps), looked up once the robot is connected.
  NavTools navTools = NavTools.none;
  bool clearingCostmaps = false;

  /// The robot's services from the discovery snapshot (asked again only if it has none).
  List<String> _services = const [];
  Future<List<String>> _robotServices(RosConnection client) async =>
      _services.isNotEmpty ? _services : _services = await robotServices(client);

  Future<void> _findNavTools(RosConnection client) async {
    final found = navToolsIn(await _robotServices(client), namespace: widget.namespace);
    if (mounted) setState(() => navTools = found);
  }

  /// Clears what the costmaps remember, so Nav2 plans again on what the robot sees now.
  Future<void> clearCostmapsNow() async {
    final ros = _ros ??= RosClient(connection!);
    final s = context.strings;
    setState(() => clearingCostmaps = true);
    String message;
    try {
      await clearCostmaps(ros, navTools);
      message = s.costmapsCleared;
    } catch (_) {
      message = s.costmapsClearFailed;
    }
    if (!mounted) return;
    setState(() => clearingCostmaps = false);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _clearCostmapsButton() => TextButton.icon(
    key: const Key('nav-clear-costmaps'),
    icon: clearingCostmaps
        ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
        : const Icon(Icons.cleaning_services_outlined, size: 18),
    label: Text(context.strings.clearObstacleMemory),
    onPressed: clearingCostmaps ? null : clearCostmapsNow);

  /// The robot's map loader (Nav2 map_server), looked up once.
  Future<String?> get mapLoader => _loader ??= () async {
    final client = connection;
    if (client == null) return null;
    return loadMapService(await _robotServices(client), namespace: widget.namespace);
  }();

  /// Names the map shown now as a floor of the building, with the map file that loads it.
  Future<void> _nameFloor() async {
    final key = placeBook.currentMap;
    final now = key == null ? null : placeBook.floors[key];
    final result = await showDialog<(String, String)>(context: context,
        builder: (_) => FloorNameDialog(now?.name ?? '', now?.mapFile ?? _savedOnRobot ?? ''));
    if (result == null) return;
    await placeBook.nameFloor(result.$1, mapFile: result.$2);
  }

  /// The building's floors: name this one, or load another floor's map on the robot.
  Future<void> showFloors() async {
    final loader = await mapLoader;
    if (!mounted) return;
    final target = await pickFloor(context, placeBook, canLoad: loader != null, busy: navState == NavState.active,
        switching: switchingFloor, onNameFloor: _nameFloor);
    if (target != null && loader != null && mounted) await switchFloor(target, loader);
  }

  /// Loads another floor's map on the robot, then asks where the robot is on it.
  Future<void> switchFloor(String key, String loader) async {
    final floor = placeBook.floors[key];
    final file = floor?.mapFile;
    if (floor == null || file == null || navState == NavState.active || switchingFloor) return;
    setState(() { switchingFloor = true; errorMessage = null; });
    try {
      await loadMapOnRobot(_ros ??= RosClient(connection!), loader, file);
      // The new map comes on the map topic; it is recognised as that floor.
      for (var i = 0; i < 50 && mounted && placeBook.currentMap != key; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
    } catch (e) {
      if (mounted) setState(() => errorMessage = e is StateError ? e.message : context.strings.loadFloorError(floor.name, '$e'));
      return;
    } finally {
      if (mounted) setState(() => switchingFloor = false);
    }
    if (!mounted) return;
    if (placeBook.currentMap != key) {
      setState(() => errorMessage = context.strings.floorNotArrived(floor.name));
    }
    await _whereNow(floor.name);
  }

  /// After a floor change localization does not know where the robot is: a saved place, or the map.
  Future<void> _whereNow(String floor) async {
    final places = [for (final p in placeBook.usable) if (p.frame == mapFrame) p];
    final chosen = await askWhereNow(context, floor, places, canSearch: scanTopic != null);
    if (!mounted) return;
    switch (chosen) {
      case AtPlace(:final place):
        _setInitialPose(place.pose);
      case OnMap(:final search):
        setState(() { tool = MapTool.setPose; pendingPose = robotPose; guess = null; searchProblem = null; });
        // Where the robot was on the old floor says nothing about this one: search the whole map.
        if (search) await findPosition(anywhere: true);
      case null:
    }
  }

  Future<void> showPlaces() async {
    final chosen = await pickPlace(context, placeBook, onFloors: showFloors);
    if (chosen == null || !mounted) return;
    _place(chosen.pose);
  }

  /// Robot pose in the map frame: the full TF chain if available, else odometry composed with map->odom.
  Pose2D? get robotPose {
    // The odometry message names the base frame; without usable odometry try the usual names.
    for (final base in [if (baseFrame.isNotEmpty) baseFrame, 'base_footprint', 'base_link']) {
      if (!tf.has(base)) continue;
      final viaTf = tf.lookup(mapFrame, base);
      if (viaTf != null) return viaTf;
    }
    final odom = odomPose;
    if (odom == null) return null;
    if (TfTree.clean(odomFrame) == TfTree.clean(mapFrame)) return odom;
    final mapToOdom = tf.lookup(mapFrame, odomFrame);
    return mapToOdom?.compose(odom);
  }

  Future<void> connect() async {
    try {
      final client = widget.connectionFactory(widget.ip, widget.port);
      connection = client;
      final controller = nav = widget.nav ?? NavigationController(_ros = RosClient(client));
      controller.addListener(_onNav);
      patrol = PatrolController(_ros ??= RosClient(client))..addListener(() { if (mounted) setState(() {}); });
      dock = DockController(_ros!)..addListener(() { if (mounted) setState(() {}); });
      if (controller.status != NavStatus.idle) {
        goal = controller.goal; // a goal sent earlier (by this page or the agent) is still shown
        _onNav();
      }
      client.messages.listen(_onMessage, onDone: () {
        if (mounted) setState(() => errorMessage = client.lastError ?? context.strings.robotDisconnectedShort);
      });
      await client.ready;
      if (!mounted) return;
      final caps = await (widget.capabilities?.call() ?? RobotCapabilities.discover(client));
      _nodes = caps.nodes;
      _services = caps.services;
      unawaited(_findNavTools(client));
      // A robot running SLAM is making its map: open there (only with a stick to drive it).
      if (!limitedRemote && (mapping || (widget.drive != null && mapperIn(caps.nodes) != null))) {
        mapping = true;
        _startMapping(client, caps.nodes);
      }
      final topics = caps.topics;
      final actions = caps.actionServers;
      if (!mounted || client.isClosed) return;
      final version = caps.rosVersion;
      final names = (topics?['topics'] as List?)?.map((t) => '$t').toList() ?? const <String>[];
      final types = (topics?['types'] as List?)?.map((t) => '$t'.replaceFirst('/msg/', '/')).toList() ?? const <String>[];
      // Pick by type, preferring conventional names, and skip topics nobody publishes (or listens) on.
      Future<String?> pick(String type, String name, {TopicRole role = TopicRole.read}) =>
          caps.pick(type, name, role: role);
      final namesToTypes = {for (var i = 0; i < names.length && i < types.length; i++) names[i]: types[i]};
      for (final k in CostmapKind.values) {
        costmapTopics[k] = costmapTopicIn(namesToTypes, k, namespace: widget.namespace);
      }
      final auto = <MapSlot, String?>{
        MapSlot.map: await pick('nav_msgs/OccupancyGrid', 'map'),
        MapSlot.odom: await pick('nav_msgs/Odometry', 'odom'),
        MapSlot.tf: await pick('tf2_msgs/TFMessage', 'tf'),
        MapSlot.tfStatic: rankByName(topicsOfType(topics, 'tf2_msgs/TFMessage'), 'tf_static')
            .where((t) => t.endsWith('tf_static')).firstOrNull,
        MapSlot.scan: await pick('sensor_msgs/LaserScan', 'scan'),
        MapSlot.plan: await pick('nav_msgs/Path', 'plan') ??
            [for (var i = 0; i < names.length && i < types.length; i++)
              if (types[i] == 'nav_msgs/Path' && names[i].toLowerCase().contains('plan') && !names[i].contains('local'))
                names[i]].firstOrNull,
        MapSlot.navAction: version == RosVersion.ros1 ? null
            : actions.where((a) => a == navigateToPoseAction || a.endsWith('/navigate_to_pose')).firstOrNull,
        // Only a topic called goal_pose; another PoseStamped listener is not a navigation goal
        // (MAVROS's position setpoint would fly a drone there).
        MapSlot.goal: switch (await pick('geometry_msgs/PoseStamped', 'goal_pose', role: TopicRole.write)) {
          final t? when t.endsWith('/goal_pose') => t,
          _ => null,
        },
        MapSlot.initialPose: await pick('geometry_msgs/PoseWithCovarianceStamped', 'initialpose', role: TopicRole.write),
      };
      final moveBase = actions.where((name) => name == '/move_base' || name.endsWith('/move_base')).firstOrNull;
      _moveBaseAction = moveBase;
      final overrides = await MapTopicStore.loadAt(widget.savedAs);
      if (!mounted || client.isClosed) return;
      _topicsInfo = topics;
      _actionNames = actions;
      patrol?.configure(actions, namespace: widget.namespace);
      dock?.configure(actions, namespace: widget.namespace);
      automaticTopics = auto;
      topicOverrides = overrides;
      _discovered = true;
      rosVersion = version;
      _applyTopics();
    } catch (e) {
      if (mounted) setState(() => errorMessage = context.strings.connectionFailed('$e'));
    }
  }

  /// The topic in use for [slot]: the manual override, else what discovery found.
  String? topicFor(MapSlot slot) => topicOverrides[slot] ?? automaticTopics[slot];

  /// Brings subscriptions and advertisements in line with the current topic choice, so a change in the
  /// topic settings takes effect without reconnecting.
  void _applyTopics() {
    _watchMapArrival();
    final client = connection, version = rosVersion;
    if (client == null || client.isClosed || version == null) return;
    final oldMap = mapTopic, oldOdom = odomTopic, oldScan = scanTopic, oldPlan = planTopic;
    final ns = widget.namespace;
    mapTopic = topicFor(MapSlot.map) ?? '$ns/map';
    odomTopic = topicFor(MapSlot.odom) ?? '$ns/odom';
    tfTopic = topicFor(MapSlot.tf) ?? '$ns/tf';
    tfStaticTopic = topicFor(MapSlot.tfStatic) ?? '$ns/tf_static';
    scanTopic = topicFor(MapSlot.scan);
    planTopic = topicFor(MapSlot.plan);
    _initialPoseTopic = topicFor(MapSlot.initialPose) ?? '$ns$initialPoseTopic';
    nav?.configure(version: version, navigateAction: topicFor(MapSlot.navAction),
        goalTopic: topicFor(MapSlot.goal), moveBaseAction: _moveBaseAction);

    // Subscriptions: no throttle on TF (it mixes fast odom->base with slower map->odom from AMCL).
    final wantSubs = <String, int?>{
      mapTopic: 500, odomTopic: 100, tfTopic: null, tfStaticTopic: null,
      ?scanTopic: 200,
      ?planTopic: 500,
      for (final k in CostmapKind.values)
        if (showCostmap[k] == true && costmapTopics[k] != null) costmapTopics[k]!: 1000,
    };
    for (final t in _subscribed.difference(wantSubs.keys.toSet())) {
      try { client.send({'op': 'unsubscribe', 'topic': t}); } catch (_) {}
    }
    for (final e in wantSubs.entries) {
      if (_subscribed.contains(e.key)) continue;
      client.send({'op': 'subscribe', 'topic': e.key, if (e.value != null) 'throttle_rate': e.value});
    }
    _subscribed = wantSubs.keys.toSet();

    // Goal and cancel topics belong to the navigation controller.
    final wantAds = <String, String>{
      if (!limitedRemote) _initialPoseTopic: initialPoseType(version),
    };
    for (final t in _advertised.keys.where((t) => wantAds[t] != _advertised[t]).toList()) {
      try { client.send({'op': 'unadvertise', 'topic': t}); } catch (_) {}
      _advertised.remove(t);
    }
    for (final e in wantAds.entries) {
      if (_advertised.containsKey(e.key)) continue;
      client.send({'op': 'advertise', 'topic': e.key, 'type': e.value});
      _advertised[e.key] = e.value;
    }

    setState(() {
      if (oldMap != mapTopic) { mapData = []; mapWidth = 0; mapHeight = 0; _fitted = false; }
      if (oldOdom != odomTopic) { odomPose = null; baseFrame = ''; }
      if (oldScan != scanTopic) scanPoints = [];
      if (oldPlan != planTopic) path = [];
    });
  }

  Future<void> openTopicSettings() async {
    if (rosVersion == null) return;
    final result = await showMapTopicSheet(context, overrides: topicOverrides, automatic: automaticTopics,
        topics: _topicsInfo, actions: _actionNames);
    if (result == null || !mounted) return;
    if (navState == NavState.active) cancelGoal();
    topicOverrides = result;
    _applyTopics();
    try {
      await MapTopicStore.saveAt(widget.savedAs, result);
    } catch (e) {
      if (mounted) setState(() => errorMessage = context.strings.topicSaveFailed('$e'));
    }
  }

  void _onMessage(Map<String, dynamic> event) {
    if (!mounted) return;
    try {
      final op = event['op'];
      if (op == 'action_feedback' || op == 'action_result') return; // followed by the navigation controller
      final refused = statusErrorIn(event, context.strings);
      if (refused != null) throw StateError(refused);
      final msg = event['msg'];
      if (msg is! Map) return;
      final topic = event['topic'];
      if (topic == mapTopic) {
        _onMap(msg);
      } else if (costmapTopics.containsValue(topic)) {
        _onCostmap(costmapTopics.entries.firstWhere((e) => e.value == topic).key, msg);
      } else if (topic == odomTopic) {
        final p = msg['pose']['pose'];
        odomPose = Pose2D((p['position']['x'] as num).toDouble(), (p['position']['y'] as num).toDouble(),
            p['orientation'] is Map ? yawOf(p['orientation'] as Map) : 0);
        odomFrame = TfTree.clean(msg['header']['frame_id'] as String);
        baseFrame = TfTree.clean('${msg['child_frame_id'] ?? ''}');
        rebuildSoon();
        nav?.updateRobotPose(robotPose);
      } else if (topic == tfTopic || topic == tfStaticTopic) {
        var changed = false;
        for (final t in msg['transforms'] as List) {
          changed = tf.add(t as Map) || changed;
        }
        if (changed) rebuildSoon();
      } else if (topic == planTopic) {
        final frame = TfTree.clean('${msg['header']?['frame_id'] ?? mapFrame}');
        final toMap = frame == mapFrame ? Pose2D.identity : tf.lookup(mapFrame, frame);
        if (toMap == null) return;
        path = [
          for (final p in msg['poses'] as List)
            toMap.apply((p['pose']['position']['x'] as num).toDouble(), (p['pose']['position']['y'] as num).toDouble()),
        ];
        rebuildSoon();
      } else if (topic == scanTopic) {
        final sensor = tf.lookup(mapFrame, msg['header']['frame_id'] as String);
        if (sensor == null) return;
        final min = (msg['angle_min'] as num).toDouble(), inc = (msg['angle_increment'] as num).toDouble();
        final rMin = (msg['range_min'] as num).toDouble(), rMax = (msg['range_max'] as num).toDouble();
        final ranges = msg['ranges'] as List;
        final points = <math.Point<double>>[];
        for (var i = 0; i < ranges.length; i++) {
          final r = ranges[i];
          if (r is! num || !r.isFinite || r < rMin || r > rMax) continue; // null/inf from rosbridge = no return
          final a = min + i * inc;
          points.add(sensor.apply(r * math.cos(a), r * math.sin(a)));
        }
        scanPoints = points;
        final r = robotPose;
        if (r != null) {
          final c = math.cos(-r.yaw), s = math.sin(-r.yaw);
          scanLocal = [
            for (final p in points) math.Point((p.x - r.x) * c - (p.y - r.y) * s, (p.x - r.x) * s + (p.y - r.y) * c),
          ];
        }
        rebuildSoon();
      }
    } catch (e) {
      if (mounted) setState(() => errorMessage = context.strings.mapDataError('$e'));
    }
  }

  void _onCostmap(CostmapKind kind, Map msg) {
    if (showCostmap[kind] != true) return;
    final costmap = Costmap.fromMessage(msg);
    if (costmap == null) {
      // Too large to draw (a big global costmap arrives as JSON every second): stop asking for it.
      final cells = ((msg['info'] as Map?)?['width'] as int? ?? 0) * ((msg['info'] as Map?)?['height'] as int? ?? 0);
      if (cells > Costmap.maxCells) {
        _costmapTooLarge.add(kind);
        showCostmap[kind] = false;
        _applyTopics();
      }
      return;
    }
    _costmaps[kind] = costmap;
    ui.decodeImageFromPixels(costmap.rgba(), costmap.width, costmap.height, ui.PixelFormat.rgba8888, (image) {
      if (!mounted || _costmaps[kind] != costmap) { image.dispose(); return; }
      final previous = _costmapImages[kind];
      setState(() => _costmapImages[kind] = image);
      WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
    });
  }

  /// The costmaps ready to draw, each placed in the map frame by the current TF.
  List<CostmapOverlay> _costmapOverlays() {
    final out = <CostmapOverlay>[];
    for (final kind in [CostmapKind.global, CostmapKind.local]) { // local on top
      final map = _costmaps[kind], image = _costmapImages[kind];
      if (showCostmap[kind] != true || map == null || image == null) continue;
      final frame = TfTree.clean(map.frame);
      final toMap = frame.isEmpty || frame == mapFrame ? Pose2D.identity : tf.lookup(mapFrame, frame);
      if (toMap == null) continue;
      out.add(CostmapOverlay(image: image, width: map.width, height: map.height, resolution: map.resolution,
          origin: map.origin, toMap: toMap));
    }
    return out;
  }

  void _toggleCostmap(CostmapKind kind) {
    final on = !(showCostmap[kind] ?? false);
    setState(() {
      showCostmap[kind] = on;
      if (!on) {
        _costmaps[kind] = null;
        _costmapImages.remove(kind)?.dispose();
      }
    });
    _applyTopics();
  }

  void _onMap(Map msg) {
    final info = msg['info'] as Map;
    final width = info['width'] as int, height = info['height'] as int;
    final cells = List<int>.from(msg['data'] as List);
    final scale = (info['resolution'] as num).toDouble();
    if (width <= 0 || height <= 0 || scale <= 0 || !scale.isFinite || cells.length != width * height) {
      throw const FormatException('Invalid occupancy grid');
    }
    final o = info['origin'];
    _renderMapImage(cells, width, height);
    final sizeChanged = width != mapWidth || height != mapHeight;
    setState(() {
      mapWidth = width; mapHeight = height; mapData = cells; resolution = scale;
      origin = Pose2D((o['position']['x'] as num).toDouble(), (o['position']['y'] as num).toDouble(),
          yawOf(o['orientation'] as Map));
      mapFrame = TfTree.clean(msg['header']['frame_id'] as String);
      knownCells = knownArea(cells, width, height, scale);
      if (sizeChanged) _fitted = false;
    });
    placeBook.observeMap(mapping ? null : PlaceBook.mapKey(frame: mapFrame, width: width, height: height,
        resolution: scale, originX: origin.x, originY: origin.y));
    WidgetsBinding.instance.addPostFrameCallback((_) { if (!_fitted) fitToMap(); });
  }

  /// Colours the grid was last rasterised with; a light/dark switch re-rasterises it.
  MapPalette _palette = MapPalette.light;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final palette = MapPalette.of(context);
    if (palette != _palette) {
      _palette = palette;
      if (mapData.isNotEmpty) _renderMapImage(mapData, mapWidth, mapHeight);
    }
  }

  /// Rasterises the occupancy grid once per /map message; painting then blits one image.
  void _renderMapImage(List<int> cells, int width, int height) {
    final generation = ++_mapImageGeneration;
    final pixels = Uint8List(width * height * 4);
    final lut = _palette.rgbaTable();
    for (var row = 0; row < height; row++) {
      final screenRow = height - 1 - row; // ROS row 0 is the bottom of the map
      var i = screenRow * width * 4;
      var cell = row * width;
      for (var col = 0; col < width; col++, cell++, i += 4) {
        final v = cells[cell];
        // Occupancy is -1 (unknown) or 0..100; anything else shares the "uncertain" colour.
        final k = (v < -1 || v > 100 ? 50 : v + 1) * 4;
        pixels[i] = lut[k];
        pixels[i + 1] = lut[k + 1];
        pixels[i + 2] = lut[k + 2];
        pixels[i + 3] = lut[k + 3];
      }
    }
    ui.decodeImageFromPixels(pixels, width, height, ui.PixelFormat.rgba8888, (image) {
      if (!mounted || generation != _mapImageGeneration) { image.dispose(); return; }
      final previous = mapImage;
      setState(() => mapImage = image);
      WidgetsBinding.instance.addPostFrameCallback((_) => previous?.dispose());
    });
  }

  // ---- view -----------------------------------------------------------------------------

  Size get canvasSize => Size(mapWidth * cellPx, mapHeight * cellPx);

  Offset toCanvas(double x, double y) {
    final p = worldToScreen(x, y, canvasSize.width, canvasSize.height, mapWidth, mapHeight, resolution,
        origin.x, origin.y, origin.yaw);
    return Offset(p.x, p.y);
  }

  math.Point<double> toWorld(Offset canvas) => screenToWorld(canvas.dx, canvas.dy, canvasSize.width,
      canvasSize.height, mapWidth, mapHeight, resolution, origin.x, origin.y, origin.yaw);

  /// Frames the explored area (or the whole map) in the viewport.
  void fitToMap() {
    if (mapWidth == 0 || _viewport.isEmpty) return;
    final r = Rect.fromLTWH(knownCells.left * cellPx, (mapHeight - knownCells.bottom) * cellPx,
        knownCells.width * cellPx, knownCells.height * cellPx);
    _frame(r.center, math.min(_viewport.width / r.width, _viewport.height / r.height) * 0.92);
    _fitted = true;
  }

  void centerOnRobot() {
    final robot = robotPose;
    if (robot == null) return;
    _frame(toCanvas(robot.x, robot.y), viewer.value.getMaxScaleOnAxis());
  }

  void _frame(Offset canvasPoint, double scale) {
    final s = scale.clamp(0.05, 20.0);
    viewer.value = Matrix4.identity()
      ..translateByDouble(_viewport.width / 2 - canvasPoint.dx * s, _viewport.height / 2 - canvasPoint.dy * s, 0, 1)
      ..scaleByDouble(s, s, 1, 1);
  }

  // ---- goals ----------------------------------------------------------------------------

  void _onTap(Offset canvas) {
    final w = toWorld(canvas);
    _selectWorld(Offset(w.x, w.y));
  }

  /// Drawing a zone: its kind and speed, and the first corner once tapped.
  (ZoneKind, int)? _drawing;
  math.Point<double>? _zoneCorner;

  Future<void> showZones() async {
    final book = widget.zones;
    if (book == null) return;
    final picked = await showZoneSheet(context, book, supports: widget.zoneSupport ?? (_) => false);
    if (picked == null || !mounted) return;
    setState(() { _drawing = picked; _zoneCorner = null; tool = MapTool.zone; goal = null; navState = NavState.idle; });
  }

  void _endZone() => setState(() { _drawing = null; _zoneCorner = null; tool = MapTool.goal; });

  void _selectWorld(Offset w) {
    final drawing = _drawing;
    if (tool == MapTool.zone && drawing != null) {
      final first = _zoneCorner;
      if (first == null) {
        setState(() => _zoneCorner = math.Point(w.dx, w.dy));
        return;
      }
      final (kind, percent) = drawing;
      final zone = Zone(kind, first.x, first.y, w.dx, w.dy, percent: percent);
      _endZone();
      // A sliver from a double tap is not a zone.
      if ((zone.right - zone.left) >= 0.1 && (zone.top - zone.bottom) >= 0.1) unawaited(widget.zones?.add(zone));
      return;
    }
    final robot = robotPose;
    if (tool == MapTool.setPose) {
      // Where the robot really is; it keeps the heading it believes it has until the person turns it.
      setState(() => pendingPose = Pose2D(w.dx, w.dy, pendingPose?.yaw ?? robot?.yaw ?? 0));
      return;
    }
    // Without a drawn heading, face the direction of travel.
    final yaw = robot == null ? 0.0 : math.atan2(w.dy - robot.y, w.dx - robot.x);
    _place(Pose2D(w.dx, w.dy, yaw));
  }

  /// Both views select the same map-frame destination and require an explicit Go.
  late bool view3d = widget.initial3d;
  final _map3dKey = GlobalKey<Map3DViewState>();

  /// The robot position being chosen in Set pose mode, sent only when confirmed.
  Pose2D? pendingPose;

  // ---- making a map ----------------------------------------------------------------------

  /// "Make a map" mode (see [MapVisualizationPage.mapping]).
  late bool mapping = widget.mapping;
  List<String> _nodes = const [];

  /// A finished trip's card ("Arrived") belongs to the screen it ended on: changing tab dismisses it.
  void _dismissFinishedTrip() {
    if (navState != NavState.succeeded && navState != NavState.canceled && navState != NavState.failed) return;
    nav?.reset();
    navState = NavState.idle;
    goal = null;
  }

  /// Switches between navigating and making a map.
  void setMapping(bool on) {
    if (on == mapping) return;
    setState(() {
      _dismissFinishedTrip();
      mapping = on;
      tool = MapTool.goal;
      pendingPose = null;
      guess = null;
      searchProblem = null;
    });
    final client = connection;
    if (on) {
      if (client != null && !client.isClosed) _startMapping(client, _nodes);
    } else {
      _releaseStick();
    }
  }

  void _releaseStick() {
    final drive = widget.drive;
    _stick = Offset.zero;
    if (drive != null && drive.manualInput == _stickCommand) {
      drive.manualInput = () => DriveCommand.stop;
      drive.stop();
    }
  }

  /// What the robot runs for mapping (null while checking).
  MappingSetup? mappingSetup;
  bool savingMap = false;
  String? mapSaveNote;
  bool mapSaveFailed = false;
  Offset _stick = Offset.zero;

  Future<void> _startMapping(RosConnection client, List<String> nodes) async {
    final setup = await detectMapping(client, nodes, namespace: widget.namespace);
    if (!mounted || !mapping) return;
    setState(() => mappingSetup = setup);
    final drive = widget.drive;
    if (drive == null) return;
    try {
      await widget.prepare?.call();
    } catch (_) {}
    if (!mounted || !mapping) return;
    drive.manualInput = _stickCommand;
    setState(() {});
  }

  Future<void> recheckMapping() async {
    final client = connection;
    if (client == null || client.isClosed) return;
    setState(() => mappingSetup = null);
    final caps = await RobotCapabilities.discover(client);
    _nodes = caps.nodes;
    if (mounted) await _startMapping(client, caps.nodes);
  }

  /// The stick drives at the Normal preset (Slow is too slow for SLAM to take new scans: it adds one
  /// only after ~0.5 m or ~30°), through the session's drive controller.
  DriveCommand _stickCommand() {
    final profile = widget.drive?.profile;
    if (profile == null || _stick == Offset.zero) return DriveCommand.stop;
    return commandFor(profile, SpeedPreset.normal, StickInput(leftY: _stick.dy, rightX: _stick.dx));
  }

  bool get _canDrive {
    final p = widget.drive?.profile;
    return p != null && p.hasBase && p.drive != DriveType.aerial;
  }

  Future<void> saveMap() async {
    if (savingMap || mapData.isEmpty) return;
    final setup = mappingSetup;
    final name = await showDialog<String>(context: context,
        builder: (_) => SaveMapDialog(onRobot: setup?.canSaveOnRobot == true));
    if (name == null || !mounted) return;
    setState(() { savingMap = true; mapSaveNote = null; mapSaveFailed = false; });
    final done = <String>[], problems = <String>[];
    if (setup != null && setup.canSaveOnRobot) {
      try {
        await saveMapOnRobot(_ros ??= RosClient(connection!), setup, name, mapTopic: mapTopic);
        done.add('on the robot');
        _savedOnRobot = '$name.yaml';
      } catch (e) {
        problems.add(e is StateError ? e.message : 'Robot: $e');
      }
    }
    try {
      final base = await (widget.mapFolder?.call() ??
          getApplicationDocumentsDirectory().then((d) => Directory('${d.path}/maps')));
      await saveMapOnPhone(base, name, mapData, mapWidth, mapHeight, resolution, origin);
      done.add('on this phone');
    } catch (e) {
      if (mounted) problems.add(context.strings.phoneCopyFailed('$e'));
    }
    if (!mounted) return;
    setState(() {
      savingMap = false;
      mapSaveFailed = done.isEmpty;
      mapSaveNote = [
        if (done.isNotEmpty) done.length == 2 ? context.strings.mapSavedBoth(name)
            : done.single == 'on the robot' ? context.strings.mapSavedOnRobot(name) : context.strings.mapSavedOnPhone(name),
        ...problems,
      ].join(' ');
    });
  }

  /// The latest laser scan in the robot's base frame (for matching it against the map anywhere).
  List<math.Point<double>> scanLocal = [];

  /// "Find automatically": searching, and what it found (shown while [pendingPose] is still that spot).
  bool searching = false;
  PoseGuess? guess;
  String? searchProblem;

  /// The laser drawn as if the robot stood at [pendingPose], so the person sees whether it fits.
  List<math.Point<double>> get previewScan {
    final p = pendingPose;
    if (p == null || tool != MapTool.setPose) return const [];
    return [for (final q in scanLocal) p.apply(q.x, q.y)];
  }

  /// How much of the laser lies on the map's walls if the robot stood at [pendingPose].
  double? get previewMatch => scanMatch(previewScan, mapData, mapWidth, mapHeight, resolution, origin);

  /// Matches the current laser scan against the whole map (on the phone; the robot does not move) and
  /// puts the best spot into the Set pose preview, for the person to check and confirm.
  Future<void> findPosition({bool anywhere = false}) async {
    if (searching) return;
    if (scanLocal.length < 10 || mapData.isEmpty) {
      setState(() => searchProblem = scanTopic == null
          ? context.strings.noLaserRobot
          : context.strings.noLaserYet);
      return;
    }
    setState(() { searching = true; searchProblem = null; guess = null; });
    final query = PoseSearch(cells: List<int>.of(mapData), width: mapWidth, height: mapHeight,
        resolution: resolution, origin: origin, scan: List.of(scanLocal), prior: anywhere ? null : robotPose);
    PoseGuess? found;
    try {
      found = await compute(findPose, query);
    } catch (e) {
      if (mounted) searchProblem = context.strings.searchFailed('$e');
    }
    if (!mounted) return;
    setState(() {
      searching = false;
      if (found == null) {
        searchProblem ??= context.strings.cannotSearch;
      } else {
        guess = found;
        pendingPose = found.pose;
      }
    });
  }

  void _place(Pose2D pose) {
    if (tool == MapTool.setPose) {
      setState(() => pendingPose = pose); // a drawn pose is previewed and confirmed like a tapped one
      return;
    }
    if (navState == NavState.active) return; // cancel first
    nav?.reset();
    final problem = _goalProblem(pose);
    setState(() {
      errorMessage = problem;
      goal = problem == null ? pose : null;
      navState = problem == null ? NavState.preview : NavState.idle;
    });
  }

  String? _goalProblem(Pose2D pose) {
    if (!pose.x.isFinite || !pose.y.isFinite || !pose.yaw.isFinite) return context.strings.chooseValidPosition;
    if (mapData.isEmpty) return null;
    return switch (mapCellAt(pose.x, pose.y, cells: mapData, width: mapWidth, height: mapHeight,
        resolution: resolution, origin: origin)) {
      MapCellState.outside => context.strings.outsideMap,
      MapCellState.occupied => context.strings.onObstacle,
      _ => null,
    };
  }

  void _setInitialPose(Pose2D pose) {
    final version = rosVersion;
    if (version == null || connection == null) return;
    try {
      connection!.send({'op': 'publish', 'topic': _initialPoseTopic,
        'msg': initialPoseMessage(version, mapFrame, pose.x, pose.y, pose.yaw)});
      setState(() { tool = MapTool.goal; pendingPose = null; });
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(context.strings.positionSet)));
    } catch (e) {
      setState(() => errorMessage = context.strings.setPositionFailed('$e'));
    }
  }

  void sendGoal() {
    final g = goal, controller = nav, client = connection;
    if (g == null || rosVersion == null || controller == null || client == null || client.isClosed) return;
    final problem = _goalProblem(g);
    if (problem != null) {
      setState(() { errorMessage = problem; goal = null; navState = NavState.idle; });
      return;
    }
    try {
      patrol?.cancel(); // a trip of its own ends a round: one thing at a time
      dock?.cancel();
      controller.goTo(g, frame: mapFrame, from: robotPose);
      setState(() => errorMessage = null);
    } catch (e) {
      setState(() => errorMessage = context.strings.sendGoalFailed('$e'));
    }
  }

  void cancelGoal() => nav?.cancel();

  /// Mirrors the controller: a running or finished goal replaces the page's own idle/preview state.
  void _onNav() {
    if (!mounted) return;
    final status = nav!.status;
    setState(() {
      switch (status) {
        case NavStatus.idle:
          break; // idle and preview are the page's to decide
        case NavStatus.active:
          navState = NavState.active;
        case NavStatus.succeeded:
          if (navState != NavState.succeeded) UsageStats.instance.count('nav_succeeded');
          navState = NavState.succeeded;
          path = [];
        case NavStatus.canceled:
          if (navState != NavState.canceled) UsageStats.instance.count('nav_canceled');
          navState = NavState.canceled;
          path = [];
        case NavStatus.failed:
          if (navState != NavState.failed) UsageStats.instance.count('nav_failed');
          navState = NavState.failed;
          path = [];
      }
    });
  }

  @override
  void dispose() {
    widget.zones?.removeListener(_onZones);
    for (final image in _costmapImages.values) { image?.dispose(); }
    _releaseStick();
    _mapSlowTimer?.cancel();
    placeBook.removeListener(_onPlaces);
    if (widget.places == null) placeBook.dispose();
    ++_mapImageGeneration;
    mapImage?.dispose();
    viewer.dispose();
    for (final t in _advertised.keys) {
      try { connection?.send({'op': 'unadvertise', 'topic': t}); } catch (_) {}
    }
    nav?.removeListener(_onNav);
    if (patrol?.isRunning == true) patrol!.cancel(); // leaving the screen does not leave a round running unseen
    if (dock?.isBusy == true) dock!.cancel();
    patrol?.dispose();
    dock?.dispose();
    if (widget.nav == null) {
      nav?.dispose(); // withdraws its goal topics; a running goal keeps going on the robot
      _ros?.dispose();
    }
    connection?.close();
    super.dispose();
  }

  // ---- UI -------------------------------------------------------------------------------

  String get navLabel => nav?.label ?? 'Nav2 · /goal_pose';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: MapPalette.of(context).background,
      body: LayoutBuilder(builder: (context, box) {
        if (box.maxWidth >= 1000 && box.maxHeight >= 600) {
          final side = MediaQuery.textScalerOf(context).scale(14) > 20 ? 420.0 : 360.0;
          return SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
            _topBar(),
            if (errorMessage != null) Padding(padding: const EdgeInsets.only(top: 8), child: _banner(errorMessage!)),
            const SizedBox(height: 12),
            Expanded(child: Row(key: const Key('navigation-panes'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: ClipRRect(borderRadius: BorderRadius.circular(18), child: _mapViewport())),
              const SizedBox(width: 12),
              SizedBox(width: side, child: _navigationPanel()),
            ])),
          ])));
        }
        return Stack(children: [
        Positioned.fill(child: _mapViewport()),
        SafeArea(child: Padding(padding: const EdgeInsets.all(12), child: Column(children: [
          _topBar(),
          if (errorMessage != null) Padding(padding: const EdgeInsets.only(top: 8), child: _banner(errorMessage!)),
          const Spacer(),
          if (mapData.isNotEmpty) ConstrainedBox(
            constraints: BoxConstraints(maxHeight: box.maxHeight * 0.45),
            child: SingleChildScrollView(child: Align(alignment: Alignment.bottomCenter, child: _statusCard())),
          ),
        ]))),
      ]);
      }),
    );
  }

  Widget _mapViewport() => Stack(children: [
        Positioned.fill(child: LayoutBuilder(builder: (context, box) {
          final viewport = Size(box.maxWidth, box.maxHeight);
          if (viewport != _viewport) {
            // An empty viewer still has an identity transform. Preserving that "centre" while the
            // first grid arrives would pan the real map off screen after a rotation/resize.
            final preserve = _fitted && mapData.isNotEmpty && !_viewport.isEmpty;
            final center = !preserve ? null : viewer.toScene(Offset(_viewport.width / 2, _viewport.height / 2));
            final scale = viewer.value.getMaxScaleOnAxis();
            _viewport = viewport;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              if (!_fitted || !preserve) { fitToMap(); } else if (center != null && !view3d) { _frame(center, scale); }
            });
          }
          if (mapData.isEmpty && mapping && mappingSetup?.mapping == false) return MappingHelp(onRecheck: recheckMapping);
          if (mapData.isEmpty) return _waiting();
          return view3d ? KeyedSubtree(key: const Key('map-3d'), child: Map3DView(key: _map3dKey,
              image: mapImage, cells: mapData, width: mapWidth,
              height: mapHeight, resolution: resolution, origin: origin, robot: robotPose,
              goal: tool == MapTool.setPose ? pendingPose : goal,
              scan: showScan ? scanPoints : const [], path: showPath ? path : const [],
              onGroundTap: _selectWorld,
              places: [for (final p in placeBook.usable) if (p.frame == mapFrame) (p.name, p.pose)],
              wallColor: _palette.wall, background: _palette.background)) : _canvas();
        })),
        if (mapData.isNotEmpty && !view3d) Positioned(right: 12, top: 140, child: _viewButtons()),
        // Battery, speed, the nearest obstacle and a small camera, while the robot drives itself.
        if (connection case final c?) Positioned(left: 12, top: 140, child: MapGlance(
          key: const Key('map-glance'), connection: c, ip: widget.ip, port: widget.port,
          connectionFactory: widget.connectionFactory,
          capabilities: widget.capabilities ?? () => RobotCapabilities.discover(c),
          profile: widget.drive?.profile, namespace: widget.namespace)),
      ]);

  Widget _navigationPanel() => Material(color: context.page, borderRadius: BorderRadius.circular(18),
    child: SingleChildScrollView(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.strings.navigation, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: 12),
        _statusCard(),
        const SizedBox(height: 24),
        Text(context.strings.savedPlaces, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (placeBook.usable.isEmpty) Text(context.strings.saveDestinationHint, style: TextStyle(color: context.muted)),
        for (final place in placeBook.usable) ListTile(
          contentPadding: EdgeInsets.zero, leading: const Icon(Icons.bookmark_outline),
          title: Text(place.name), subtitle: Text('X ${place.x.toStringAsFixed(2)} · Y ${place.y.toStringAsFixed(2)} m'),
          enabled: navState != NavState.active && place.frame == mapFrame,
          trailing: const Icon(Icons.chevron_right), onTap: () => _place(place.pose)),
      ])));

  /// After the topics are chosen, gives the map a few seconds before saying it is not coming.
  void _watchMapArrival() {
    _mapSlowTimer?.cancel();
    mapSlow = false;
    _mapSlowTimer = Timer(const Duration(seconds: 8), () {
      if (mounted && mapData.isEmpty) setState(() => mapSlow = true);
    });
  }

  /// What the map area shows before there is a map: looking, none on this robot, or none arriving.
  Widget _waiting() {
    final noTopic = _discovered && topicFor(MapSlot.map) == null;
    final (title, detail) = !_discovered
        ? (context.strings.mapLooking, null)
        : noTopic
            ? (context.strings.robotNoMap, context.strings.noMapDetail)
            : mapSlow
                ? (context.strings.mapMissing(mapTopic), context.strings.mapCheckSource)
                : (context.strings.mapWaiting, null);
    final stuck = noTopic || mapSlow;
    return Container(color: context.page, child: SafeArea(child: Padding(
      padding: const EdgeInsets.fromLTRB(24, 140, 24, 16),
      child: Center(child: SingleChildScrollView(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (stuck)
          Icon(Icons.map_outlined, size: 40, color: context.muted)
        else
          const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text(title, key: const Key('map-waiting-title'), textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w700)),
        if (detail != null) ...[
          const SizedBox(height: 6),
          Text(detail, textAlign: TextAlign.center, style: TextStyle(color: context.muted)),
        ],
        if (noTopic && widget.drive != null) ...[
          const SizedBox(height: 16),
          FilledButton.icon(key: const Key('map-start-mapping'), onPressed: () => setMapping(true),
            icon: const Icon(Icons.radar, size: 18), label: Text(context.strings.makeMap)),
        ],
        if (stuck && rosVersion != null) ...[
          const SizedBox(height: 16),
          OutlinedButton.icon(key: const Key('choose-map-topic'), onPressed: openTopicSettings,
            icon: const Icon(Icons.tune, size: 18), label: Text(context.strings.chooseMapTopic)),
        ],
      ]),
    )))));
  }

  Widget _canvas() {
    final size = canvasSize;
    final robot = robotPose;
    return InteractiveViewer(
      transformationController: viewer,
      constrained: false,
      minScale: 0.05,
      maxScale: 20,
      boundaryMargin: const EdgeInsets.all(double.infinity),
      child: GestureDetector(
        onTapUp: (d) => _onTap(d.localPosition),
        onLongPressStart: (d) => setState(() { _dragAnchor = d.localPosition; _dragYaw = null; }),
        onLongPressMoveUpdate: (d) {
          final a = _dragAnchor;
          if (a == null) return;
          final from = toWorld(a), to = toWorld(d.localPosition);
          if ((d.localPosition - a).distance > 6) setState(() => _dragYaw = math.atan2(to.y - from.y, to.x - from.x));
        },
        onLongPressEnd: (d) {
          final a = _dragAnchor;
          if (a == null) return;
          final w = toWorld(a);
          final yaw = _dragYaw;
          setState(() { _dragAnchor = null; _dragYaw = null; });
          if (yaw == null) { _onTap(a); } else { _place(Pose2D(w.x, w.y, yaw)); }
        },
        child: CustomPaint(key: _canvasKey, size: size, painter: MapPainter(
          image: mapImage, mapData: mapData, width: mapWidth, height: mapHeight, resolution: resolution,
          origin: origin, robot: robot, goal: goal, goalActive: navState == NavState.active,
          places: [for (final p in placeBook.usable) (p.name, p.pose)],
          path: showPath ? path : const [], scan: showScan ? scanPoints : const [],
          dragAnchor: _dragAnchor, dragYaw: _dragYaw, setPose: tool == MapTool.setPose,
          pendingPose: tool == MapTool.setPose ? pendingPose : null, palette: _palette, previewScan: previewScan,
          zones: widget.zones?.zones ?? const [], zoneCorner: _zoneCorner,
          costmaps: _costmapOverlays(),
        )),
      ),
    );
  }

  String _costmapName(CostmapKind k) =>
      k == CostmapKind.local ? context.strings.localCostmap : context.strings.globalCostmap;

  Widget _glass({required Widget child, EdgeInsets padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8)}) =>
      Container(
        padding: padding,
        decoration: BoxDecoration(color: context.card.withValues(alpha: 0.97), borderRadius: BorderRadius.circular(22),
          border: Border.all(color: context.border),
          boxShadow: const [BoxShadow(color: Color(0x1A000000), blurRadius: 20, offset: Offset(0, 5))]),
        child: child,
      );

  /// Goal / Set pose / Make a map. Making a map needs the workspace's stick ([MapVisualizationPage.drive]).
  /// A segment name on one line, shrunk a little on narrow phones rather than broken ("Make / map").
  static Widget _oneLine(String text) => FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1, softWrap: false));

  Widget _toolToggle() => limitedRemote ? Padding(padding: const EdgeInsets.all(8), child: Text(context.strings.remoteNavigation)) : SegmentedButton<String>(
    key: const Key('map-tool'),
    style: SegmentedButton.styleFrom(visualDensity: VisualDensity.compact),
    showSelectedIcon: false,
    segments: [
      ButtonSegment(value: 'goal', icon: const Icon(Icons.flag_outlined, size: 18), label: _oneLine(context.strings.goal)),
      ButtonSegment(value: 'pose', icon: const Icon(Icons.my_location, size: 18), label: _oneLine(context.strings.setPose)),
      if (widget.drive != null || mapping)
        ButtonSegment(value: 'map', icon: const Icon(Icons.radar, size: 18), label: _oneLine(context.strings.makeMapShort)),
    ],
    selected: {mapping ? 'map' : tool == MapTool.setPose ? 'pose' : 'goal'},
    onSelectionChanged: (s) {
      final v = s.first;
      if (v == 'map') return setMapping(true);
      if (mapping) setMapping(false);
      // Set pose starts from where the robot thinks it is, so the person only corrects it.
      setState(() {
        if (v == 'pose') _dismissFinishedTrip();
        tool = v == 'pose' ? MapTool.setPose : MapTool.goal;
        pendingPose = tool == MapTool.setPose ? robotPose : null;
        guess = null;
        searchProblem = null;
      });
    },
  );

  /// Back, title and layers; the Goal / Set pose toggle sits inline on wide screens, below on phones.
  Widget _topBar() => LayoutBuilder(builder: (context, box) {
    final largeText = MediaQuery.textScalerOf(context).scale(14) >= 20;
    final wide = box.maxWidth >= 640 && !largeText;
    final stackedTitle = box.maxWidth < 520 && largeText;
    final title = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
      children: [
        Text(mapping ? context.strings.makeMap : context.strings.mapNavigation,
          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        Text(rosVersion == null ? context.strings.detectingNav : [?placeBook.floor, navLabel].join(' · '), key: const Key('nav-target'),
          maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(color: context.muted, fontSize: 12)),
      ]);
    final layers = PopupMenuButton<String>(
      key: const Key('map-layers'),
      tooltip: context.strings.layers,
      icon: const Icon(Icons.layers_outlined),
      itemBuilder: (_) => [
        CheckedPopupMenuItem(value: 'path', checked: showPath, enabled: planTopic != null,
          child: Text(planTopic == null ? context.strings.plannedPathNone : context.strings.plannedPath)),
        CheckedPopupMenuItem(value: 'scan', checked: showScan, enabled: scanTopic != null,
          child: Text(scanTopic == null ? context.strings.lidarNone : 'LiDAR $scanTopic')),
        for (final k in [CostmapKind.local, CostmapKind.global])
          CheckedPopupMenuItem(key: Key('layer-costmap-${k.name}'), value: 'costmap-${k.name}',
            checked: showCostmap[k] == true, enabled: costmapTopics[k] != null && !_costmapTooLarge.contains(k),
            child: Text(costmapTopics[k] == null ? context.strings.costmapNone(_costmapName(k))
                : _costmapTooLarge.contains(k) ? context.strings.costmapTooLarge(_costmapName(k)) : _costmapName(k))),
        const PopupMenuDivider(),
        CheckedPopupMenuItem(key: const Key('map-3d-toggle'), value: '3d', checked: view3d, enabled: mapData.isNotEmpty,
          child: Text(context.strings.view3d)),
      ],
      onSelected: (v) {
        if (v.startsWith('costmap-')) {
          _toggleCostmap(CostmapKind.values.firstWhere((k) => 'costmap-${k.name}' == v));
          return;
        }
        setState(() {
        if (v == 'path') showPath = !showPath;
        if (v == 'scan') { showScan = !showScan; if (!showScan) scanPoints = []; }
        if (v == '3d') view3d = !view3d;
        });
      },
    );
    final back = IconButton(tooltip: context.strings.back, icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.maybePop(context));
    final settings = IconButton(key: const Key('map-topics'), tooltip: context.strings.topics,
      icon: const Icon(Icons.tune), onPressed: rosVersion == null ? null : openTopicSettings);
    final places = Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(key: const Key('map-places'), tooltip: context.strings.places,
        icon: const Icon(Icons.bookmarks_outlined), onPressed: showPlaces),
      if (widget.zones != null && !limitedRemote) IconButton(key: const Key('map-zones'), tooltip: context.strings.zones,
        icon: const Icon(Icons.block), onPressed: showZones),
    ]);
    return _glass(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4), child: wide
        ? Row(children: [back, const SizedBox(width: 4), Expanded(child: title), _toolToggle(), places, settings, layers])
        : Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [back, const SizedBox(width: 4),
              if (stackedTitle) const Spacer() else Expanded(child: title), places, settings, layers]),
            if (stackedTitle)
              Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Align(alignment: Alignment.centerLeft, child: title)),
            Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: SizedBox(width: double.infinity, child: _toolToggle())),
          ]));
  });

  Widget _banner(String text) => _glass(child: Row(children: [
    const Icon(Icons.error_outline, color: Color(0xFFB3261E), size: 18),
    const SizedBox(width: 8),
    Expanded(child: Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
    IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.close, size: 16),
      onPressed: () => setState(() => errorMessage = null)),
  ]));

  Widget _viewButtons() => Column(mainAxisSize: MainAxisSize.min, children: [
    _roundButton(Icons.fit_screen_outlined, context.strings.fitMap, fitToMap, const Key('map-fit')),
    const SizedBox(height: 8),
    _roundButton(Icons.near_me_outlined, context.strings.centerOnRobot, robotPose == null ? null : centerOnRobot,
      const Key('map-center')),
  ]);

  Widget _roundButton(IconData icon, String tip, VoidCallback? onTap, Key key) => Material(
    color: context.card, shape: const CircleBorder(), elevation: 3,
    child: IconButton(key: key, tooltip: tip, icon: Icon(icon), onPressed: onTap),
  );

  String _meters(double? d) => d == null ? '—' : d < 10 ? '${d.toStringAsFixed(2)} m' : '${d.toStringAsFixed(1)} m';

  Widget _statusCard() {
    final g = goal, robot = robotPose;
    final title = TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: context.ink);
    final sub = TextStyle(color: context.muted, fontSize: 12);
    final online = rosVersion != null && connection?.isClosed == false;
    Widget content;
    if (tool == MapTool.zone && _drawing != null) {
      content = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(_drawing!.$1 == ZoneKind.keepout ? context.strings.drawKeepoutZone : context.strings.drawSlowZone, style: title),
        Text(_zoneCorner == null ? context.strings.zoneFirstCorner : context.strings.zoneSecondCorner,
          key: const Key('zone-hint'), style: sub),
        Align(alignment: Alignment.centerRight, child: TextButton(key: const Key('zone-cancel'), onPressed: _endZone,
          child: Text(context.strings.cancel))),
      ]);
    } else if (tool == MapTool.setPose) {
      final p = pendingPose;
      content = SetPoseCard(pose: p, title: title, sub: sub, searching: searching, match: previewMatch, guess: guess,
        searchProblem: searchProblem, onFind: mapData.isEmpty ? null : findPosition,
        onHeading: (yaw) => setState(() => pendingPose = Pose2D(p!.x, p.y, yaw)),
        onCancel: () => setState(() { pendingPose = null; guess = null; }),
        onConfirm: online && p != null ? () => _setInitialPose(p) : null);
    } else if (patrol != null && patrol!.status != PatrolStatus.idle) {
      content = PatrolCard(patrol: patrol!, title: title, sub: sub);
    } else if (dock != null && dock!.status != DockStatus.idle) {
      content = DockCard(dock: dock!, title: title, sub: sub);
    } else {
      switch (navState) {
        case NavState.idle when mapping:
          content = MappingCard(setup: mappingSetup, area: mappedArea(mapData, resolution), title: title, sub: sub,
            saving: savingMap, onSave: saveMap, saveNote: mapSaveNote, saveFailed: mapSaveFailed,
            navigationConfigured: nav?.configured == true,
            onStick: _canDrive ? (o) { _stick = o; widget.drive?.tick(); } : null);
        case NavState.idle:
          content = Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // The first time: how to send the robot somewhere (closed with "Got it", not shown again).
            if (!view3d) Padding(padding: const EdgeInsets.only(bottom: 8),
                child: FirstTip(id: 'map', text: context.strings.tipMap, icon: Icons.touch_app_outlined)),
            NavIdleCard(title: title, view3d: view3d, robotKnown: robot != null,
              onPatrol: patrol?.available == true && placeBook.usable.where((p) => p.frame == mapFrame).length >= 2
                  ? _openPatrolSetup : null,
              onDock: dock?.canDock == true ? _openDock : null,
              onUndock: dock?.canUndock == true ? _undock : null),
          ]);
        case NavState.preview:
          content = GoalPreviewCard(goal: g!, robot: robot, title: title, sub: sub,
            distance: robot == null ? null : _meters(robot.distanceTo(g)),
            onClear: () => setState(() { goal = null; navState = NavState.idle; }),
            onHeading: (yaw) => setState(() => goal = Pose2D(g.x, g.y, yaw)),
            onSavePlace: () => savePlace(g),
            onGo: online ? sendGoal : null);
        case NavState.active:
          final eta = etaSeconds, start = _startDistance, left = distanceRemaining;
          // Nav2 reports 0 m left while it plans or recovers; that is not "arrived", so say what is happening
          // (and keep the bar moving) unless the robot really is at the goal.
          final farFromGoal = g != null && robot != null && math.sqrt(math.pow(g.x - robot.x, 2) + math.pow(g.y - robot.y, 2)) > 0.3;
          final activity = navActivity;
          final recovering = activity != null && isRecovery(activity);
          final planning = !recovering && (left == null || (left <= 0.01 && farFromGoal));
          content = NavProgressCard(title: title, sub: sub, onCancel: cancelGoal,
            headline: planning ? context.strings.planningRoute : context.strings.distanceLeft(_meters(left)),
            recovery: recovering ? navActivityText(context.strings, activity) : null,
            progress: planning || recovering || start == null || start <= 0 ? null : (1 - left! / start).clamp(0.0, 1.0),
            notes: [
              // What Nav2 is doing (from its behavior tree), unless it is the plain "following the route".
              if (activity != null && activity != NavActivity.following && !planning && !recovering) navActivityText(context.strings, activity),
              if (eta != null && eta > 0 && !planning && !recovering) context.strings.navAboutSeconds(eta.round()),
              if (recoveries > 0) context.strings.navRecoveryCount(recoveries),
              if (navMode != NavMode.action) context.strings.navEstimatedFromPosition,
            ],
            // Repeated recoveries usually mean the robot is stuck or does not know where it is.
            stuckHint: recoveries >= 3 ? (mapping ? context.strings.mappingFailHint : context.strings.lostHint) : null,
            // Something remembered in a costmap can be what blocks the way: offered once it keeps recovering.
            clearCostmaps: (recovering || recoveries >= 1) && navTools.canClearCostmaps ? _clearCostmapsButton() : null);
        case NavState.succeeded:
        case NavState.canceled:
        case NavState.failed:
          final failed = navState == NavState.failed;
          content = NavResultCard(state: navState, title: title, sub: sub, detail: resultDetail,
            failHint: failed ? (mapping ? context.strings.mappingFailHint : context.strings.lostHint) : null,
            onOpenLog: failed && widget.robotLog != null
                ? () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => RobotLogPage(log: widget.robotLog!)))
                : null,
            clearCostmaps: failed && navTools.canClearCostmaps ? _clearCostmapsButton() : null,
            onDismiss: () { nav?.reset(); setState(() { navState = NavState.idle; goal = null; }); },
            onRetry: failed || navState == NavState.canceled ? sendGoal : null);
      }
    }
    return ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560),
      child: SizedBox(width: double.infinity, child: _glass(padding: const EdgeInsets.all(14), child: content)));
  }

}
