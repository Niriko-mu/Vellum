import 'package:flutter_test/flutter_test.dart';
import 'package:vellum/reader/reader_page_turn.dart';

/// When a released drag commits a page turn.
///
/// Two inputs decide it: how far the page travelled, and whether the finger was
/// still moving at release. The second is the fragile one - velocity is sampled
/// per move event, so a reader who flicks and then parks the page still carries
/// the old speed in the last sample. Trusting it turns the page they meant to
/// leave alone.
void main() {
  bool commits({
    required double progress,
    required double velocity,
    required double sinceLastMove,
  }) => ReaderPageTurn.commits(
    progress: progress,
    velocity: velocity,
    sinceLastMove: sinceLastMove,
  );

  test('travelling past the commit share commits regardless of speed', () {
    expect(commits(progress: .5, velocity: 0, sinceLastMove: .5), isTrue);
    expect(commits(progress: .36, velocity: 0, sinceLastMove: .5), isTrue);
  });

  test('a short, still turn springs back', () {
    expect(commits(progress: .3, velocity: 0, sinceLastMove: .5), isFalse);
  });

  test('a flick at release commits a short turn', () {
    expect(commits(progress: .12, velocity: 1200, sinceLastMove: .016), isTrue);
  });

  test(
    'a finger that stopped before lifting does not commit on stale speed',
    () {
      expect(
        commits(progress: .12, velocity: 1200, sinceLastMove: .2),
        isFalse,
        reason:
            'parking the page for 200ms must beat a speed sample from before',
      );
    },
  );

  test('the stale-speed window is short enough to still allow real flicks', () {
    // A real flick releases within one or two frames of the last move.
    expect(commits(progress: .12, velocity: 1200, sinceLastMove: .033), isTrue);
    expect(
      commits(progress: .12, velocity: 1200, sinceLastMove: .117),
      isTrue,
      reason: 'just inside the window still counts as moving',
    );
  });

  test('a tiny wobble never commits on speed alone', () {
    expect(
      commits(progress: .02, velocity: 5000, sinceLastMove: .016),
      isFalse,
      reason: 'a 2% turn is not a page turn however fast it moved',
    );
  });

  test('flicking back cancels even after passing the commit share', () {
    expect(
      commits(progress: .7, velocity: -1500, sinceLastMove: .016),
      isFalse,
      reason:
          'the reader pulled the page back on purpose; distance alone must not '
          'override that',
    );
  });

  test('a page already all but gone still turns under a retreat', () {
    expect(
      commits(progress: .97, velocity: -1500, sinceLastMove: .016),
      isTrue,
      reason: 'past 92% the turn is done; a late nudge cannot un-kill it',
    );
  });
}
