import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/packages/data/pip_index.dart';

void main() {
  test('reads versions from a simple index page', () {
    const html =
        '<a href="a">my_pkg-1.0.tar.gz</a>'
        '<a href="b" data-requires-python="&gt;=3.8">my_pkg-1.2-py3-none-any.whl</a>'
        '<a href="c" data-requires-python="&gt;=3.12">my_pkg-2.0-py3-none-any.whl</a>'
        '<a href="d" data-yanked="">my_pkg-3.0.tar.gz</a>'
        '<a href="e">my_pkg-2.1rc1.tar.gz</a>';
    final project = projectFromIndex(
      'my-pkg',
      parseIndexPage(html),
      python: '3.11',
    )!;
    expect(project.versions, ['2.1rc1', '2.0', '1.2', '1.0']);
    expect(project.latest, '1.2');
    expect(projectFromIndex('x', parseIndexPage('<html>')), isNull);
  });
}
