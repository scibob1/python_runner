import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/terminal_lifecycle_log.dart';

void main() {
  test('a freeze says how long it was', () {
    expect(frozenSummary(7), 'app was frozen for about 7s');
  });
}
