import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/packages/data/warm_modules.dart';

void main() {
  test('import roots come from RECORD', () {
    expect(
      recordRoots(
        'sklearn/__init__.py,sha,1\n'
        'six.py,sha,1\n'
        'scikit_learn-1.0.dist-info/RECORD,,\n'
        'scikit_learn.libs/x.so,sha,1\n'
        '../../bin/tool,sha,1\n',
      ),
      {'sklearn', 'six'},
    );
  });

  test('prefers the module named like the package', () {
    expect(
      preloadModules('matplotlib', ['pylab', 'matplotlib', 'mpl_toolkits']),
      ['matplotlib'],
    );
    expect(preloadModules('Pillow', ['PIL']), ['PIL']);
    expect(preloadModules('x', ['_private', 'tests']), isEmpty);
  });

  test('adds and removes preload entries by root module', () {
    const preload = ['numpy', 'matplotlib.pyplot'];
    expect(preloadContains(preload, ['matplotlib']), isTrue);
    expect(addToPreload(preload, ['numpy', 'sklearn']),
        ['numpy', 'matplotlib.pyplot', 'sklearn']);
    expect(removeFromPreload(preload, ['matplotlib']), ['numpy']);
  });
}
