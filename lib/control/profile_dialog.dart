import 'package:material_ui/material_ui.dart';
import '../app_language.dart';
import '../arm.dart';
import '../mjpeg.dart';
import '../robot_profile.dart';
import 'drive_type_picker.dart';

/// The driving screen's settings: drive type and limits, command and camera topics or streams, the arm,
/// and the topics the screen reads. Returns the edited profile.
class ProfileDialog extends StatefulWidget {
  const ProfileDialog({super.key, required this.initial, required this.host,
    this.autoOdom = '/odom', this.autoJointStates = '/joint_states'});
  final RobotProfile initial;
  final String host;
  final String autoOdom, autoJointStates;

  @override
  State<ProfileDialog> createState() => _ProfileDialogState();
}

class _ProfileDialogState extends State<ProfileDialog> {
  final _form = GlobalKey<FormState>();
  late RobotProfile p = widget.initial;
  late final _topic = TextEditingController(text: p.commandTopic);
  late final _camera = TextEditingController(text: p.cameraTopic);
  late final _rtsp = TextEditingController(text: p.rtspUrl);
  late final _mjpeg = TextEditingController(
      text: p.mjpegUrl.isNotEmpty ? p.mjpegUrl : webVideoServerUrl(widget.host, p.cameraTopic));
  late bool _armEnabled = p.arm != null;
  late final _trajectory = TextEditingController(text: p.arm?.trajectoryTopic ?? '/arm_controller/joint_trajectory');
  late final _gripperAction = TextEditingController(text: p.arm?.gripperAction ?? '');
  late final _odom = TextEditingController(text: p.odomTopic);
  late final _jointStates = TextEditingController(text: p.jointStatesTopic);

  /// Empty is allowed (automatic); otherwise a topic name.
  String? _optionalTopicError(String? v) => (v?.trim() ?? '').isEmpty ? null : _topicError(v);

  String? _topicError(String? v) {
    final t = v?.trim() ?? '';
    return t.isEmpty || !t.startsWith('/') || t.contains(RegExp(r'\s')) ? context.strings.enterTopic : null;
  }

