import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/terminal_lifecycle_log.dart';

void main() {
  final now = DateTime(2026, 12, 7, 12, 0, 30);

  test('paused and inactive are reported by name', () {
    expect(lifecycleSummary(AppLifecycleState.paused, null, now), 'paused');
    expect(lifecycleSummary(AppLifecycleState.inactive, null, now), 'inactive');
  });

  test('resumed reports the time spent away', () {
    final left = now.subtract(const Duration(seconds: 12));
    expect(
      lifecycleSummary(AppLifecycleState.resumed, left, now),
      'resumed after 12s away',
    );
  });

  test('resumed without a recorded departure is plain', () {
    expect(lifecycleSummary(AppLifecycleState.resumed, null, now), 'resumed');
  });
}
