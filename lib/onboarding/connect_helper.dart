import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_language.dart';
import '../connect_page.dart' show ConnectMode;
import '../usage_stats.dart';

/// Step by step: what to install and start on the robot for each way of connecting, with commands to copy,
/// and what to check when a connection fails. Returns the chosen mode when the person goes on to connect.
class ConnectHelperPage extends StatefulWidget {
  const ConnectHelperPage({super.key, this.initial = ConnectMode.rosbridge, this.afterFailure = false,
      this.modes = ConnectMode.values});

  final ConnectMode initial;
  /// Opened from a failed connection: the checks come first.
  final bool afterFailure;
  /// The modes this platform offers.
  final List<ConnectMode> modes;

  @override
  State<ConnectHelperPage> createState() => _ConnectHelperPageState();
}

/// One thing to type on the robot.
typedef HelperCommand = ({String text, String? note});

/// The commands for [mode], in order (ROS 2 unless noted; `$ROS_DISTRO` is set by sourcing ROS).
List<HelperCommand> robotCommands(ConnectMode mode) => switch (mode) {
      ConnectMode.rosbridge => const [
          (text: r'sudo apt install ros-$ROS_DISTRO-rosbridge-suite', note: null),
          (text: 'ros2 launch rosbridge_server rosbridge_websocket_launch.xml', note: null),
        ],
      ConnectMode.foxglove => const [
          (text: r'sudo apt install ros-$ROS_DISTRO-foxglove-bridge', note: null),
          (text: 'ros2 launch foxglove_bridge foxglove_bridge_launch.xml', note: null),
        ],
      ConnectMode.zenoh => const [
          (text: r'sudo apt install ros-$ROS_DISTRO-rmw-zenoh-cpp', note: null),
          (text: 'ros2 run rmw_zenoh_cpp rmw_zenohd', note: null),
          (text: 'export RMW_IMPLEMENTATION=rmw_zenoh_cpp', note: 'zenohEnv'),
        ],
      ConnectMode.direct => const [
          (text: r'echo $ROS_DOMAIN_ID', note: 'domain'),
        ],
    };

/// The port the robot listens on for [mode], or null (direct DDS uses no fixed port).
int? robotPort(ConnectMode mode) => switch (mode) {
      ConnectMode.rosbridge => 9090,
      ConnectMode.foxglove => 8765,
      ConnectMode.zenoh => 7447,
      ConnectMode.direct => null,
    };

class _ConnectHelperPageState extends State<ConnectHelperPage> {
  late ConnectMode _mode = widget.modes.contains(widget.initial) ? widget.initial : widget.modes.first;

  @override
  void initState() {
    super.initState();
    UsageStats.instance.count('connect_help');
  }

  String _name(ConnectMode m) => switch (m) {
        ConnectMode.rosbridge => 'rosbridge',
        ConnectMode.direct => context.strings.direct,
        ConnectMode.zenoh => 'Zenoh',
        ConnectMode.foxglove => 'Foxglove',
      };

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(context.strings.copied), duration: const Duration(seconds: 1)));
  }

  Widget _command(String text, {String? key}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      key: key == null ? null : Key(key),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(10)),
      child: Row(children: [
        Expanded(child: SelectableText(text, style: const TextStyle(fontFamily: 'monospace', fontSize: 13))),
        IconButton(tooltip: context.strings.copy, icon: const Icon(Icons.copy, size: 18), onPressed: () => _copy(text)),
      ]),
    );
  }

  Widget _step(int n, String title, List<Widget> body) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(radius: 13, child: Text('$n', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
            ...body,
          ])),
        ]),
      );

  Widget _checks() {
    final s = context.strings, port = robotPort(_mode);
    final items = [
      s.helperCheckNetwork,
      s.helperCheckAddress,
      s.helperCheckRunning,
      if (port != null) s.helperCheckFirewall('$port'),
      if (_mode == ConnectMode.direct) s.helperCheckDomain,
    ];
    return Card(key: const Key('helper-checks'), margin: const EdgeInsets.only(bottom: 18),
      color: widget.afterFailure ? Theme.of(context).colorScheme.errorContainer : null,
      child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(widget.afterFailure ? s.helperChecksAfterFailure : s.helperChecksTitle,
            style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 8),
        for (final item in items) Padding(padding: const EdgeInsets.only(top: 6), child: Row(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.check_circle_outline, size: 18)),
            const SizedBox(width: 8),
            Expanded(child: Text(item)),
          ])),
        if (port != null) _command('sudo ufw allow $port/tcp'),
      ])));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.strings;
    final port = robotPort(_mode);
    final commands = robotCommands(_mode);
    var n = 0;
    return Scaffold(
      appBar: AppBar(title: Text(s.helperTitle)),
      body: SafeArea(child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          Text(s.helperIntro, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in widget.modes)
              ChoiceChip(key: Key('helper-mode-${m.name}'), label: Text(_name(m)), selected: m == _mode,
                  onSelected: (_) => setState(() => _mode = m)),
          ]),
          const SizedBox(height: 8),
          Text(switch (_mode) {
            ConnectMode.rosbridge => s.modeExplRosbridge,
            ConnectMode.direct => s.modeExplDirect,
            ConnectMode.zenoh => s.modeExplZenoh,
            ConnectMode.foxglove => s.modeExplFoxglove,
          }, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 13)),
          const SizedBox(height: 16),
          if (widget.afterFailure) _checks(),
          _step(++n, s.helperStepRos, [Text(s.helperStepRosBody)]),
          if (_mode == ConnectMode.direct)
            _step(++n, s.helperStepDirect, [Text(s.helperStepDirectBody), _command(commands.first.text, key: 'helper-command-0')])
          else ...[
            _step(++n, s.helperStepInstall, [_command(commands[0].text, key: 'helper-command-0')]),
            _step(++n, s.helperStepStart, [
              for (var i = 1; i < commands.length; i++) ...[
                if (commands[i].note == 'zenohEnv') Padding(padding: const EdgeInsets.only(top: 8), child: Text(s.helperZenohEnv)),
                _command(commands[i].text, key: 'helper-command-$i'),
              ],
              if (_mode == ConnectMode.rosbridge) Padding(padding: const EdgeInsets.only(top: 8),
                  child: Text(s.helperRos1, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12))),
            ]),
          ],
          _step(++n, s.helperStepAddress, [
            Text(port == null ? s.helperStepAddressDirect : s.helperStepAddressBody('$port')),
            if (port != null) _command('hostname -I'),
          ]),
          if (!widget.afterFailure) _checks(),
          FilledButton.icon(key: const Key('helper-done'), onPressed: () => Navigator.pop(context, _mode),
              icon: const Icon(Icons.arrow_forward), label: Text(s.helperDone)),
        ]),
      ))),
    );
  }
}
