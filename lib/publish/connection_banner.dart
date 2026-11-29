import 'package:material_ui/material_ui.dart';
import '../app_language.dart';

/// Connecting, connected and loading topics, or connected: shown above the publish form until ready.
class ConnectionBanner extends StatelessWidget {
  const ConnectionBanner({
    super.key,
    required this.connected,
    required this.loadingTopics,
  });
  final bool connected;
  final bool loadingTopics;

  @override
  Widget build(BuildContext context) {
    final color = connected
        ? const Color(0xFF18865B)
        : Theme.of(context).colorScheme.error;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(connected ? Icons.wifi : Icons.wifi_off, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              connected
                  ? (loadingTopics
                        ? context.strings.connectedLoadingTopics
                        : context.strings.connectedToRobot)
                  : context.strings.connectingToRobot,
              style: TextStyle(color: color, fontWeight: FontWeight.w700),
            ),
          ),
          if (loadingTopics)
            SizedBox.square(
              dimension: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: color),
            ),
        ],
      ),
    );
  }
}
