import 'dart:async';
import 'dart:io' show Directory;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show compute;
import 'package:path_provider/path_provider.dart';

import '../map_geometry.dart';
import '../mapping.dart';
import '../navigation_goal.dart';
import '../places.dart';
import '../relocalize.dart';
import '../robot_capabilities.dart';
import '../controllers/navigation_controller.dart';
import '../diagnostics.dart';
import '../incident_recorder.dart';
import '../robot_profile.dart' show CameraSource;
import '../seen_goal.dart';
import 'camera_snapshot.dart';
import '../robot_log.dart';
import '../robot_session.dart';
import '../ros_client.dart';
import '../ros_connection.dart';
import '../sensors.dart';
import 'skill.dart';

/// What the assistant can find out and look after beyond driving: the robot's health (battery, log
/// problems), where it is (matching the laser to the map), saving the current spot as a place, and
/// saving a map while mapping. Nothing here moves the robot.

/// Which of these this robot supports right now.
class RobotAbilities {
  const RobotAbilities({this.localize = false, this.savePlace = false, this.saveMap = false, this.battery,
      this.goToSeen = false, this.findInView = false});
  final bool localize, savePlace, saveMap;
  /// Can drive to something named in words that the camera sees (depth camera, map, a pointing model).
  final bool goToSeen;
  /// Can find things in the camera picture by name (the online assistant's Gemini Robotics-ER).
  final bool findInView;
  final String? battery;
  static const none = RobotAbilities();
}

/// The first message on [topic] within [timeout], or null.
Future<Map<String, dynamic>?> readOnce(RosClient ros, String topic, {String? type,
    Duration timeout = const Duration(seconds: 3)}) async {
  try {
    return await ros.subscribe(topic, type: type).first.timeout(timeout);
  } catch (_) {
    return null;
  }
}

class RobotTools {
  RobotTools({required this.ros, required this.connection, required this.capabilities, this.log, this.places,
    this.namespace = '', this.mapFolder, this.cameraTopic, this.nav, this.recentEvents});

  factory RobotTools.forSession(RobotSession s) => RobotTools(ros: s.ros, connection: s.connection,
      capabilities: s.capabilities, log: s.robotLog, places: s.places, namespace: s.namespace,
      cameraTopic: () => s.drive.profile?.cameraSource == CameraSource.rosImage ? s.drive.profile?.cameraTopic : null,
      nav: s.nav, recentEvents: () => s.recorder?.events ?? const []);

  /// What happened lately (the workspace's incident recorder: trips, lost links, notices, where it was).
  final List<IncidentEvent> Function()? recentEvents;
  /// The picture's camera topic now (from the robot profile), and the navigation to drive with.
  final String? Function()? cameraTopic;
  final NavigationController? nav;
  /// Finds a thing named in words in a picture (the online assistant's Gemini Robotics-ER); null: none.
  Future<({double x, double y})?> Function(List<int> image, String mime, String query)? pointer;
  /// Every match for a name in a picture, with labels (the same model); null: none.
  Future<List<({double x, double y, String label})>> Function(List<int> image, String mime, String query)? pointerAll;
  /// Asks the person on screen before the robot drives to something the model found (the Gemini terms
  /// for robotics models expect human supervision). Null: nobody to ask, so go_to_seen does not move.
  Future<bool> Function(String what, double x, double y)? confirm;
  ({String depth, String info})? _depth;

  final RosClient ros;
  final RosConnection connection;
  final Future<RobotCapabilities> Function() capabilities;
  final RobotLog? log;
  final PlaceBook? places;
  final String namespace;
  /// Where saved maps go on the phone (default: the app's documents folder, `maps/`).
  final Future<Directory> Function()? mapFolder;

  RobotAbilities abilities = RobotAbilities.none;
  RosVersion _version = RosVersion.ros2;
  String? _scan, _map;
  MappingSetup? _mapping;
  DateTime? _refreshedAt;

