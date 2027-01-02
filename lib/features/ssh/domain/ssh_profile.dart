enum SshAuthType { password, privateKey }

/// Name of the tmux session used when a host does not set one.
const String kDefaultTmuxSession = 'pyrunner';

final RegExp _tmuxBaseName = RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_-]{0,23}$');

/// Whether [name] may be the base of a tmux session name: letters, digits,
/// `_` and `-` only, not starting with `-`, at most 24 characters. Nothing
/// else ever reaches the remote shell command.
bool isValidTmuxSessionName(String name) => _tmuxBaseName.hasMatch(name);

/// A saved SSH host.
///
/// Secrets (password, private key, passphrase) live in secure storage and are
/// never part of this object.
class SshProfile {
  const SshProfile({
    required this.id,
    required this.name,
    required this.host,
    required this.username,
    this.port = 22,
    this.authType = SshAuthType.password,
    this.remoteDir = defaultRemoteDir,
    this.pythonCommand = defaultPythonCommand,
    this.useTmux = false,
    this.tmuxSession = kDefaultTmuxSession,
  });

  factory SshProfile.fromJson(Map<String, dynamic> json) {
    final auth = json['authType'] == SshAuthType.privateKey.name
        ? SshAuthType.privateKey
        : SshAuthType.password;
    final tmux = json['tmuxSession'];
    return SshProfile(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? '',
      host: (json['host'] as String?) ?? '',
      username: (json['username'] as String?) ?? '',
      port: (json['port'] as num?)?.toInt() ?? 22,
      authType: auth,
      remoteDir: (json['remoteDir'] as String?) ?? defaultRemoteDir,
      pythonCommand:
          (json['pythonCommand'] as String?) ?? defaultPythonCommand,
      useTmux: json['useTmux'] is bool ? json['useTmux'] as bool : false,
      tmuxSession: tmux is String && isValidTmuxSessionName(tmux)
          ? tmux
          : kDefaultTmuxSession,
    );
  }

  static const String defaultRemoteDir = '~/python_runner';
  static const String defaultPythonCommand = 'python3';

  final String id;
  final String name;
  final String host;
  final int port;
  final String username;
  final SshAuthType authType;

  /// Remote directory scripts are uploaded to. A leading `~` means `$HOME`.
  final String remoteDir;

  /// Command used to start Python on the remote side, e.g. `python3`.
  final String pythonCommand;

  /// Run the interactive shell (and script runs) inside tmux on the server, so
  /// that what runs there survives a dropped connection and a reconnect picks
  /// it up again. Off by default: it needs tmux on the server and changes how
  /// the terminal behaves (tmux's own scrolling and key prefix).
  final bool useTmux;

  /// Base name of the tmux session (see [isValidTmuxSessionName]).
  final String tmuxSession;

  /// The same host with other tmux settings, for one terminal that is opened
  /// with tmux without changing what is saved.
  SshProfile copyWith({bool? useTmux, String? tmuxSession}) => SshProfile(
        id: id,
        name: name,
        host: host,
        username: username,
        port: port,
        authType: authType,
        remoteDir: remoteDir,
        pythonCommand: pythonCommand,
        useTmux: useTmux ?? this.useTmux,
        tmuxSession: tmuxSession ?? this.tmuxSession,
      );

  String get endpoint => '$username@$host${port == 22 ? '' : ':$port'}';

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'name': name,
        'host': host,
        'port': port,
        'username': username,
        'authType': authType.name,
        'remoteDir': remoteDir,
        'pythonCommand': pythonCommand,
        'useTmux': useTmux,
        'tmuxSession': tmuxSession,
      };
}
