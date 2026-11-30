#!/usr/bin/env python3
"""Nav2 parameters with keepout and speed filters, for the test robot (ros2_jazzy_sim.sh FILTERS=1).

    python3 sim_costmap_filters.py <nav2_params.yaml> <out.yaml>

Adds to the global costmap a KeepoutFilter (filter info on /costmap_filter_info) and a SpeedFilter (filter
info on /speed_filter_info, limits on /speed_limit, which the controller server follows). The filter info
servers are started by the simulation script; the masks themselves come from Mobile ROS (zones drawn on
the map), published on /keepout_filter_mask and /speed_filter_mask. A real robot is set up the same way,
usually with a map_server for each mask instead of the app.
"""
import sys
import yaml

src, dst = sys.argv[1], sys.argv[2]
with open(src) as f:
    params = yaml.safe_load(f)

costmap = params['global_costmap']['global_costmap']['ros__parameters']
plugins = list(costmap.get('plugins', []))
for name in ('keepout_filter', 'speed_filter'):
    if name not in plugins:
        plugins.append(name)
costmap['plugins'] = plugins
costmap['keepout_filter'] = {
    'plugin': 'nav2_costmap_2d::KeepoutFilter',
    'enabled': True,
    'filter_info_topic': '/costmap_filter_info',
}
costmap['speed_filter'] = {
    'plugin': 'nav2_costmap_2d::SpeedFilter',
    'enabled': True,
    'filter_info_topic': '/speed_filter_info',
    'speed_limit_topic': '/speed_limit',
}
params['controller_server']['ros__parameters']['speed_limit_topic'] = '/speed_limit'

with open(dst, 'w') as f:
    yaml.safe_dump(params, f, sort_keys=False)
print(f'wrote {dst}: global costmap plugins {plugins}')
