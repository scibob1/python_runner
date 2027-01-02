import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/packages/data/pip_search.dart';

void main() {
  test('reads normalised names from index lines', () {
    expect(indexLineName('<a href="/simple/a-b/">A_B</a><br/>'), 'a-b');
    expect(indexLineName('<html>'), isNull);
  });

  test('ranks exact, prefix, then substring matches', () {
    const names = 'django-rich\nrich\nrich-click\nenrich\nflask\n';
    expect(
      searchNames(names, 'Rich'),
      ['rich', 'rich-click', 'enrich', 'django-rich'],
    );
    expect(searchNames(names, 'nothing'), isEmpty);
    expect(searchNames(names, ''), isEmpty);
  });

  test('keeps only versions that still have files', () {
    final project = PypiProject.fromJson({
      'info': {'name': 'x', 'version': '1.10', 'summary': null},
      'releases': {
        '1.2': [
          {'yanked': false},
        ],
        '1.10': [
          {'yanked': false},
        ],
        '2.0': [
          {'yanked': true},
        ],
        '0.1': <Object>[],
      },
    });
    expect(project.versions, ['1.10', '1.2']);
  });
}
