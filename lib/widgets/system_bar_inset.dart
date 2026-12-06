import 'package:material_ui/material_ui.dart';

/// Keeps every screen above the system navigation bar. The app draws edge to edge, and a list with its own
/// padding does not add the bar's height, so its last item (or a button) sat under a tablet's task bar
/// (seen on the incident records). The bar's strip shows the screen's background instead. A screen that hides
/// the bar (driving, immersive) has no bottom inset and stays full height.
class SystemBarInset extends StatelessWidget {
  const SystemBarInset({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: Theme.of(context).scaffoldBackgroundColor,
        child: SafeArea(top: false, left: false, right: false, maintainBottomViewPadding: true, child: child),
      );
}
