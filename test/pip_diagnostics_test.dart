import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/packages/data/pip_diagnostics.dart';
import 'package:python_runner/features/packages/data/pip_sources.dart';

void main() {
  test('copied logs lose credentials', () {
    expect(
      redactPipLog('Looking in indexes: https://me:secret@host/simple?token=abc'),
      'Looking in indexes: https://***@host/simple?token=***',
    );
  });

  test('classifies common failures', () {
    expect(classifyPipFailure(['OSError: [Errno 28] No space left']).title,
        '存储空间不足');
    expect(classifyPipFailure(['pip 退出码 137']).title, '内存不足');
    expect(classifyPipFailure(['ReadTimeoutError: x']).tryOfficial, isTrue);
    expect(
      classifyPipFailure(['ERROR: No matching distribution found for x']).title,
      '源里找不到这个包或版本',
    );
    expect(classifyPipFailure(['boom']).title, '安装失败');
  });

  test('a blocked source is reported as such', () {
    expect(
      classifyPipFailure(['ERROR: HTTP error 403 while getting x']).title,
      '源拒绝访问',
    );
  });

  test('finds the wheel link on an index page', () {
    final page = Uri.parse('https://host/simple/six/');
    expect(
      lastWheelLink(
        '<a href="../../p/six-1.0-py3-none-any.whl#sha256=ab">six</a>',
        page,
      ),
      Uri.parse('https://host/p/six-1.0-py3-none-any.whl'),
    );
    expect(lastWheelLink('<html>blocked</html>', page), isNull);
  });

  test('recognises the torch family only', () {
    expect(isTorchFamily('torch'), isTrue);
    expect(isTorchFamily('torchvision==0.21'), isTrue);
    expect(isTorchFamily('torchmetrics'), isFalse);
  });

  test('batch text becomes requirements lines', () {
    expect(
      batchToRequirements('numpy pandas\n# note\n\nrich==13.0  # why\n'),
      'numpy\npandas\nrich==13.0',
    );
    expect(batchToRequirements('requests >= 2'), 'requests >= 2');
  });
}
