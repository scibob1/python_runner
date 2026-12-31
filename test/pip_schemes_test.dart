import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/packages/data/pip_schemes.dart';

void main() {
  test('custom schemes survive a round trip', () {
    final decoded = decodeSchemes(
      encodeSchemes(const [
        PipScheme('a', ['rich', 'six==1.16.0']),
      ]),
    );
    expect(decoded.single.name, 'a');
    expect(decoded.single.packages, ['rich', 'six==1.16.0']);
    expect(decodeSchemes('not json'), isEmpty);
    expect(decodeSchemes(null), isEmpty);
  });

  test('catalog entries are complete and unique', () {
    final names = catalogEntries.map((e) => e.name).toList();
    expect(names.toSet().length, names.length);
    expect(names, isNot(contains('pandas3')));
    expect(
      catalogEntries.every((e) => e.name.isNotEmpty && e.description.isNotEmpty),
      isTrue,
    );
  });
}
