import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/ui_cost.dart';

void main() {
  test('adds up count, total and max, most expensive first', () {
    UiCost.reset();
    UiCost.add('small', const Duration(milliseconds: 1));
    UiCost.add('big', const Duration(milliseconds: 5));
    UiCost.add('big', const Duration(milliseconds: 7));
    final lines = UiCost.report().split('\n');
    expect(lines[1], 'big: total 12.0 ms, count 2, max 7.0 ms');
    expect(lines[2], 'small: total 1.0 ms, count 1, max 1.0 ms');
  });

  test('measure returns the result and counts a failing action', () {
    UiCost.reset();
    expect(UiCost.measure('ok', () => 3), 3);
    expect(
      () => UiCost.measure<void>('bad', () => throw StateError('x')),
      throwsStateError,
    );
    expect(UiCost.report(), contains('bad: total'));
  });
}
