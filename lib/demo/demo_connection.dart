import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import '../dds/custom_interfaces.dart';
import '../dds/ros_interfaces.dart';
import '../ros_connection.dart';
import 'demo_camera.dart';
import 'demo_messages.dart';
import 'demo_navigation.dart';
import 'demo_world.dart';

/// A connection to the demo robot ([DemoWorld]) that speaks the rosbridge protocol in the app itself:
/// subscriptions get the world's messages at a real robot's rates, velocity commands drive it, and
/// rosapi answers describe it as a TurtleBot3 with Nav2 on ROS 2 Jazzy. Nothing goes on the network.
///
/// Every screen works on it unchanged. Several connections may share one world (each tool screen opens
/// its own connection); closing one does not stop the others.
class DemoRosConnection implements RosConnection {
  DemoRosConnection(this.world, {Future<RosInterfaces> Function()? interfaces})
      : _loadInterfaces = interfaces ?? _bundledInterfaces {
    world.attach();
    _ticks = world.ticks.listen(_onTick);
  }

  /// A demo connection's address on screen and in saved lists (never saved; see [isDemoAddress]).
  static const host = 'demo';
  static bool isDemoAddress(String ip) => ip == host;

  final DemoWorld world;
  final Future<RosInterfaces> Function() _loadInterfaces;
  Future<RosInterfaces>? _interfaces;
  late final StreamSubscription<double> _ticks;
  final _messages = StreamController<Map<String, dynamic>>.broadcast();
  /// Subscribed topics: subscription id → minimum milliseconds between messages.
  final _subs = <String, Map<Object?, int>>{};
  final _lastSent = <String, double>{};
  bool _closed = false;

  static Future<RosInterfaces> _bundledInterfaces() async {
    final interfaces = RosInterfaces(Map<String, String>.from(
        jsonDecode(await rootBundle.loadString('assets/ros2_interfaces.json')) as Map));
    (await loadCustomInterfaces()).forEach(interfaces.add);
    return interfaces;
  }

  @override
  String? lastError;
  @override
  Duration get timeout => const Duration(seconds: 8);
  @override
  Stream<Map<String, dynamic>> get messages => _messages.stream;
  @override
  bool get isClosed => _closed;
  @override
  Future<void> get ready async {
    if (_closed) throw StateError('Connection closed');
  }

  void _emit(Map<String, dynamic> m) {
    if (!_messages.isClosed) _messages.add(m);
  }

  void _publishTopic(String topic, Map<String, dynamic> msg) => _emit({'op': 'publish', 'topic': topic, 'msg': msg});

  /// Topics sent on their own, and how many world steps (20 per second) apart.
  static const _every = {'/odom': 1, '/tf': 1, '/scan': 2, '/amcl_pose': 10, '/battery_state': 20,
      '/collision_monitor_state': 2, '/camera/image_raw': 4, '/camera/depth/image_raw': 4, '/camera/camera_info': 4,
      '/camera/depth/camera_info': 4};
  /// Topics a real robot keeps for late subscribers (transient local): sent once when subscribed.
  static const _latched = {'/map', '/tf_static', '/robot_description', '/costmap_filter_info', '/speed_filter_info',
      '/plan'};

  Map<String, dynamic>? _message(String topic) => switch (topic) {
        '/map' => world.mapMessage(),
        '/scan' => world.scanMessage(),
        '/odom' => world.odomMessage(),
        '/tf' => world.tfMessage(),
        '/tf_static' => world.tfStaticMessage(),
        '/amcl_pose' => world.amclPoseMessage(),
        '/battery_state' => world.batteryMessage(),
        '/robot_description' => world.robotDescriptionMessage(),
        '/plan' => world.planMessage(),
        '/costmap_filter_info' => world.filterInfoMessage(keepout: true),
        '/speed_filter_info' => world.filterInfoMessage(keepout: false),
        '/collision_monitor_state' => world.collisionStateMessage(),
        '/camera/image_raw' => DemoCamera.colourImage(_cameraHeader(), _frame().rgb),
        '/camera/depth/image_raw' => DemoCamera.depthImage(_cameraHeader(), _frame().depth),
        '/camera/camera_info' || '/camera/depth/camera_info' => DemoCamera.info(_cameraHeader()),
        _ => null,
      };

  int _step = 0;
  int _pathSent = 0;
  late final _camera = DemoCamera(world);
  ({Uint8List rgb, Float32List depth})? _rendered;
  double _renderedAt = -1;

  /// The camera's view now; colour and depth of one step come from the same picture.
  ({Uint8List rgb, Float32List depth}) _frame() {
    if (_rendered == null || _renderedAt != world.elapsed) {
      _rendered = _camera.render();
      _renderedAt = world.elapsed;
    }
    return _rendered!;
  }

