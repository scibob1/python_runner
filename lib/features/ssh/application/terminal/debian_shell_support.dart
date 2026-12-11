/// What the native side returns for an interactive shell in the Debian guest.
class DebianShellLaunch {
  const DebianShellLaunch({
    required this.command,
    required this.environment,
    required this.tempDir,
    required this.shell,
    required this.compatMode,
  });

  factory DebianShellLaunch.fromMap(Map<Object?, Object?> raw) {
    final rawCommand = raw['command'];
    final command = rawCommand is List
        ? rawCommand.map((e) => e.toString()).toList()
        : <String>[];
    if (command.isEmpty) {
      throw const FormatException('The launch description has no command');
    }
    final environment = <String, String>{};
    final rawEnvironment = raw['environment'];
    if (rawEnvironment is Map) {
      rawEnvironment.forEach((key, value) {
        if (key != null && value != null) {
          environment[key.toString()] = value.toString();
        }
      });
    }
    return DebianShellLaunch(
      command: command,
      environment: environment,
      tempDir: raw['tempDir']?.toString() ?? '',
      shell: raw['shell']?.toString() ?? '',
      compatMode: raw['compatMode']?.toString() == 'true',
    );
  }

  /// proot plus its arguments, ending with the guest shell.
  final List<String> command;

  /// The complete environment of the proot process (the guest gets its own via `env -i`).
  final Map<String, String> environment;

  /// proot's temporary directory; handed back when the shell ends.
  final String tempDir;

  final String shell;
  final bool compatMode;

  /// The same launch with [extra] added to the proot environment.
  DebianShellLaunch withEnvironment(Map<String, String> extra) =>
      DebianShellLaunch(
        command: command,
        environment: <String, String>{...environment, ...extra},
        tempDir: tempDir,
        shell: shell,
        compatMode: compatMode,
      );

  String get executable => command.first;

  List<String> get arguments => command.sublist(1);
}

/// `bash -i` / `sh -i` over pipes complain about the missing terminal; harmless, so hidden.
final RegExp _shellNoise = RegExp(
  r"^(?:/bin/)?(?:ba)?sh: (?:\d+: )?(?:cannot set terminal process group[^\r\n]*|no job control in this shell|can't access tty; job control turned off|can't find tty fd[^\r\n]*|warning: won't have full job control)\r?\n",
  multiLine: true,
);

String stripShellNoise(String text) => text.replaceAll(_shellNoise, '');
