import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../dds/custom_interfaces.dart';
import '../dds/ros_interfaces.dart';
import '../ros_connection.dart';
import 'demo_messages.dart';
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
  static const _every = {'/odom': 1, '/tf': 1, '/scan': 2, '/amcl_pose': 10, '/battery_state': 20};
  /// Topics a real robot keeps for late subscribers (transient local): sent once when subscribed.
  static const _latched = {'/map', '/tf_static', '/robot_description'};

  Map<String, dynamic>? _message(String topic) => switch (topic) {
        '/map' => world.mapMessage(),
        '/scan' => world.scanMessage(),
        '/odom' => world.odomMessage(),
        '/tf' => world.tfMessage(),
        '/tf_static' => world.tfStaticMessage(),
        '/amcl_pose' => world.amclPoseMessage(),
        '/battery_state' => world.batteryMessage(),
        '/robot_description' => world.robotDescriptionMessage(),
        _ => null,
      };

  int _step = 0;

  void _onTick(double dt) {
    if (_closed) return;
    _step++;
    for (final entry in _every.entries) {
      final ids = _subs[entry.key];
      if (ids == null || _step % entry.value != 0) continue;
      final throttle = ids.values.fold<int>(0, (a, b) => a == 0 ? b : (b == 0 ? a : (a < b ? a : b)));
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
        _emit({'op': 'status', 'level': 'error', 'id': message['id'],
            'msg': 'The demo robot has no action server ${message['action']}'});
      case 'cancel_action_goal':
        break;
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
        // Twist, or TwistStamped from a newer Nav2 / ros2_control setup.
        final twist = msg['twist'] is Map ? msg['twist'] as Map : msg;
        final linear = twist['linear'], angular = twist['angular'];
        world.command(linear is Map ? _num(linear['x']) : 0, angular is Map ? _num(angular['z']) : 0);
    }
  }

  // ---------------------------------------------------------------- services

  static const _nodes = ['/amcl', '/demo_robot', '/map_server', '/robot_state_publisher', '/rosapi',
      '/rosbridge_websocket'];
  static const _services = {
    '/reinitialize_global_localization': 'std_srvs/srv/Empty',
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
        return {'action_servers': const <String>[]};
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
