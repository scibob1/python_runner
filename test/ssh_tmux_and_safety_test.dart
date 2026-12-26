import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/log_redaction.dart';
import 'package:python_runner/features/ssh/application/ssh_command_builder.dart';
import 'package:python_runner/features/ssh/application/terminal/reconnect_backoff.dart';
import 'package:python_runner/features/ssh/domain/ssh_profile.dart';

void main() {
  group('tmux session names', () {
    test('base names', () {
      expect(isValidTmuxSessionName('pyrunner'), isTrue);
      expect(isValidTmuxSessionName('my_job-2'), isTrue);
      for (final bad in <String>[
        '',
        '-x',
        'a b',
        'a;b',
        'a.b',
        'a:b',
        r'$(id)',
        "a'b",
        'a\nb',
        'x' * 25,
      ]) {
        expect(isValidTmuxSessionName(bad), isFalse, reason: bad);
      }
    });

    test('the first tab uses the base name, later tabs add a number', () {
      expect(tmuxSessionFor('job', 1), 'job');
      expect(tmuxSessionFor('job', 2), 'job-2');
      expect(tmuxSessionFor('job', 3), 'job-3');
    });

    test('an invalid base falls back to the default', () {
      expect(tmuxSessionFor('a;b', 1), kDefaultTmuxSession);
      expect(tmuxSessionFor('', 2), '$kDefaultTmuxSession-2');
    });
  });

  group('buildTmuxShellCommand', () {
    test('attaches or creates the session and detaches stale clients', () {
      final command = buildTmuxShellCommand('pyrunner');
      expect(command, startsWith("sh -c '"));
      expect(command, contains('exec tmux new-session -A -D -s pyrunner;'));
      expect(command, contains('command -v tmux'));
      expect(command, contains('/usr/local/bin'));
    });

    test('falls back to a login shell with a notice', () {
      final command = buildTmuxShellCommand('pyrunner');
      expect(command, contains('tmux was not found'));
      expect(command, contains(r'exec "${SHELL:-/bin/sh}" -l'));
    });

    test('is one line with exactly two single quotes, and no "!"', () {
      final command = buildTmuxShellCommand('pyrunner');
      expect(command.contains('\n'), isFalse);
      expect("'".allMatches(command).length, 2);
      expect(command.endsWith("'"), isTrue);
      expect(command.contains('!'), isFalse);
    });

    test('refuses names that are not plain', () {
      for (final bad in <String>[
        '',
        'a b',
        'a;b',
        "a'b",
        r'$(id)',
        '-x',
        'x' * 33,
      ]) {
        expect(() => buildTmuxShellCommand(bad), throwsArgumentError, reason: bad);
      }
    });
  });

  group('SshProfile tmux settings', () {
    const base = SshProfile(
      id: '1',
      name: 'n',
      host: 'h',
      username: 'u',
    );

    test('tmux is off by default', () {
      expect(base.useTmux, isFalse);
      expect(base.tmuxSession, kDefaultTmuxSession);
    });

    test('the settings survive JSON', () {
      final json = <String, Object?>{
        ...base.toJson(),
        'useTmux': true,
        'tmuxSession': 'jobs',
      };
      final back = SshProfile.fromJson(Map<String, dynamic>.from(json));
      expect(back.useTmux, isTrue);
      expect(back.tmuxSession, 'jobs');
    });

    test('missing or invalid values get the defaults', () {
      final back = SshProfile.fromJson(<String, dynamic>{
        'id': '1',
        'tmuxSession': 'a;rm -rf',
        'useTmux': 'yes',
      });
      expect(back.useTmux, isFalse);
      expect(back.tmuxSession, kDefaultTmuxSession);
    });

    test('a copy with tmux on leaves the saved profile alone', () {
      final once = base.copyWith(useTmux: true);
      expect(once.useTmux, isTrue);
      expect(base.useTmux, isFalse);
      expect(once.id, base.id);
      expect(once.host, base.host);
      expect(once.tmuxSession, base.tmuxSession);
      expect(base.copyWith(tmuxSession: 'x').tmuxSession, 'x');
    });
  });

  group('ReconnectBackoff', () {
    test('delays grow to the cap with half of each delay fixed', () {
      final backoff = ReconnectBackoff(maxAttempts: 8);
      const ceilings = <int>[1000, 2000, 4000, 8000, 16000, 30000, 30000, 30000];
      for (final ceiling in ceilings) {
        final delay = backoff.next()!;
        expect(delay.inMilliseconds >= ceiling ~/ 2, isTrue, reason: '$delay');
        expect(delay.inMilliseconds <= ceiling, isTrue, reason: '$delay');
      }
    });

    test('it gives up after the maximum and starts again after a reset', () {
      final backoff = ReconnectBackoff(maxAttempts: 3);
      expect(backoff.next(), isNotNull);
      expect(backoff.next(), isNotNull);
      expect(backoff.next(), isNotNull);
      expect(backoff.exhausted, isTrue);
      expect(backoff.next(), isNull);
      backoff.reset();
      expect(backoff.attempts, 0);
      expect(backoff.next(), isNotNull);
    });
  });

  group('redactConnectionDetails', () {
    test('hides the host name wherever the server prints it', () {
      expect(
        redactConnectionDetails(
          'Connection to Example.COM closed.\nroot@example.com:~# ',
          host: 'example.com',
        ),
        'Connection to <host> closed.\nroot@<host>:~# ',
      );
    });

    test('hides an address used as the host', () {
      expect(
        redactConnectionDetails('welcome to 10.1.2.3', host: '10.1.2.3'),
        'welcome to <host>',
      );
    });

    test('hides the address of the last login', () {
      expect(
        redactConnectionDetails(
          'Last login: Thu Dec 17 08:00:00 2026 from 203.0.113.9\n\$ ',
          host: 'srv',
        ),
        'Last login: Thu Dec 17 08:00:00 2026 from <address>\n\$ ',
      );
    });

    test('leaves other text alone, and a very short host is not replaced', () {
      expect(
        redactConnectionDetails('hello world', host: 'ab'),
        'hello world',
      );
      expect(
        redactConnectionDetails('print(1)', host: 'example.com'),
        'print(1)',
      );
    });
  });
}
