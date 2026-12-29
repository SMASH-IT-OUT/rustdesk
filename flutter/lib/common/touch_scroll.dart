// SMASH-IT-OUT fork: scroll the remote PC from a touch screen, up-down AND left-right
// (Smash, 29 Dec 2026: left-right scrolling from the phone went the wrong way).
//
// Upstream sent only up-down wheel steps from a touch screen (three fingers). A
// two-finger swipe never reached the PC: it moved the phone's own picture.
//
// Direction: the page on the PC follows the fingers on both axes, like any touch
// screen. Fingers down = wheel up (the page moves down); fingers right = scroll
// left (the page moves right). The toolbar's "Reverse left-right scroll" flips the
// left-right part (src/ui_session_interface.rs).
//
// Pure logic, no Flutter import, so `flutter test` checks it without a device.

/// Wheel steps to send to the PC: each is -1, 0 or 1. Never both at once.
class TouchScrollSteps {
  final int x;
  final int y;
  const TouchScrollSteps(this.x, this.y);

  bool get isZero => x == 0 && y == 0;
}

/// Turns finger movement (logical pixels) into wheel steps.
class TouchScrollAccumulator {
  /// Finger travel for one up-down step. Upstream's value, unchanged.
  static const double kPixelsPerStepY = 4;

  /// Finger travel for one left-right step. One left-right step moves a
  /// spreadsheet by whole columns, so it needs a longer swipe than a line.
  static const double kPixelsPerStepX = 12;

  double _x = 0;
  double _y = 0;

  void reset() {
    _x = 0;
    _y = 0;
  }

  /// Adds one finger movement. Only the larger axis counts, so a slightly
  /// slanted swipe never scrolls both ways.
  TouchScrollSteps add(double dx, double dy) {
    if (dx.abs() > dy.abs()) {
      _x += dx / kPixelsPerStepX;
      final step = _take(_x);
      if (step != 0) _x = 0;
      return TouchScrollSteps(step, 0);
    }
    _y += dy / kPixelsPerStepY;
    final step = _take(_y);
    if (step != 0) _y = 0;
    return TouchScrollSteps(0, step);
  }

  static int _take(double sum) => sum > 1 ? 1 : (sum < -1 ? -1 : 0);
}
