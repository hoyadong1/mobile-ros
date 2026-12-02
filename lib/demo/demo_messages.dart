import 'dart:math' as math;

import 'demo_camera.dart';
import 'demo_navigation.dart';
import 'demo_world.dart';

/// The demo robot's topics as a TurtleBot3 with Nav2 on ROS 2 Jazzy would name and type them.
const demoTopicTypes = <String, String>{
  '/map': 'nav_msgs/msg/OccupancyGrid',
  '/scan': 'sensor_msgs/msg/LaserScan',
  '/odom': 'nav_msgs/msg/Odometry',
  '/tf': 'tf2_msgs/msg/TFMessage',
  '/tf_static': 'tf2_msgs/msg/TFMessage',
  '/amcl_pose': 'geometry_msgs/msg/PoseWithCovarianceStamped',
  '/battery_state': 'sensor_msgs/msg/BatteryState',
  '/cmd_vel': 'geometry_msgs/msg/Twist',
  '/initialpose': 'geometry_msgs/msg/PoseWithCovarianceStamped',
  '/goal_pose': 'geometry_msgs/msg/PoseStamped',
  '/robot_description': 'std_msgs/msg/String',
  '/plan': 'nav_msgs/msg/Path',
  '/costmap_filter_info': 'nav2_msgs/msg/CostmapFilterInfo',
  '/speed_filter_info': 'nav2_msgs/msg/CostmapFilterInfo',
  '/keepout_filter_mask': 'nav_msgs/msg/OccupancyGrid',
  '/speed_filter_mask': 'nav_msgs/msg/OccupancyGrid',
  '/collision_monitor_state': 'nav2_msgs/msg/CollisionMonitorState',
  '/camera/image_raw': 'sensor_msgs/msg/Image',
  '/camera/camera_info': 'sensor_msgs/msg/CameraInfo',
  '/camera/depth/image_raw': 'sensor_msgs/msg/Image',
  '/camera/depth/camera_info': 'sensor_msgs/msg/CameraInfo',
};

/// Nav2's action servers on the demo robot.
const demoActionServers = ['/follow_waypoints', '/navigate_to_pose'];

/// Who publishes and who listens, for the topic explorer and node details.
const demoPublishers = <String, List<String>>{
  '/map': ['/map_server'],
  '/scan': ['/demo_robot'],
  '/odom': ['/demo_robot'],
  '/tf': ['/demo_robot', '/amcl'],
  '/tf_static': ['/robot_state_publisher'],
  '/amcl_pose': ['/amcl'],
  '/battery_state': ['/demo_robot'],
  '/robot_description': ['/robot_state_publisher'],
  '/plan': ['/planner_server'],
  '/costmap_filter_info': ['/keepout_filter_info'],
  '/speed_filter_info': ['/speed_filter_info'],
  '/collision_monitor_state': ['/collision_monitor'],
  '/camera/image_raw': ['/camera'],
  '/camera/camera_info': ['/camera'],
  '/camera/depth/image_raw': ['/camera'],
  '/camera/depth/camera_info': ['/camera'],
};
const demoSubscribers = <String, List<String>>{
  '/cmd_vel': ['/demo_robot'],
  '/initialpose': ['/amcl'],
  '/goal_pose': ['/bt_navigator'],
  '/scan': ['/amcl'],
  '/map': ['/amcl', '/global_costmap/global_costmap'],
  '/keepout_filter_mask': ['/global_costmap/global_costmap'],
  '/speed_filter_mask': ['/controller_server'],
  '/costmap_filter_info': ['/global_costmap/global_costmap'],
  '/speed_filter_info': ['/controller_server'],
};

/// The robot's name in its URDF (shown as the robot's name in the app).
const demoRobotName = 'demo_turtlebot';
const demoUrdf = '<?xml version="1.0"?><robot name="$demoRobotName"><link name="base_footprint"/>'
    '<link name="base_link"/><link name="base_scan"/></robot>';

Map<String, dynamic> _stamp(DateTime t) {
  final us = t.microsecondsSinceEpoch;
  return {'sec': us ~/ 1000000, 'nanosec': (us % 1000000) * 1000};
}

Map<String, dynamic> demoHeader(DateTime t, String frame) => _header(t, frame);

Map<String, dynamic> _header(DateTime t, String frame) => {'stamp': _stamp(t), 'frame_id': frame};

Map<String, dynamic> _quat(double yaw) =>
    {'x': 0.0, 'y': 0.0, 'z': math.sin(yaw / 2), 'w': math.cos(yaw / 2)};

Map<String, dynamic> _pose(double x, double y, double yaw) => {
      'position': {'x': x, 'y': y, 'z': 0.0},
      'orientation': _quat(yaw),
    };

Map<String, dynamic> _transform(DateTime t, String parent, String child, double x, double y, double z, double yaw) => {
      'header': _header(t, parent),
      'child_frame_id': child,
      'transform': {
        'translation': {'x': x, 'y': y, 'z': z},
        'rotation': _quat(yaw),
      },
    };

/// Message builders, each reading the world as it is now.
extension DemoMessages on DemoWorld {
  Map<String, dynamic> mapMessage() {
    final t = now();
    return {
      'header': _header(t, 'map'),
      'info': {
        'map_load_time': _stamp(t),
        'resolution': DemoWorld.resolution,
        'width': DemoWorld.width,
        'height': DemoWorld.height,
        'origin': _pose(DemoWorld.originX, DemoWorld.originY, 0),
      },
      'data': grid.toList(growable: false),
    };
  }