  /// Finds out what this robot offers (at most every 20 s; cheap otherwise).
  Future<void> refresh({bool force = false}) async {
    final at = _refreshedAt;
    if (!force && at != null && DateTime.now().difference(at) < const Duration(seconds: 20)) return;
    _refreshedAt = DateTime.now();
    try {
      final caps = await capabilities();
      _version = caps.rosVersion;
      final battery = caps.topicsOfType('sensor_msgs/BatteryState').firstOrNull;
      _scan = await caps.pick('sensor_msgs/LaserScan', 'scan');
      _map = await caps.pick('nav_msgs/OccupancyGrid', 'map');
      final mapperRunning = caps.nodes.any((n) => RegExp(r'(slam|cartographer|gmapping|hector|rtabmap)').hasMatch(n));
      _mapping = mapperRunning ? await detectMapping(connection, caps.nodes, namespace: namespace) : null;
      final amcl = caps.nodes.any((n) => n.endsWith('/amcl'));
      final camera = cameraTopic?.call();
      _depth = camera == null ? null : depthTopicsFor(camera, caps);
      abilities = RobotAbilities(
        battery: battery,
        localize: _map != null && _scan != null && amcl,
        savePlace: _map != null && places != null,
        saveMap: _mapping?.mapping == true && _map != null,
        goToSeen: pointer != null && _depth != null && _map != null && nav?.configured == true,
        findInView: pointerAll != null && camera != null,
      );
    } catch (_) {
      abilities = RobotAbilities(savePlace: places != null && _map != null);
    }
  }

  // ---- go_to_seen ------------------------------------------------------------------------

  /// Looks with the camera, has the pointing model find [what] in the picture, and drives to just short of
  /// it (the depth at that point, placed on the map).
  Future<SkillResult> goToSeen(String what) async {
    final camera = cameraTopic?.call(), depth = _depth, point = pointer, navigation = nav;
    if (camera == null || depth == null || point == null || navigation == null) {
      return const SkillResult.failed('Going to something seen needs the depth camera, a map and the online assistant.');
    }
    final shot = await takeSnapshot(ros, camera);
    final at = await point(shot.bytes, shot.mimeType, what);
    if (at == null) return SkillResult.failed('Could not find $what in the picture.');
    SeenGoalProblem? problem;
    final found = await SeenGoalFinder(ros, depthTopic: depth.depth, infoTopic: depth.info)
        .goalAt(at.x, at.y, why: (p) => problem = p);
    if (found == null) {
      return SkillResult.failed(switch (problem) {
        SeenGoalProblem.noDepthThere => 'Found $what but could not tell how far it is.',
        SeenGoalProblem.notOnMap => 'Found $what but the camera is not placed on the map yet.',
        _ => 'The depth camera did not answer.',
      });
    }
    final g = found.goal;
    final ask = confirm;
    if (ask == null || !await ask(what, g.x, g.y)) return SkillResult.failed('Not going to $what: the person did not confirm.');
    final status = await navigation.goTo(g);
    return status == NavStatus.succeeded
        ? SkillResult(true, 'Went to $what (stopped short of it at ${g.x.toStringAsFixed(2)}, ${g.y.toStringAsFixed(2)}).',
            {'seen': [found.seen.x, found.seen.y], 'goal': [g.x, g.y]}, shot.bytes, shot.mimeType)
        : SkillResult.failed('Found $what but did not get there (${status.name}).');
  }

  // ---- find_in_view ------------------------------------------------------------------------

