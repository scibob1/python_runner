import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/apt_defaults.dart';
import 'package:python_runner/features/ssh/application/terminal/debian_package_install.dart';
import 'package:python_runner/features/ssh/application/terminal/terminal_locale.dart';

void main() {
  setUp(() => TerminalLocale.english = true);

  group('parsePackageNames', () {
    test('splits on spaces, commas and new lines, without duplicates', () {
      expect(
        parsePackageNames('gcc, libffi-dev\npython3-dev gcc'),
        ['gcc', 'libffi-dev', 'python3-dev'],
      );
    });

    test('accepts the characters Debian names use', () {
      expect(parsePackageNames('g++ libc6-dev libstdc++6 python3.11'), isNotNull);
    });

    test('rejects shell syntax, uppercase and leading dashes', () {
      for (final bad in <String>[
        'a;b',
        'a&&b',
        r'$(id)',
        '`id`',
        'a|b',
        'a>b',
        'GCC',
        '-y',
        '.hidden',
        'a=1.0',
        "a'b",
      ]) {
        expect(parsePackageNames(bad), isNull, reason: bad);
      }
    });

    test('rejects empty input and too many names', () {
      expect(parsePackageNames('  , \n'), isNull);
      final many = List<String>.generate(
        kMaxPackagesPerInstall + 1,
        (i) => 'pkg$i',
      ).join(' ');
      expect(parsePackageNames(many), isNull);
    });
  });

  group('commands', () {
    test('install: configure, fix, install, retried up to the limit', () {
      final command = installPackagesCommand(<String>['gcc', 'make']);
      expect(command.endsWith('\n'), isTrue);
      expect('\n'.allMatches(command).length, 1);
      expect(command, contains('dpkg --configure -a'));
      expect(command, contains('apt-get -f install -y'));
      expect(command, contains('apt-get install -y'));
      expect(command, contains('gcc make'));
      expect(command, contains('-lt $kMaxInstallAttempts'));
      expect(command, contains('[attempt \$_pr_n/$kMaxInstallAttempts]'));
      expect(command, contains('unset _pr_n _pr_ok'));
      expect(command.indexOf('dpkg --configure'),
          lessThan(command.indexOf('apt-get -f install')));
      expect(command.indexOf('apt-get -f install'),
          lessThan(command.indexOf('apt-get install -y')));
    });

    test('repair has no install step', () {
      final command = repairInstallCommand();
      expect(command, contains('dpkg --configure -a'));
      expect(command, contains('apt-get -f install -y'));
      expect(command, isNot(contains('apt-get install -y')));
      expect(command, isNot(contains('apt-get update')));
    });

    test('messages follow the app language', () {
      TerminalLocale.english = false;
      expect(repairInstallCommand(), contains('第'));
    });
  });

  test('apt defaults turn the dpkg pty off', () {
    expect(AptDefaults.configText, contains('Dpkg::Use-Pty "0";'));
    expect(AptDefaults.guestConfigPath, startsWith('/etc/apt/apt.conf.d/'));
  });
}