  @override
  void dispose() {
    _topic.dispose(); _camera.dispose(); _rtsp.dispose(); _mjpeg.dispose(); _trajectory.dispose(); _gripperAction.dispose();
    _odom.dispose(); _jointStates.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.strings.robotSettings),
      content: SizedBox(width: 560, child: Form(key: _form, child: SingleChildScrollView(
        // Room above the first field, or its floating label is clipped by the scroll view.
        padding: const EdgeInsets.only(top: 8),
        child: Column(
        mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          DropdownButtonFormField<DriveType>(
            isExpanded: true, itemHeight: null,
            key: const Key('settings-drive'),
            initialValue: p.drive,
            decoration: InputDecoration(labelText: context.strings.howRobotMovesLabel),
            items: [for (final d in DriveType.values) DropdownMenuItem(value: d, child: Text(driveTypeName(context.strings, d)))],
            onChanged: (d) => setState(() {
              if (d == null) return;
              p = p.copyWith(drive: d, maxLinear: RobotProfile.defaultMaxLinear(d));
              _topic.text = RobotProfile.defaultCommandTopic(d);
              if (d == DriveType.none) _armEnabled = true;
            }),
          ),
          const SizedBox(height: 12),
          if (p.drive != DriveType.none)
            TextFormField(key: const Key('settings-command-topic'), controller: _topic, validator: _topicError,
              decoration: InputDecoration(labelText: context.strings.commandTopic, helperText: p.commandType, helperMaxLines: 2)),
          SwitchListTile(
            key: const Key('settings-arm'), contentPadding: EdgeInsets.zero,
            title: Text(context.strings.robotArm), subtitle: Text(context.strings.robotArmHint),
            value: _armEnabled,
            onChanged: p.drive == DriveType.none ? null : (v) => setState(() => _armEnabled = v),
          ),
          if (_armEnabled) ...[
            TextFormField(key: const Key('settings-arm-topic'), controller: _trajectory, validator: _topicError,
              decoration: InputDecoration(labelText: context.strings.armTopic, helperText: 'trajectory_msgs/JointTrajectory')),
            const SizedBox(height: 12),
            TextFormField(controller: _gripperAction,
              decoration: InputDecoration(labelText: context.strings.gripperAction, helperText: 'control_msgs/GripperCommand')),
            const SizedBox(height: 12),
            TextFormField(key: const Key('settings-joint-states-topic'), controller: _jointStates,
              validator: _optionalTopicError,
              decoration: InputDecoration(labelText: context.strings.jointStatesTopic, helperText: 'sensor_msgs/JointState',
                hintText: context.strings.autoTopic(widget.autoJointStates), floatingLabelBehavior: FloatingLabelBehavior.always)),
          ],
          if (p.drive != DriveType.none && p.drive != DriveType.aerial) ...[
            const SizedBox(height: 12),
            TextFormField(key: const Key('settings-odom-topic'), controller: _odom, validator: _optionalTopicError,
              decoration: InputDecoration(labelText: context.strings.odomTopic, helperText: context.strings.odomHelper, helperMaxLines: 2,
                hintText: context.strings.autoTopic(widget.autoOdom), floatingLabelBehavior: FloatingLabelBehavior.always)),
          ],
          const SizedBox(height: 12),
          DropdownButtonFormField<CameraSource>(
            isExpanded: true, itemHeight: null,
            initialValue: p.cameraSource,
            decoration: InputDecoration(labelText: context.strings.camera),
            items: [
              DropdownMenuItem(value: CameraSource.rosImage, child: Text(context.strings.camRos)),
              DropdownMenuItem(value: CameraSource.rtsp, child: Text(context.strings.camRtsp)),
              const DropdownMenuItem(value: CameraSource.mjpeg, child: Text('MJPEG (web_video_server)')),
              DropdownMenuItem(value: CameraSource.none, child: Text(context.strings.camNone)),
            ],
            onChanged: (v) => setState(() => p = p.copyWith(cameraSource: v)),
          ),
          if (p.cameraSource == CameraSource.rosImage) ...[
            const SizedBox(height: 12),
            TextFormField(key: const Key('settings-camera-topic'), controller: _camera, validator: _topicError,
              decoration: InputDecoration(labelText: context.strings.cameraTopicLabel)),
          ],
          if (p.cameraSource == CameraSource.rtsp) ...[
            const SizedBox(height: 12),
            TextFormField(controller: _rtsp, decoration: const InputDecoration(labelText: 'RTSP URL'),
              validator: (v) {
                final uri = Uri.tryParse(v?.trim() ?? '');
                return uri == null || uri.scheme != 'rtsp' || uri.host.isEmpty ? context.strings.enterRtsp : null;
              }),
          ],
          if (p.cameraSource == CameraSource.mjpeg) ...[
            const SizedBox(height: 12),
            TextFormField(key: const Key('settings-mjpeg-url'), controller: _mjpeg,
              decoration: const InputDecoration(labelText: 'MJPEG URL (http://robot:8080/stream?topic=...)'),
              validator: (v) {
                final uri = Uri.tryParse(v?.trim() ?? '');
                return uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty
                    ? context.strings.enterHttp : null;
              }),
          ],
          const SizedBox(height: 16),
          Text(context.strings.topSpeed(p.maxLinear.toStringAsFixed(1))),
          Slider(value: p.maxLinear, min: 0.1, max: 3.0, divisions: 29,
            onChanged: (v) => setState(() => p = p.copyWith(maxLinear: v))),
          if (p.drive == DriveType.ackermann) ...[
            Text(context.strings.maxSteering((p.maxSteering * 57.2958).toStringAsFixed(0))),
            Slider(value: p.maxSteering, min: 0.1, max: 0.8, divisions: 14,
              onChanged: (v) => setState(() => p = p.copyWith(maxSteering: v))),
          ] else ...[
            Text(context.strings.maxTurnRate(p.maxAngular.toStringAsFixed(1))),
            Slider(value: p.maxAngular, min: 0.2, max: 3.0, divisions: 14,
              onChanged: (v) => setState(() => p = p.copyWith(maxAngular: v))),
          ],
        ])))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.strings.cancel)),
        FilledButton(key: const Key('settings-save'), onPressed: () {
          if (!_form.currentState!.validate()) return;
          final arm = _armEnabled
              ? (p.arm ?? const ArmConfig(trajectoryTopic: '')).copyWith(
                  trajectoryTopic: _trajectory.text.trim(), gripperAction: _gripperAction.text.trim())
              : null;
          Navigator.pop(context, p.copyWith(commandTopic: _topic.text.trim(), cameraTopic: _camera.text.trim(),
            rtspUrl: _rtsp.text.trim(), mjpegUrl: _mjpeg.text.trim(), arm: arm, clearArm: arm == null,
            odomTopic: _odom.text.trim(), jointStatesTopic: _jointStates.text.trim()));
        }, child: Text(context.strings.save)),
      ],
    );
  }
}
