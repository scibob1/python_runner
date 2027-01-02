import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/ssh_command_builder.dart';

void main() {
  group('tmuxRunSessionName', () {
    test('is run- and the script name without its extension', () {
      expect(tmuxRunSessionName('train.py'), 'run-train');
      expect(tmuxRunSessionName('a/b/my script.v2.py'), 'run-my_script_v2');
    });

    test('is always a valid session name', () {
      for (final name in <String>[
        '',
        '.py',
        '中文.py',
        'x' * 80,
        "it's;rm -rf.py",
        r'$(id).py',
      ]) {
        final session = tmuxRunSessionName(name);
        expect(RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_-]{0,31}$').hasMatch(session),
            isTrue,
            reason: '$name -> $session');
      }
    });
  });

  group('run in tmux', () {
    test('the runner file is the run command and a wait for Enter', () {
      final script = buildRunnerScript(
        remoteDir: '~/python_runner',
        fileName: 'a b.py',
      );
      expect(script, contains('PYTHONUNBUFFERED=1 python3'));
      expect(script, contains("'a b.py'"));
      expect(script, contains('[exit code %s]'));
      expect(script.trimRight().endsWith('read _answer'), isTrue);
    });

    test('the runner is stored under a fixed directory', () {
      final command = buildRunnerUploadCommand('run-train');
      expect(command, contains(r'"$HOME/.pyrunner/run-train.sh"'));
      expect(() => buildRunnerUploadCommand('a b'), throwsArgumentError);
    });

    test('a new run attaches or creates, a reconnect only attaches', () {
      final start = buildTmuxRunCommand('run-train');
      expect(start, contains('exec tmux new-session -A -D -s run-train'));
      expect(start, contains('exec sh "\$HOME/.pyrunner/run-train.sh"'));
      final again = buildTmuxRunCommand('run-train', attachOnly: true);
      expect(again, contains('exec tmux attach-session -t =run-train'));
      expect(again, isNot(contains('new-session')));
      expect(again, isNot(contains('.sh')));
    });

    test('one line, two single quotes, no "!"', () {
      for (final attachOnly in <bool>[false, true]) {
        final command = buildTmuxRunCommand('run-x', attachOnly: attachOnly);
        expect(command.contains('\n'), isFalse);
        expect("'".allMatches(command).length, 2);
        expect(command.contains('!'), isFalse);
      }
    });

    test('refuses names that are not plain', () {
      expect(() => buildTmuxRunCommand('a;b'), throwsArgumentError);
      expect(() => buildTmuxRunCommand(''), throwsArgumentError);
    });
  });
}