  Map<String, dynamic> scanMessage() => {
        'header': _header(now(), 'base_scan'),
        'angle_min': -math.pi,
        'angle_max': math.pi - 2 * math.pi / DemoWorld.scanBeams,
        'angle_increment': 2 * math.pi / DemoWorld.scanBeams,
        'time_increment': 0.0,
        'scan_time': 0.1,
        'range_min': DemoWorld.scanRangeMin,
        'range_max': DemoWorld.scanRangeMax,
        // rosbridge sends a missing return (inf) as null.
        'ranges': scan(),
        'intensities': const <double>[],
      };

  /// Odometry starts where the robot started (odom frame), as on a real robot.
  Map<String, dynamic> odomMessage() {
    final o = odomPose;
    return {
      'header': _header(now(), 'odom'),
      'child_frame_id': 'base_footprint',
      'pose': {'pose': _pose(o.x, o.y, o.yaw), 'covariance': List<double>.filled(36, 0)},
      'twist': {
        'twist': {
          'linear': {'x': linear, 'y': 0.0, 'z': 0.0},
          'angular': {'x': 0.0, 'y': 0.0, 'z': angular},
        },
        'covariance': List<double>.filled(36, 0),
      },
    };
  }

  /// The robot in the odom frame: the map pose seen from the start pose.
  ({double x, double y, double yaw}) get odomPose {
    const s = DemoWorld.start;
    final dx = x - s.x, dy = y - s.y, c = math.cos(-s.yaw), si = math.sin(-s.yaw);
    return (x: dx * c - dy * si, y: dx * si + dy * c, yaw: yaw - s.yaw);
  }

  Map<String, dynamic> tfMessage() {
    final t = now();
    final o = odomPose;
    const s = DemoWorld.start;
    return {
      'transforms': [
        _transform(t, 'map', 'odom', s.x, s.y, 0, s.yaw),
        _transform(t, 'odom', 'base_footprint', o.x, o.y, 0, o.yaw),
      ],
    };
  }

  Map<String, dynamic> tfStaticMessage() {
    final t = now();
    return {
      'transforms': [
        _transform(t, 'base_footprint', 'base_link', 0, 0, 0.010, 0),
        _transform(t, 'base_link', 'base_scan', DemoWorld.scanOffsetX, 0, DemoWorld.scanHeight, 0),
        _transform(t, 'base_link', 'camera_link', DemoCamera.mountX, 0, DemoCamera.mountZ, 0),
        // The optical frame: z forward, x right, y down.
        {
          'header': _header(t, 'camera_link'),
          'child_frame_id': 'camera_optical_frame',
          'transform': {
            'translation': {'x': 0.0, 'y': 0.0, 'z': 0.0},
            'rotation': {'x': -0.5, 'y': 0.5, 'z': -0.5, 'w': 0.5},
          },
        },
      ],
    };
  }

  Map<String, dynamic> collisionStateMessage() =>
      {'action_type': collisionAction, 'polygon_name': collisionPolygon};

  Map<String, dynamic> amclPoseMessage() {
    final cov = List<double>.filled(36, 0);
    cov[0] = cov[7] = 0.0025;
    cov[35] = 0.0007;
    return {
      'header': _header(now(), 'map'),
      'pose': {'pose': _pose(x, y, yaw), 'covariance': cov},
    };
  }

  Map<String, dynamic> batteryMessage() => {
        'header': _header(now(), 'base_link'),
        'voltage': 11.1 + 1.5 * battery,
        'temperature': 31.0,
        'current': -0.4 - 1.2 * linear.abs(),
        'charge': 1.8 * battery,
        'capacity': 0.0,
        'design_capacity': 1.8,
        'percentage': battery,
        'power_supply_status': 2, // discharging
        'power_supply_health': 1,
        'power_supply_technology': 3, // LiPo
        'present': true,
        'cell_voltage': const <double>[],
        'cell_temperature': const <double>[],
        'location': 'base',
        'serial_number': 'DEMO',
      };

  Map<String, dynamic> robotDescriptionMessage() => {'data': demoUrdf};

  Map<String, dynamic> planMessage() {
    final t = now();
    return {
      'header': _header(t, 'map'),
      'poses': [
        for (final p in navigator.lastPath) {'header': _header(t, 'map'), 'pose': _pose(p.x, p.y, 0)},
      ],
    };
  }

  /// Nav2's costmap filter info (as from costmap_filter_info_server): where the masks go and how a mask
  /// cell is read. Keep-out: 100 = keep out. Speed: the cell is the speed percentage.
  Map<String, dynamic> filterInfoMessage({required bool keepout}) => {
        'header': _header(now(), 'map'),
        'type': keepout ? 0 : 1,
        'filter_mask_topic': keepout ? '/keepout_filter_mask' : '/speed_filter_mask',
        'base': 0.0,
        'multiplier': 1.0,
      };

  Map<String, dynamic> navigationFeedback(DemoGoal goal) {
    final t = now();
    final spent = elapsed - goal.started;
    final eta = goal.distanceLeft / DemoWorld.maxLinear;
    Map<String, dynamic> duration(double s) => {'sec': s.floor(), 'nanosec': ((s - s.floor()) * 1e9).round()};
    return {
      'current_pose': {'header': _header(t, 'map'), 'pose': _pose(x, y, yaw)},
      'navigation_time': duration(spent),
      'estimated_time_remaining': duration(eta),
      'number_of_recoveries': goal.recoveries,
      'distance_remaining': goal.distanceLeft,
    };
  }
}
