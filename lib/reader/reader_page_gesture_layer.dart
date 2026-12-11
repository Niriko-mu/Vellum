import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Thin gesture boundary for the reading surface.
///
/// Gesture policy remains in the page state so existing tap, drag, bookmark,
/// and TTS semantics stay unchanged; this widget keeps pointer plumbing out of
/// the page composition tree.
class ReaderGestureLayer extends StatelessWidget {
  const ReaderGestureLayer({
    required this.child,
    required this.onPointerDown,
    required this.onPointerMove,
    required this.onPointerCancel,
    required this.onPointerUp,
    super.key,
  });

  final Widget child;
  final ValueChanged<PointerDownEvent> onPointerDown;
  final ValueChanged<PointerMoveEvent> onPointerMove;
  final ValueChanged<PointerCancelEvent> onPointerCancel;
  final ValueChanged<PointerUpEvent> onPointerUp;

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: onPointerDown,
        onPointerMove: onPointerMove,
        onPointerCancel: onPointerCancel,
        onPointerUp: onPointerUp,
        child: child,
      );
}

/// Shifts the reading surface by the paper's edge give-way.
///
/// Used at the first and last page, where there is no page to turn: the sheet
/// bends under the finger and springs back, so a boundary is something the
/// reader can feel instead of a gesture that silently did nothing. Only a
/// transform changes per frame — [child] is passed through [AnimatedBuilder]
/// so the page subtree is never rebuilt.
class ReaderEdgeSlide extends StatelessWidget {
  const ReaderEdgeSlide({required this.offset, required this.child, super.key});

  /// Horizontal give-way in logical pixels, signed.
  final ValueListenable<double> offset;

  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: offset,
    child: child,
    builder: (context, child) {
      final dx = offset.value;
      if (dx == 0) return child!;
      return Transform.translate(offset: Offset(dx, 0), child: child);
    },
  );
}
