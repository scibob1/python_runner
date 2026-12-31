import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/packages/data/pip_versions.dart';

void main() {
  test('compares release, pre-release and post versions', () {
    expect(isNewerVersion('2.10.0', '2.9.1'), isTrue);
    expect(isNewerVersion('1.0', '1.0.0'), isFalse);
    expect(isNewerVersion('1.0.0', '1.0.0rc1'), isTrue);
    expect(isNewerVersion('1.0.0rc1', '1.0.0'), isFalse);
    expect(isNewerVersion('1.0.0.post1', '1.0.0'), isTrue);
    expect(isNewerVersion('1.0.0', '1.0.0.dev3'), isTrue);
    expect(isNewerVersion('not-a-version', '1.0'), isFalse);
  });

  test('local version labels mean another index', () {
    expect(isFromOtherIndex('2.16.0+cpu'), isTrue);
    expect(isFromOtherIndex('2.16.0'), isFalse);
  });

  test('checks requires_python against the guest version', () {
    expect(acceptsPython('>=3.9', '3.11'), isTrue);
    expect(acceptsPython('>=3.12', '3.11'), isFalse);
    expect(acceptsPython('>=3.8,!=3.11.*', '3.11'), isFalse);
    expect(acceptsPython('~=3.8', '3.11'), isTrue);
    expect(acceptsPython('', '3.11'), isTrue);
  });
}
