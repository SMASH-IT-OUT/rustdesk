// SMASH-IT-OUT fork: touch scrolling of the remote PC (lib/common/touch_scroll.dart).
import 'package:flutter_hbb/common/touch_scroll.dart';
import 'package:flutter_test/flutter_test.dart';

TouchScrollSteps swipe(TouchScrollAccumulator acc, double dx, double dy,
    {int moves = 1}) {
  var x = 0, y = 0;
  for (var i = 0; i < moves; i++) {
    final s = acc.add(dx, dy);
    x += s.x;
    y += s.y;
  }
  return TouchScrollSteps(x, y);
}

void main() {
  test('fingers down give wheel up, as upstream did', () {
    final acc = TouchScrollAccumulator();
    expect(acc.add(0, 3).isZero, isTrue);
    final s = acc.add(0, 3);
    expect([s.x, s.y], [0, 1]);
    final up = swipe(TouchScrollAccumulator(), 0, -5);
    expect([up.x, up.y], [0, -1]);
  });

  test('fingers right give a positive left-right step: the page follows', () {
    final right = swipe(TouchScrollAccumulator(), 5, 0, moves: 3);
    expect([right.x, right.y], [1, 0]);
    final left = swipe(TouchScrollAccumulator(), -5, 0, moves: 3);
    expect([left.x, left.y], [-1, 0]);
  });

  test('a slanted swipe scrolls one way only', () {
    final s = swipe(TouchScrollAccumulator(), 6, 2, moves: 10);
    expect(s.y, 0);
    expect(s.x, greaterThan(0));
    final v = swipe(TouchScrollAccumulator(), 2, 6, moves: 10);
    expect(v.x, 0);
    expect(v.y, greaterThan(0));
  });

  test('a step is never more than one at a time, and reset forgets', () {
    final acc = TouchScrollAccumulator();
    final s = acc.add(500, 0);
    expect(s.x, 1);
    acc.add(10, 0);
    acc.reset();
    expect(acc.add(10, 0).isZero, isTrue);
  });
}