  Map<String, dynamic> _cameraHeader() => demoHeader(world.now(), 'camera_optical_frame');

  void _onTick(double dt) {
    if (_closed) return;
    _step++;
    // A new plan goes out when the planner makes one, as Nav2's /plan.
    if (_pathSent != world.navigator.pathVersion) {
      _pathSent = world.navigator.pathVersion;
      if (_subs.containsKey('/plan')) _publishTopic('/plan', world.planMessage());
    }
    for (final entry in _every.entries) {
      final ids = _subs[entry.key];
      if (ids == null || _step % entry.value != 0) continue;
      // One message goes to every subscriber of the topic, so the most eager one decides: no throttle if
      // any subscription asked for none, else the shortest interval (as rosbridge does per connection).
      final throttle = ids.values.reduce((a, b) => a < b ? a : b);
      final last = _lastSent[entry.key];
      if (throttle > 0 && last != null && (world.elapsed - last) * 1000 < throttle) continue;
      _lastSent[entry.key] = world.elapsed;
      final msg = _message(entry.key);
      if (msg != null) _publishTopic(entry.key, msg);
    }
  }

  static String _name(Object? topic) {
    final t = '$topic';
    return t.startsWith('/') ? t : '/$t';
  }

  // ---------------------------------------------------------------- rosbridge ops

  @override
  void send(Map<String, dynamic> message) {
    if (_closed) throw StateError('Connection closed');
    switch (message['op']) {
      case 'subscribe':
        final topic = _name(message['topic']);
        _subs.putIfAbsent(topic, () => {})[message['id']] = (message['throttle_rate'] as num?)?.toInt() ?? 0;
        // A new subscriber gets a latched topic (and the slow ones) right away, as from a real robot.
        if (_latched.contains(topic) || topic == '/amcl_pose' || topic == '/battery_state') {
          scheduleMicrotask(() {
            final msg = _closed || !_subs.containsKey(topic) ? null : _message(topic);
            if (msg != null) _publishTopic(topic, msg);
          });
        }
      case 'unsubscribe':
        final topic = _name(message['topic']);
        final ids = _subs[topic];
        if (ids == null) return;
        if (message['id'] == null) {
          ids.clear();
        } else {
          ids.remove(message['id']);
        }
        if (ids.isEmpty) _subs.remove(topic);
      case 'advertise' || 'unadvertise':
        break;
      case 'publish':
        _received(_name(message['topic']), message['msg']);
      case 'call_service':
        final id = message['id'], service = '${message['service']}';
        final args = message['args'];
        call(service, args is Map<String, dynamic> ? args : const {}).then(
          (values) => _emit({'op': 'service_response', 'id': id, 'service': service, 'values': values, 'result': true}),
          onError: (Object e) =>
              _emit({'op': 'service_response', 'id': id, 'service': service, 'values': '$e', 'result': false}),
        );
      case 'send_action_goal':
        _sendGoal(message);
      case 'cancel_action_goal':
        _goals.remove(message['id'])?.cancel();
      default:
        _emit({'op': 'status', 'level': 'error', 'msg': 'Unsupported operation ${message['op']}'});
    }
  }

  static double _num(Object? v) => v is num ? v.toDouble() : 0;

  /// Something published to the robot.
  void _received(String topic, Object? msg) {
    if (msg is! Map) return;
    switch (topic) {
      case '/cmd_vel':
        // Twist, or TwistStamped from a newer Nav2 / ros2_control setup. A person driving takes the
        // wheels from navigation for as long as the commands keep coming.
        final twist = msg['twist'] is Map ? msg['twist'] as Map : msg;
        final linear = twist['linear'], angular = twist['angular'];
        world.navigator.manualCommand();
        world.command(linear is Map ? _num(linear['x']) : 0, angular is Map ? _num(angular['z']) : 0);
      case '/goal_pose':
        final p = _pose2d(msg);
        if (p != null) world.navigator.start(DemoGoal(p.x, p.y, p.yaw));
      case '/keepout_filter_mask':
        world.navigator.setKeepout(_maskData(msg));
      case '/speed_filter_mask':
        world.navigator.setSpeed(_maskData(msg));
    }
  }

  static List<int>? _maskData(Map msg) {
    final info = msg['info'], data = msg['data'];
    if (info is! Map || data is! List || info['width'] != DemoWorld.width || info['height'] != DemoWorld.height) {
      return null;
    }
    return [for (final v in data) v is num ? v.toInt() : 0];
  }

