import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_language.dart';

/// A short tip shown the first time a screen opens, until the person closes it ("Got it"). Kept per [id] on the phone.
class FirstTip extends StatefulWidget {
  const FirstTip({super.key, required this.id, required this.text, this.icon = Icons.lightbulb_outline});
  /// Off in widget tests (test/flutter_test_config.dart) unless a test is about the tips.
  static bool enabled = true;
  final String id, text;
  final IconData icon;

  @override
  State<FirstTip> createState() => _FirstTipState();
}

class _FirstTipState extends State<FirstTip> {
  bool _show = false;
  String get _key => 'tip_seen_${widget.id}';

  @override
  void initState() {
    super.initState();
    if (!FirstTip.enabled) return;
    SharedPreferences.getInstance().then((prefs) {
      if (mounted && prefs.getBool(_key) != true) setState(() => _show = true);
    }).catchError((_) {});
  }

  void _close() {
    setState(() => _show = false);
    SharedPreferences.getInstance().then((prefs) => prefs.setBool(_key, true)).catchError((_) => true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    return Material(key: Key('tip-${widget.id}'), color: cs.secondaryContainer, elevation: 3,
      borderRadius: BorderRadius.circular(14),
      child: Padding(padding: const EdgeInsets.fromLTRB(14, 10, 6, 6), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(widget.icon, color: cs.onSecondaryContainer),
            const SizedBox(width: 10),
            Expanded(child: Text(widget.text, style: TextStyle(color: cs.onSecondaryContainer))),
          ]),
          Align(alignment: Alignment.centerRight, child: TextButton(key: Key('tip-${widget.id}-close'),
              onPressed: _close, child: Text(context.strings.gotIt))),
        ])));
  }
}
