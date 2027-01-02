import 'terminal_locale.dart';

/// How many times the install loop tries before it gives up.
const int kMaxInstallAttempts = 60;

const int kMaxPackagesPerInstall = 20;

final RegExp _packageName = RegExp(r'^[a-z0-9][a-z0-9.+-]*$');

/// The package names in [input] (separated by spaces, commas or new lines), or
/// null when there is none, there are too many, or one is not a plain Debian
/// package name (`[a-z0-9.+-]`, starting with a letter or digit). Nothing else
/// reaches the shell command, so a name cannot add shell syntax.
List<String>? parsePackageNames(String input) {
  final names = input
      .split(RegExp(r'[\s,]+'))
      .where((name) => name.isNotEmpty)
      .toSet()
      .toList();
  if (names.isEmpty || names.length > kMaxPackagesPerInstall) return null;
  if (names.any((name) => !_packageName.hasMatch(name))) return null;
  return names;
}

const String _noPrompt = 'DEBIAN_FRONTEND=noninteractive';
const String _aptOptions =
    '-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold';

/// The steps run again and again until all of them succeed: package installs
/// in proot fail now and then (the loader exits with code 182), and a retry
/// continues where dpkg stopped.
String _retryLoop(List<String> steps, {String before = ''}) {
  final attempt = tr(
    '[第 \$_pr_n/$kMaxInstallAttempts 次]',
    '[attempt \$_pr_n/$kMaxInstallAttempts]',
  );
  final done = tr('[完成]', '[done]');
  final failed = tr('[失败：已尝试 \$_pr_n 次]', '[failed after \$_pr_n attempts]');
  return '$before'
      '_pr_n=0; _pr_ok=0; '
      'while [ \$_pr_n -lt $kMaxInstallAttempts ]; do '
      '_pr_n=\$((_pr_n+1)); '
      'echo "$attempt"; '
      'if ${steps.join(' && ')}; then _pr_ok=1; break; fi; '
      'sleep 2; done; '
      'if [ \$_pr_ok = 1 ]; then echo "$done"; else echo "$failed"; fi; '
      'unset _pr_n _pr_ok\n';
}

const String _configureStep =
    '$_noPrompt dpkg --configure -a --force-confdef --force-confold';
const String _fixStep = '$_noPrompt apt-get -f install -y $_aptOptions';

/// Lists are empty on a fresh system; without them every install attempt
/// would fail with "Unable to locate package".
const String _updateIfNoLists =
    'if [ -z "\$(ls -A /var/lib/apt/lists 2>/dev/null | grep -v -e lock -e partial)" ]; '
    'then apt-get update; fi; ';

/// One line for the Debian shell: finish an interrupted dpkg, fix broken
/// dependencies, install [packages]; all of it repeated until it works (at most
/// [kMaxInstallAttempts] times), with the attempt number printed.
///
/// [packages] must come from [parsePackageNames].
String installPackagesCommand(List<String> packages) {
  return _retryLoop(
    <String>[
      _configureStep,
      _fixStep,
      '$_noPrompt apt-get install -y $_aptOptions ${packages.join(' ')}',
    ],
    before: _updateIfNoLists,
  );
}

/// One line for the Debian shell: repair a half-finished install (the same
/// steps as [installPackagesCommand] without installing anything).
String repairInstallCommand() {
  return _retryLoop(<String>[_configureStep, _fixStep]);
}