  /// Where [what] is in the camera picture, every match: left, ahead or right, and with a depth camera on a
  /// map how far and where on the map. Reads only; the picture comes back with the result.
  Future<SkillResult> findInView(String what, {int maxDepthLookups = 5}) async {
    final camera = cameraTopic?.call(), find = pointerAll;
    if (camera == null || find == null) {
      return const SkillResult.failed('Finding things in the picture needs a camera and the online assistant.');
    }
    final shot = await takeSnapshot(ros, camera);
    final found = await find(shot.bytes, shot.mimeType, what);
    if (found.isEmpty) {
      return SkillResult(true, 'Did not find $what in the picture.', {'count': 0}, shot.bytes, shot.mimeType);
    }
    final depth = _depth;
    final lines = <String>[];
    final items = <Map<String, Object?>>[];
    for (var i = 0; i < found.length && i < 10; i++) {
      final p = found[i];
      final side = p.x < 0.35 ? 'on the left' : p.x > 0.65 ? 'on the right' : 'ahead';
      final item = <String, Object?>{'label': p.label, 'side': side, 'x': p.x, 'y': p.y};
      var line = '${p.label.isEmpty ? what : p.label} $side';
      if (depth != null && i < maxDepthLookups) {
        final at = await SeenGoalFinder(ros, depthTopic: depth.depth, infoTopic: depth.info).goalAt(p.x, p.y);
        if (at != null) {
          final dist = math.sqrt(math.pow(at.seen.x - at.robot.x, 2) + math.pow(at.seen.y - at.robot.y, 2));
          item['distance_m'] = double.parse(dist.toStringAsFixed(2));
          item['map'] = [double.parse(at.seen.x.toStringAsFixed(2)), double.parse(at.seen.y.toStringAsFixed(2))];
          line += ', about ${dist.toStringAsFixed(1)} m away (map ${at.seen.x.toStringAsFixed(2)}, '
              '${at.seen.y.toStringAsFixed(2)})';
        }
      }
      lines.add(line);
      items.add(item);
    }
    return SkillResult(true, 'Found ${found.length}: ${lines.join('; ')}.', {'count': found.length, 'items': items},
        shot.bytes, shot.mimeType);
  }

  // ---- check_robot ------------------------------------------------------------------------

  /// Battery and the log's recent problems, as one report.
  Future<SkillResult> checkRobot() async {
    final data = <String, Object?>{};
    final parts = <String>[];
    final battery = abilities.battery;
    if (battery != null) {
      final msg = await readOnce(ros, battery);
      if (msg != null) {
        final s = decodeSensor(SensorKind.battery, msg);
        data['battery'] = s.headline;
        if (s.warning != null) data['battery_warning'] = s.warning;
        parts.add('Battery: ${s.headline}${s.warning == null ? '' : ' (${s.warning})'}.');
      } else {
        parts.add('No battery reading arrived from $battery.');
      }
    } else {
      parts.add('This robot does not report its battery.');
    }
    final l = log;
    if (l != null) {
      final since = DateTime.now().subtract(const Duration(minutes: 10));
      final recent = [for (final e in l.entries) if (e.level.isProblem && e.time.isAfter(since)) e];
      final errors = recent.where((e) => e.level.index >= LogLevel.error.index).toList();
      final warnings = recent.where((e) => e.level == LogLevel.warn).toList();
      data['errors'] = [for (final e in errors.take(3)) '${e.node}: ${e.text}'];
      data['warnings'] = [for (final e in warnings.take(3)) '${e.node}: ${e.text}'];
      if (recent.isEmpty) {
        parts.add(l.heard ? 'No warnings or errors in the last 10 minutes.' : 'No log messages from the robot yet.');
      } else {
        parts.add('${errors.length} error${errors.length == 1 ? '' : 's'} and ${warnings.length} '
            'warning${warnings.length == 1 ? '' : 's'} in the last 10 minutes'
            '${errors.isNotEmpty ? '; latest error from ${errors.first.node}: "${_short(errors.first.text)}"' : ''}'
            '${errors.isEmpty && warnings.isNotEmpty ? '; latest warning from ${warnings.first.node}: "${_short(warnings.first.text)}"' : ''}.');
      }
    }
    if (_mapping?.mapping == true) parts.add('It is making a map (${_mapping!.mapper}).');
    return SkillResult(true, parts.join(' '), data);
  }

  static String _short(String t) => t.length <= 90 ? t : '${t.substring(0, 87)}…';

  // ---- analyze_problems ------------------------------------------------------------------------

  /// Navigation and localization programs whose ordinary (info) lines explain a failure around them.
  static final _navNodes = RegExp(r'(bt_navigator|controller_server|planner_server|behavior_server|amcl|'
      r'smoother_server|velocity_smoother|collision_monitor|docking_server|waypoint_follower|lifecycle_manager|'
      r'slam_toolbox|map_server|move_base)');

