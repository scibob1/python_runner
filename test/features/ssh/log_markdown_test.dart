import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/log_markdown.dart';
import 'package:python_runner/features/ssh/application/log/log_record.dart';
import 'package:python_runner/features/ssh/application/log/log_redaction.dart';

void main() {
  test('tokens and passwords are redacted, code is not', () {
    final token = 'ghp_${'a' * 36}';
    expect(redactSecrets('clone $token now'), 'clone <redacted> now');
    expect(redactSecrets('export TOKEN=abcdef123'), 'export TOKEN=<redacted>');
    expect(redactSecrets('{"password":"hunter22"}'), '{"password":"<redacted>"}');
    expect(
      redactSecrets('git clone https://me:s3cret@example.com/r'),
      'git clone https://me:<redacted>@example.com/r',
    );
    expect(redactSecrets('token = load_token()'), 'token = load_token()');
    expect(redactSecrets('Password: '), 'Password: ');
  });

  test('markdown keeps commands in order with their output', () {
    const newestFirst = <LogRecord>[
      LogRecord(t: 4, k: 'out', s: 'b', sid: 's1', d: 'b'),
      LogRecord(t: 3, k: 'cmd', s: 'echo b', sid: 's1'),
      LogRecord(t: 2, k: 'out', s: '```', sid: 's1', d: '```'),
      LogRecord(t: 1, k: 'cmd', s: 'cat a', sid: 's1'),
    ];
    final text = logMarkdown(newestFirst);
    expect(text.indexOf(r'$ cat a') < text.indexOf(r'$ echo b'), true);
    expect(text, contains('````'));
    expect(text, contains('# s1'));
  });
}
