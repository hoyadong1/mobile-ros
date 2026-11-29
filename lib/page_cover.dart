import 'package:material_ui/material_ui.dart';

/// Tells a page's widgets when another full page covers it and when it is shown again. Dialogs and
/// bottom sheets do not count: the page stays visible behind them.
///
/// Live views use it to stop their robot subscriptions while nobody can see them. The home map, for one,
/// kept /tf, /odom and /map coming (about 50 KB/s on a TurtleBot3) under the map screen, which opens its
/// own connection to the same topics; over remote access both were metered.
final pageCoverObserver = RouteObserver<PageRoute<dynamic>>();