  /// x, y and heading of a geometry_msgs/PoseStamped.
  static ({double x, double y, double yaw})? _pose2d(Object? stamped) {
    if (stamped is! Map) return null;
    final pose = stamped['pose'];
    if (pose is! Map || pose['position'] is! Map) return null;
    final p = pose['position'] as Map, q = pose['orientation'] is Map ? pose['orientation'] as Map : const {};
    final z = _num(q['z']), w = q.containsKey('w') ? _num(q['w']) : 1.0;
    return (x: _num(p['x']), y: _num(p['y']), yaw: 2 * math.atan2(z, w));
  }

  // ---------------------------------------------------------------- actions (Nav2)

  /// Running goals sent on this connection, by rosbridge id: something that can be canceled.
  final _goals = <Object?, _RunningGoal>{};

  void _feedback(Object? id, String action, Map<String, dynamic> values) {
    if (_goals.containsKey(id)) _emit({'op': 'action_feedback', 'id': id, 'action': action, 'values': values});
  }

  void _result(Object? id, String action, int status, Map<String, dynamic> values) {
    _goals.remove(id);
    _emit({'op': 'action_result', 'id': id, 'action': action, 'status': status, 'values': values, 'result': true});
  }

  void _sendGoal(Map<String, dynamic> message) {
    final id = message['id'], action = _name(message['action']);
    final args = message['args'] is Map ? message['args'] as Map : const {};
    switch (action) {
      case '/navigate_to_pose':
        final p = _pose2d(args['pose']);
        if (p == null) {
          _emit({'op': 'status', 'level': 'error', 'id': id, 'msg': 'NavigateToPose needs a pose'});
          return;
        }
        final goal = DemoGoal(p.x, p.y, p.yaw,
            onProgress: (g) => _feedback(id, action, world.navigationFeedback(g)),
            onEnd: (g, end, reason) => _result(id, action, end.code,
                {'error_code': end == DemoGoalEnd.aborted ? 1 : 0, 'error_msg': reason}));
        _goals[id] = _RunningGoal(() => world.navigator.cancel(goal));
        world.navigator.start(goal);
      case '/follow_waypoints':
        final poses = [for (final p in (args['poses'] as List? ?? const [])) ?_pose2d(p)];
        final patrol = _Patrol(world.navigator, poses,
            onWaypoint: (i) => _feedback(id, action, {'current_waypoint': i}),
            onEnd: (canceled, missed) {
              if (!canceled && missed.isEmpty && poses.length >= 2) world.patrolsFinished++;
            },
            onFinished: (canceled, missed) => _result(id, action,
                canceled ? DemoGoalEnd.canceled.code : DemoGoalEnd.succeeded.code,
                {'missed_waypoints': [for (final i in missed) {'index': i, 'error_code': 1}], 'error_code': 0,
                  'error_msg': ''}));
        _goals[id] = _RunningGoal(patrol.cancel);
        patrol.next();
      default:
        _emit({'op': 'status', 'level': 'error', 'id': id, 'msg': 'The demo robot has no action server $action'});
    }
  }

  // ---------------------------------------------------------------- services

  static const _nodes = ['/amcl', '/bt_navigator', '/controller_server', '/demo_robot',
      '/global_costmap/global_costmap', '/keepout_filter_info', '/map_server', '/planner_server',
      '/robot_state_publisher', '/rosapi', '/rosbridge_websocket', '/speed_filter_info', '/waypoint_follower'];
  static const _services = {
    '/reinitialize_global_localization': 'std_srvs/srv/Empty',
    '/navigate_to_pose/_action/cancel_goal': 'action_msgs/srv/CancelGoal',
    '/follow_waypoints/_action/cancel_goal': 'action_msgs/srv/CancelGoal',
    '/robot_state_publisher/get_parameters': 'rcl_interfaces/srv/GetParameters',
    '/rosapi/action_servers': 'rosapi_msgs/srv/GetActionServers',
    '/rosapi/get_ros_version': 'rosapi_msgs/srv/GetROSVersion',
    '/rosapi/get_time': 'rosapi_msgs/srv/GetTime',
    '/rosapi/interfaces': 'rosapi_msgs/srv/Interfaces',
    '/rosapi/message_details': 'rosapi_msgs/srv/MessageDetails',
    '/rosapi/node_details': 'rosapi_msgs/srv/NodeDetails',
    '/rosapi/nodes': 'rosapi_msgs/srv/Nodes',
    '/rosapi/publishers': 'rosapi_msgs/srv/Publishers',
    '/rosapi/service_type': 'rosapi_msgs/srv/ServiceType',
    '/rosapi/services': 'rosapi_msgs/srv/Services',
    '/rosapi/subscribers': 'rosapi_msgs/srv/Subscribers',
    '/rosapi/topic_type': 'rosapi_msgs/srv/TopicType',
    '/rosapi/topics': 'rosapi_msgs/srv/Topics',
  };

