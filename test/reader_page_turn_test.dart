import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/reader/reader_page_turn.dart';

/// The pure numbers behind a drag turn: how long a settle takes and how far the
/// paper bends at the first and last page.
void main() {
  group('settleDuration', () {
    test('shrinks as less of the turn is left to travel', () {
      final full = ReaderPageTurn.settleDuration(1).inMilliseconds;
      final half = ReaderPageTurn.settleDuration(.5).inMilliseconds;
      final almost = ReaderPageTurn.settleDuration(.05).inMilliseconds;
      expect(half, lessThan(full));
      expect(almost, lessThan(half));
    });

    test('never leaves the range a page turn can read as immediate', () {
      for (final remaining in [0.0, .01, .5, 1.0]) {
        final milliseconds = ReaderPageTurn.settleDuration(
          remaining,
        ).inMilliseconds;
        expect(milliseconds, greaterThanOrEqualTo(80));
        expect(milliseconds, lessThanOrEqualTo(260));
      }
    });

    test('a faster release arrives sooner', () {
      final slow = ReaderPageTurn.settleDuration(1, velocity: 0);
      final fast = ReaderPageTurn.settleDuration(1, velocity: 3000);
      expect(fast.inMilliseconds, lessThan(slow.inMilliseconds));
    });

    test('a retreat is not made slower by its sign', () {
      expect(
        ReaderPageTurn.settleDuration(.4, velocity: -2000).inMilliseconds,
        ReaderPageTurn.settleDuration(.4, velocity: 2000).inMilliseconds,
      );
    });
  });

  group('edgeOffset', () {
    test('does nothing until the gesture stops being a tap', () {
      expect(ReaderPageTurn.edgeOffset(ReaderPageTurn.intent), 0);
      expect(ReaderPageTurn.edgeOffset(4), 0);
    });

    test('yields progressively but never slides away', () {
      final small = ReaderPageTurn.edgeOffset(30);
      final large = ReaderPageTurn.edgeOffset(200);
      expect(small, greaterThan(0));
      expect(large, greaterThan(small));
      expect(large, lessThan(ReaderPageTurn.edgeMax));
    });

    test('keeps the direction it was dragged', () {
      expect(
        ReaderPageTurn.edgeOffset(-60),
        closeTo(-ReaderPageTurn.edgeOffset(60), .0001),
      );
    });
  });

  group('progressFor', () {
    test('is one to one with the page width', () {
      expect(ReaderPageTurn.progressFor(200, 400), closeTo(.5, .0001));
    });

    test('clamps at both ends and survives a zero width', () {
      expect(ReaderPageTurn.progressFor(-50, 400), 0);
      expect(ReaderPageTurn.progressFor(900, 400), 1);
      expect(ReaderPageTurn.progressFor(120, 0), 0);
    });
  });
}
