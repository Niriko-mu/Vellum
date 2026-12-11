import 'dart:math' as math;

/// The physics and the decision rules of one finger-driven page turn.
///
/// Kept out of the widget tree on purpose. These numbers are the ones a reader
/// actually feels — when a press becomes a turn, whether a release commits, how
/// long the settle takes — and as plain functions they can be tested directly
/// instead of through a 500-line pointer handler.
abstract final class ReaderPageTurn {
  /// Horizontal travel (logical pixels) before a press is a turn, not a tap.
  ///
  /// Matches the tap slop in [ReaderGestures]: the page starts following the
  /// hand exactly when the gesture can no longer be a tap. Starting later is a
  /// dead zone the hand feels; starting earlier turns a slightly wobbly tap
  /// into a page that jumps and springs back.
  static const double intent = 12;

  /// Share of the page width that must travel before a release commits.
  static const double commitAt = .35;

  /// Release speed (px/s) that commits a turn shorter than [commitAt].
  static const double flick = 620;

  /// A finger still for longer than this is not flicking, whatever the last
  /// sampled speed said.
  static const double staleVelocityWindow = .12;

  /// Speed (px/s) of a deliberate retreat. A drag that walked forward and then
  /// flicked back must cancel even though it passed [commitAt] on the way.
  static const double retreat = 500;

  /// Furthest the page edge gives way when there is no page in that direction.
  static const double edgeMax = 64;

  /// Progress for a signed travel (px) toward the target page.
  ///
  /// One to one with the width, so the sheet is under the finger rather than
  /// chasing it with a gain the hand can feel.
  static double progressFor(double travel, double width) {
    if (width <= 0) return 0;
    return (travel / width).clamp(0.0, 1.0);
  }

  /// Whether releasing at [progress] with [velocity] (positive toward the
  /// target) turns the page.
  static bool commits({
    required double progress,
    required double velocity,
    required double sinceLastMove,
  }) {
    // Nothing travelled: there is no turn to finish, only a spring back.
    if (progress <= .01) return false;
    // Stale speed must not win: parking the page for 200 ms then lifting used
    // to flip a page the reader had deliberately left alone.
    final speed = sinceLastMove < staleVelocityWindow ? velocity : 0.0;
    // A deliberate retreat beats distance: the reader pulled the page back.
    if (speed < -retreat && progress < .92) return false;
    return progress >= commitAt || (speed > flick && progress > .05);
  }

  /// Duration of the settle that carries [remaining] of the turn at [velocity].
  ///
  /// Scales with what is left to travel: a released drag 90% of the way over
  /// must not take as long as a tap that starts from nothing, and a hard flick
  /// must arrive sooner than a gentle one.
  static Duration settleDuration(double remaining, {double velocity = 0}) {
    final travel = remaining.clamp(0.0, 1.0);
    final boost = (velocity.abs() / 3000).clamp(0.0, .45);
    final milliseconds = (100 + 140 * travel) * (1 - boost);
    return Duration(milliseconds: milliseconds.round().clamp(80, 260));
  }

  /// Damped travel (px) of the paper edge when the reader drags past the first
  /// or last page.
  ///
  /// Asymptotic rather than linear: the page keeps yielding under the finger
  /// without ever sliding away, which is what tells the reader "this is the
  /// end" instead of "the app did not notice".
  static double edgeOffset(double travel) {
    final distance = travel.abs();
    if (distance <= intent) return 0;
    return travel.sign *
        edgeMax *
        (1 - math.exp(-(distance - intent) / edgeMax));
  }
}