  @override
  Future<Map<String, dynamic>> call(String service, [Map<String, dynamic> args = const {}]) async {
    await ready;
    final name = _name(service);
    final topic = _name(args['topic']);
    switch (name) {
      case '/rosapi/topics':
        final names = demoTopicTypes.keys.toList()..sort();
        return {'topics': names, 'types': [for (final n in names) demoTopicTypes[n]]};
      case '/rosapi/topic_type':
        return {'type': demoTopicTypes[topic] ?? ''};
      case '/rosapi/nodes':
        return {'nodes': _nodes};
      case '/rosapi/services':
        return {'services': _services.keys.toList()};
      case '/rosapi/service_type':
        return {'type': _services[_name(args['service'])] ?? ''};
      case '/rosapi/action_servers':
        return {'action_servers': demoActionServers};
      case '/rosapi/get_ros_version':
        return {'version': 2, 'distro': 'jazzy'};
      case '/rosapi/get_time':
        final us = world.now().microsecondsSinceEpoch;
        return {'time': {'sec': us ~/ 1000000, 'nanosec': (us % 1000000) * 1000}};
      case '/rosapi/publishers':
        return {'publishers': demoPublishers[topic] ?? const <String>[]};
      case '/rosapi/subscribers':
        return {'subscribers': demoSubscribers[topic] ?? const <String>[]};
      case '/rosapi/node_details':
        final node = '${args['node']}';
        return {
          'publishing': [for (final e in demoPublishers.entries) if (e.value.contains(node)) e.key],
          'subscribing': [for (final e in demoSubscribers.entries) if (e.value.contains(node)) e.key],
          'services': [for (final s in _services.keys) if (s.startsWith('$node/')) s],
        };
      case '/rosapi/interfaces':
        return {'interfaces': ((await (_interfaces ??= _loadInterfaces())).allInterfaces.toList())..sort()};
      case '/rosapi/message_details':
        return {'typedefs': rosapiTypedefs(await (_interfaces ??= _loadInterfaces()), '${args['type']}')};
      case '/robot_state_publisher/get_parameters':
        return {
          'values': [
            {'type': 4, 'string_value': demoUrdf},
          ],
        };
      case '/reinitialize_global_localization':
        return {};
      case '/navigate_to_pose/_action/cancel_goal' || '/follow_waypoints/_action/cancel_goal':
        for (final g in _goals.values.toList()) {
          g.cancel();
        }
        world.navigator.cancel();
        return {'return_code': 0, 'goals_canceling': const <Object>[]};
    }
    throw StateError('The demo robot has no service $name');
  }

  @override
  void close() {
    if (_closed) return;
    _closed = true;
    _ticks.cancel();
    world.detach();
    _messages.close();
  }
}

class _RunningGoal {
  _RunningGoal(this.cancel);
  final void Function() cancel;
}

/// Nav2's waypoint follower: one NavigateToPose after another; a stop it cannot reach is noted as missed
/// and the patrol goes on (Nav2's default).
class _Patrol {
  _Patrol(this.navigator, this.stops, {required this.onWaypoint, required void Function(bool, List<int>) onEnd,
      required void Function(bool, List<int>) onFinished})
      : onEnd = ((canceled, missed) {
          onEnd(canceled, missed);
          onFinished(canceled, missed);
        });
  final DemoNavigator navigator;
  final List<({double x, double y, double yaw})> stops;
  final void Function(int index) onWaypoint;
  final void Function(bool canceled, List<int> missed) onEnd;
  final _missed = <int>[];
  int _index = -1;
  DemoGoal? _current;
  bool _over = false;

  void next() {
    if (_over) return;
    _index++;
    if (_index >= stops.length) {
      _over = true;
      onEnd(false, _missed);
      return;
    }
    onWaypoint(_index);
    final s = stops[_index];
    final goal = _current = DemoGoal(s.x, s.y, s.yaw, onEnd: (g, end, _) {
      if (_over || g != _current) return;
      switch (end) {
        case DemoGoalEnd.succeeded:
          next();
        case DemoGoalEnd.aborted:
          _missed.add(_index);
          next();
        case DemoGoalEnd.canceled:
          _over = true;
          onEnd(true, _missed);
      }
    });
    navigator.start(goal);
  }

  void cancel() {
    if (_over) return;
    _over = true;
    final g = _current;
    if (g != null) navigator.cancel(g);
    onEnd(true, _missed);
  }
}