  /// Everything the app knows about what went wrong lately, for the online model to explain: the log's
  /// warnings and errors (folded repeats with their count), the navigation programs' own lines, the robot's
  /// health reports (/diagnostics, listened to for a moment), and the incident recorder's events (trips and
  /// their results, lost links, notices). Read only; nothing moves. Capped so it fits a request.
  Future<SkillResult> analyzeProblems({int minutes = 15, Duration listen = const Duration(milliseconds: 2500)}) async {
    final since = DateTime.now().subtract(Duration(minutes: minutes));
    String clock(DateTime t) => t.toIso8601String().substring(11, 19);
    final sections = <String>[];
    final data = <String, Object?>{'minutes': minutes};

    final health = await checkRobot();
    sections.add('Battery and log summary: ${health.message}');

    final l = log;
    if (l != null) {
      final problems = [for (final e in l.entries) if (e.level.isProblem && e.time.isAfter(since)) e];
      final navInfo = [for (final e in l.entries)
        if (!e.level.isProblem && e.time.isAfter(since) && _navNodes.hasMatch(e.node)) e];
      data['log_problems'] = problems.length;
      sections.add(problems.isEmpty
          ? 'Log warnings and errors: none in the last $minutes minutes'
              '${l.heard ? '' : ' (no log lines heard from the robot yet)'}.'
          : 'Log warnings and errors, newest first (xN = how many times it repeated):\n${_lines([
              for (final e in problems.take(25))
                '${clock(e.time)} ${e.level.label.toUpperCase()} ${e.node}${e.count > 1 ? ' x${e.count}' : ''}: '
                    '${_clip(e.text, 200)}',
            ])}');
      if (navInfo.isNotEmpty) {
        sections.add('Navigation programs said, newest first:\n${_lines([
          for (final e in navInfo.take(12)) '${clock(e.time)} ${e.node}: ${_clip(e.text, 160)}',
        ])}');
      }
    }

    final diag = await _diagnostics(listen);
    if (diag != null) {
      final bad = [for (final d in diag) if (d.level != DiagLevel.ok) d];
      data['diagnostics_not_ok'] = bad.length;
      sections.add(bad.isEmpty
          ? 'Health reports (/diagnostics): all ${diag.length} parts OK.'
          : 'Health reports (/diagnostics) not OK:\n${_lines([
              for (final d in bad.take(15))
                '${d.level.name.toUpperCase()} ${d.name}: ${_clip(d.message, 160)}'
                    '${d.values.isEmpty ? '' : ' (${d.values.take(4).map((v) => '${v.$1}=${v.$2}').join(', ')})'}',
            ])}');
    }

    final events = [for (final e in recentEvents?.call() ?? const <IncidentEvent>[])
      if (e.kind != IncidentKind.pose && e.time.isAfter(since)) e];
    data['events'] = events.length;
    if (events.isNotEmpty) {
      sections.add('What happened, oldest first (from the app recorder):\n${_lines([
        for (final e in events.skip(math.max(0, events.length - 40)))
          '${clock(e.time)} ${e.kind.name}${e.level == null ? '' : ' ${e.level}'}: ${_clip(e.text, 160)}'
              '${e.x == null ? '' : ' at (${e.x!.toStringAsFixed(2)}, ${e.y!.toStringAsFixed(2)})'}',
      ])}');
    }

    var text = sections.join('\n\n');
    if (text.length > 7000) text = '${text.substring(0, 7000)}\n... (cut)';
    return SkillResult(true,
        '$text\n\nExplain to the person in plain words: what happened, the most likely cause, and what to '
        'check or do next. Say plainly when this evidence is not enough to tell.', data);
  }

  static String _lines(List<String> items) => items.map((i) => '- $i').join('\n');

  static String _clip(String t, int n) {
    final one = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    return one.length <= n ? one : '${one.substring(0, n - 1)}…';
  }

  /// The robot's health reports, listened to for [listen]; null when it publishes none.
  Future<List<DiagStatus>?> _diagnostics(Duration listen) async {
    try {
      final caps = await capabilities();
      final all = caps.topicsOfType('diagnostic_msgs/DiagnosticArray');
      final own = namespace.isEmpty ? all : all.where((t) => t.startsWith('$namespace/')).toList();
      final topic = pickDiagnosticsTopic({for (final t in own.isNotEmpty ? own : all) t: 'diagnostic_msgs/DiagnosticArray'});
      if (topic == null) return null;
      final board = DiagnosticsBoard();
      final sub = ros.subscribe(topic).listen((m) => board.update(m, DateTime.now()), onError: (_) {});
      await Future<void>.delayed(listen);
      await sub.cancel();
      return board.sorted(DateTime.now());
    } catch (_) {
      return null;
    }
  }

  // ---- where the robot is ----------------------------------------------------------------------

  /// Transforms seen on /tf and /tf_static within [listen].
  Future<TfTree> _tf({Duration listen = const Duration(milliseconds: 1500)}) async {
    final tf = TfTree();
    void take(Map<String, dynamic> m) {
      for (final t in (m['transforms'] as List? ?? const [])) {
        try { tf.add(t as Map); } catch (_) {}
      }
    }
    final subs = [
      ros.subscribe('$namespace/tf').listen(take, onError: (_) {}),
      ros.subscribe('$namespace/tf_static').listen(take, onError: (_) {}),
    ];
    await Future<void>.delayed(listen);
    for (final s in subs) {
      await s.cancel();
    }
    return tf;
  }

  static const _bases = ['base_footprint', 'base_link'];

  Future<Pose2D?> robotOnMap({String mapFrame = 'map'}) async {
    final tf = await _tf();
    for (final b in _bases) {
      final p = tf.lookup(mapFrame, b);
      if (p != null) return p;
    }
    return null;
  }

  Future<SkillResult> savePlace(String name) async {
    final book = places;
    if (book == null) return const SkillResult.failed('Places cannot be saved here.');
    final pose = await robotOnMap();
    if (pose == null) {
      return const SkillResult.failed('Could not tell where the robot is on the map (no map → robot transform). '
          'Make sure localization is running.');
    }
    if (!book.loaded) await book.load();
    // Another name for (almost) the same spot is usually a mistake or a duplicate: say so.
    final near = [
      for (final p in book.places)
        if (PlaceBook.normalize(p.name) != PlaceBook.normalize(name) &&
            math.sqrt(math.pow(p.x - pose.x, 2) + math.pow(p.y - pose.y, 2)) < 0.3) p.name,
    ];
    await book.save(Place(name, pose.x, pose.y, yaw: pose.yaw));
    return SkillResult(true, 'Saved this spot as "$name" (${pose.x.toStringAsFixed(2)}, ${pose.y.toStringAsFixed(2)}).'
        '${near.isEmpty ? '' : ' Note: ${near.map((n) => '"$n"').join(', ')} is saved at almost the same spot.'}',
        {'x': pose.x, 'y': pose.y, if (near.isNotEmpty) 'same_spot': near});
  }

  /// Matches the current laser scan against the whole map and, when one spot clearly fits, tells the
  /// robot's localization (AMCL) it is there. The robot does not move.
  Future<SkillResult> findPosition() async {
    final mapTopic = _map, scanTopic = _scan;
    if (mapTopic == null || scanTopic == null) {
      return const SkillResult.failed('Finding the position needs a map and a laser scanner.');
    }
    final mapMsg = await readOnce(ros, mapTopic, timeout: const Duration(seconds: 6));
    final scanMsg = await readOnce(ros, scanTopic);
    if (mapMsg == null) return SkillResult.failed('No map arrived from $mapTopic.');
    if (scanMsg == null) return SkillResult.failed('No laser scan arrived from $scanTopic.');
    final tf = await _tf();
    final info = mapMsg['info'] as Map, o = info['origin'] as Map;
    final width = (info['width'] as num).toInt(), height = (info['height'] as num).toInt();
    final resolution = (info['resolution'] as num).toDouble();
    final origin = Pose2D((o['position']['x'] as num).toDouble(), (o['position']['y'] as num).toDouble(),
        yawOf(o['orientation'] as Map));
    final cells = [for (final v in mapMsg['data'] as List) (v as num).toInt()];
    final mapFrame = TfTree.clean('${mapMsg['header']?['frame_id'] ?? 'map'}');
    // Laser points in the robot's base frame.
    final laser = TfTree.clean('${scanMsg['header']['frame_id']}');
    String? base;
    Pose2D? sensor;
    for (final b in _bases) {
      sensor = TfTree.clean(laser) == b ? Pose2D.identity : tf.lookup(b, laser);
      if (sensor != null) { base = b; break; }
    }
    if (sensor == null || base == null) {
      return SkillResult.failed('Could not place the laser ($laser) on the robot: no transform to base_link.');
    }
    final min = (scanMsg['angle_min'] as num).toDouble(), inc = (scanMsg['angle_increment'] as num).toDouble();
    final rMin = (scanMsg['range_min'] as num).toDouble(), rMax = (scanMsg['range_max'] as num).toDouble();
    final points = <math.Point<double>>[];
    final ranges = scanMsg['ranges'] as List;
    for (var i = 0; i < ranges.length; i++) {
      final r = ranges[i];
      if (r is! num || !r.isFinite || r < rMin || r > rMax) continue;
      final a = min + i * inc;
      points.add(sensor.apply(r * math.cos(a), r * math.sin(a)));
    }
    final prior = tf.lookup(mapFrame, base);
    final guess = await compute(findPose, PoseSearch(cells: cells, width: width, height: height,
        resolution: resolution, origin: origin, scan: points, prior: prior));
    if (guess == null) return const SkillResult.failed('The map or the scan is too small to match.');
    final pct = (guess.match * 100).round();
    if (!guess.good) {
      return SkillResult.failed('No spot on the map fits the laser well (best $pct%). The room may have changed; '
          'set the position by hand on the map.', {'match': guess.match});
    }
    if (guess.lookalikes > 0 && prior == null) {
      return SkillResult.failed('${guess.lookalikes + 1} spots look alike and the robot has no previous estimate to '
          'choose between them. Set the position by hand on the map.');
    }
    final topic = '$namespace$initialPoseTopic';
    final pub = ros.advertise(topic, initialPoseType(_version));
    try {
      final p = guess.pose;
      pub.publish(initialPoseMessage(_version, mapFrame, p.x, p.y, p.yaw));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    } finally {
      pub.close();
    }
    final p = guess.pose;
    final moved = prior == null ? null : p.distanceTo(prior);
    return SkillResult(true, 'Position set to (${p.x.toStringAsFixed(2)}, ${p.y.toStringAsFixed(2)}), facing '
        '${((p.yaw * 180 / math.pi) % 360).round()}°; $pct% of the laser lines up with the map'
        '${moved == null ? '' : moved < 0.2 ? ' (it was already about right)' : ' (it was ${moved.toStringAsFixed(1)} m off)'}'
        '${guess.lookalikes > 0 ? '. Other spots look alike; this is the one nearest its previous estimate' : ''}.',
        {'x': p.x, 'y': p.y, 'match': guess.match});
  }

  // ---- save_map ------------------------------------------------------------------------------

  Future<SkillResult> saveMap(String? requested) async {
    final setup = _mapping, mapTopic = _map;
    if (setup == null || mapTopic == null) return const SkillResult.failed('The robot is not making a map.');
    final name = mapFileName(requested == null || requested.trim().isEmpty ? defaultMapName(DateTime.now()) : requested);
    final done = <String>[], problems = <String>[];
    if (setup.canSaveOnRobot) {
      try {
        await saveMapOnRobot(ros, setup, name, mapTopic: mapTopic.replaceFirst(RegExp('^/'), ''));
        done.add('on the robot');
      } catch (e) {
        problems.add(e is StateError ? e.message : '$e');
      }
    }
    final msg = await readOnce(ros, mapTopic, timeout: const Duration(seconds: 6));
    if (msg != null) {
      try {
        final info = msg['info'] as Map, o = info['origin'] as Map;
        final folder = await (mapFolder?.call() ??
            getApplicationDocumentsDirectory().then((d) => Directory('${d.path}/maps')));
        await saveMapOnPhone(folder, name, [for (final v in msg['data'] as List) (v as num).toInt()],
            (info['width'] as num).toInt(), (info['height'] as num).toInt(), (info['resolution'] as num).toDouble(),
            Pose2D((o['position']['x'] as num).toDouble(), (o['position']['y'] as num).toDouble(),
                yawOf(o['orientation'] as Map)));
        done.add('on this phone');
      } catch (e) {
        problems.add('Phone copy failed: $e');
      }
    }
    if (done.isEmpty) return SkillResult.failed('The map was not saved. ${problems.join(' ')}');
    return SkillResult(true, 'Saved the map as "$name" ${done.join(' and ')}.${problems.isEmpty ? '' : ' ${problems.join(' ')}'}',
        {'name': name});
  }
}
