import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/command_groups.dart';
import 'package:python_runner/features/ssh/application/log/log_record.dart';
import 'package:python_runner/features/ssh/application/log/shell_prompt.dart';

void main() {
  test('prompts are recognised, ordinary lines are not', () {
    for (final prompt in <String>[
      'root@box:~#',
      'me@box:/tmp\$',
      '[root@box ~]#',
      '└─#',
      '~ \$',
      'sh-5.1\$',
      '1|phone:/ \$',
      '#',
    ]) {
      expect(splitPrompt('out\n$prompt ').prompt, prompt);
    }
    for (final line in <String>['100%', 'issue #', 'costs 5\$', '# title']) {
      expect(splitPrompt(line).prompt, null);
    }
  });

  test('a command gets the prompt before it, output loses it', () {
    const newestFirst = <LogRecord>[
      LogRecord(t: 4, k: 'out', s: '', sid: 's', d: 'a.py\n┌──(k)─[~]\n└─#'),
      LogRecord(t: 3, k: 'cmd', s: 'ls', sid: 's'),
      LogRecord(t: 2, k: 'out', s: '', sid: 's', d: 'hi\n┌──(k)─[~]\n└─#'),
      LogRecord(t: 1, k: 'session', s: 'connected as root', sid: 's'),
    ];
    final group = groupByCommand(newestFirst).first;
    expect(group.commandLine, '┌──(k)─[~]\n└─# ls');
    expect(group.outputText, 'a.py');
  });
}
