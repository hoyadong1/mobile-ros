import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Drag and pinch for a map that sits inside a scrolling page (the workspace's home map). A plain scale
/// recogniser waits for a longer move than the page's vertical scroll does, so an up-or-down drag on the map
/// scrolled the page instead (seen on a tablet). This one claims the touch as soon as the finger moves a
/// little on the map; a tap that does not move still reaches [onTapUp] and the widgets around it.
class MapGestures extends StatelessWidget {
  const MapGestures({super.key, required this.child, this.onScaleStart, this.onScaleUpdate, this.onTapUp});

  final Widget child;
  final GestureScaleStartCallback? onScaleStart;
  final GestureScaleUpdateCallback? onScaleUpdate;
  final GestureTapUpCallback? onTapUp;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          if (onScaleStart != null || onScaleUpdate != null)
            _ClaimingScaleRecognizer: GestureRecognizerFactoryWithHandlers<_ClaimingScaleRecognizer>(
              _ClaimingScaleRecognizer.new,
              (r) => r
                ..onStart = onScaleStart
                ..onUpdate = onScaleUpdate),
          if (onTapUp != null)
            TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
              TapGestureRecognizer.new, (r) => r.onTapUp = onTapUp),
        },
        child: child,
      );
}

/// A scale recogniser that wins the gesture arena once a finger has moved half a touch slop.
class _ClaimingScaleRecognizer extends ScaleGestureRecognizer {
  final _downAt = <int, Offset>{};
  bool _claimed = false;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_downAt.isEmpty) _claimed = false;
    _downAt[event.pointer] = event.position;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    super.handleEvent(event);
    if (event is PointerMoveEvent && !_claimed) {
      final start = _downAt[event.pointer];
      if (start != null && (event.position - start).distance > kTouchSlop / 2) {
        _claimed = true;
        resolve(GestureDisposition.accepted);
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _downAt.remove(event.pointer);
    }
  }
}
