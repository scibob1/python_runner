import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../application/ssh_connection.dart';
import '../../application/ssh_profile_store.dart';
import '../../application/ssh_upload.dart';
import '../../domain/ssh_profile.dart';
import '../ssh_text.dart';

const String _downloadDir = '/sdcard/Download/PythonRunner/ssh_download';

/// Moves files between this phone and an SSH host. It uses its own connection
/// and writes nothing to the logs.
class SshUploadPage extends StatefulWidget {
  const SshUploadPage({super.key, required this.profile});

  final SshProfile profile;

  @override
  State<SshUploadPage> createState() => _SshUploadPageState();
}

class _SshUploadPageState extends State<SshUploadPage> {
  late final TextEditingController _dir =
      TextEditingController(text: widget.profile.remoteDir);
  SshConnection? _connection;
  SftpClient? _sftp;

  /// The server folder being browsed, as an absolute path.
  String? _listed;
  List<RemoteEntry> _entries = const <RemoteEntry>[];
  bool _busy = false;
  bool _cancelled = false;
  double? _progress;
  String _status = '';
  final List<String> _done = <String>[];

  @override
  void dispose() {
    _cancelled = true;
    _connection?.close();
    _dir.dispose();
    super.dispose();
  }

  void _show(String status, [double? progress]) {
    if (!mounted) return;
    setState(() {
      _status = status;
      _progress = progress;
    });
  }

  Future<String?> _askSecret(String title) async {
    if (!mounted) return null;
    return showDialog<String>(
      context: context,
      builder: (_) => _SecretDialog(title: title),
    );
  }

  Future<bool> _confirmHostKey(HostKeyPrompt prompt) async {
    if (!mounted) return false;
    final t = SshText.of(context);
    final previous = prompt.previousFingerprint;
    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(
          previous == null
              ? t('信任此主机？', 'Trust this host?')
              : t('主机密钥已变化！', 'Host key changed!'),
        ),
        content: SingleChildScrollView(
          child: SelectableText(
            '${prompt.host}:${prompt.port}  (${prompt.keyType})\n'
            '${prompt.fingerprint}'
            '${previous == null ? '' : '\n\n${t('之前信任的指纹：', 'Previously trusted:')}\n$previous'}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('拒绝', 'Reject')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('信任并继续', 'Trust & continue')),
          ),
        ],
      ),
    );
    return accepted ?? false;
  }

  /// The file channel, reusing the open connection while it still answers.
  Future<SftpClient> _open() async {
    final t = SshText.of(context);
    final open = _sftp;
    if (open != null && await (_connection?.isAlive() ?? Future.value(false))) {
      return open;
    }
    _connection?.close();
    _sftp = null;
    final connection = SshConnection(widget.profile);
    _connection = connection;
    _show(t('正在连接…', 'Connecting…'));
    final secrets =
        await SshProfileStore.instance.loadSecrets(widget.profile.id);
    await connection.connect(
      secrets: secrets,
      askPassword: () => _askSecret(t('输入密码', 'Enter the password')),
      askPassphrase: () =>
          _askSecret(t('输入私钥口令', 'Enter the key passphrase')),
      confirmHostKey: _confirmHostKey,
    );
    if (_cancelled) throw const SshCancelled();
    return _sftp = await connection.openSftp();
  }

  /// Runs [work] on the file channel with progress, cancel and error display.
  Future<void> _transfer(Future<void> Function(SftpClient sftp) work) async {
    final t = SshText.of(context);
    setState(() {
      _busy = true;
      _cancelled = false;
    });
    try {
      await work(await _open());
    } on SshCancelled {
      _show(t('已取消', 'Cancelled'));
    } catch (e) {
      _show(
        _cancelled ? t('已取消', 'Cancelled') : t('失败：$e', 'Failed: $e'),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  void Function(int) _progressOf(String name, int size) {
    var shown = 0;
    return (done) {
      final percent = size == 0 ? 100 : done * 100 ~/ size;
      if (percent == shown) return;
      shown = percent;
      _show('$name  $percent%', percent / 100);
    };
  }

  Future<void> _upload() async {
    final t = SshText.of(context);
    final picked = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: false,
    );
    if (picked == null || !mounted) return;
    setState(_done.clear);
    await _transfer((sftp) async {
      final target = SftpUploadTarget(sftp);
      final dir = sftpDir(_dir.text);
      await ensureRemoteDir(target, dir);
      for (final file in picked.files) {
        if (_cancelled) throw const SshCancelled();
        final path = file.path;
        if (path == null || path.isEmpty) continue;
        final local = File(path);
        final size = await local.length();
        _show(file.name, 0);
        final remote = await uploadFile(
          target,
          dir,
          file.name,
          local.openRead().map(Uint8List.fromList),
          _progressOf(file.name, size),
        );
        if (mounted) setState(() => _done.add(remote));
      }
      _show(t('上传完成', 'Upload finished'));
    });
  }

  Future<void> _browse(String dir) => _transfer((sftp) async {
        final absolute = await sftp.absolute(dir);
        final entries = await listRemote(sftp, absolute);
        if (!mounted) return;
        setState(() {
          _listed = absolute;
          _entries = entries;
          _dir.text = absolute;
          _status = '';
        });
      });

  Future<void> _download(String dir, RemoteEntry entry) async {
    final t = SshText.of(context);
    await _transfer((sftp) async {
      _show(entry.name, 0);
      final file = await sftp.open(remoteChild(dir, entry.name));
      try {
        final saved = await saveDownload(
          file.read(onProgress: _progressOf(entry.name, entry.size)),
          _downloadDir,
          entry.name,
        );
        _show(t('已下载到 ${saved.path}', 'Downloaded to ${saved.path}'));
      } finally {
        await file.close();
      }
    });
  }

  void _cancel() {
    _cancelled = true;
    _connection?.close();
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(t('文件传输', 'File transfer'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(widget.profile.name),
          const SizedBox(height: 12),
          TextField(
            controller: _dir,
            enabled: !_busy,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: t('服务器上的目录', 'Folder on the server'),
              helperText: t(
                '不存在会自动创建；重名文件不会被覆盖',
                'Created if missing; existing files are never replaced',
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _upload,
            icon: const Icon(Icons.upload_file),
            label: Text(t('选择文件并上传', 'Choose files and upload')),
          ),
          if (_busy) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(value: _progress),
            TextButton(onPressed: _cancel, child: Text(t('取消', 'Cancel'))),
          ],
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 8),
            SelectableText(_status),
          ],
          for (final path in _done)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.check),
              title: Text(path),
            ),
          const Divider(),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _browse(sftpDir(_dir.text)),
            icon: const Icon(Icons.folder_open),
            label: Text(t('浏览服务器文件（下载）', 'Browse the server (download)')),
          ),
          if (_listed case final listed?) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: IconButton(
                icon: const Icon(Icons.arrow_upward),
                tooltip: t('上一级', 'Up'),
                onPressed: _busy || listed == '/'
                    ? null
                    : () => _browse(remoteParent(listed)),
              ),
              title: Text(listed),
            ),
            for (final entry in _entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  entry.isDir
                      ? Icons.folder_outlined
                      : Icons.insert_drive_file_outlined,
                ),
                title: Text(entry.name),
                subtitle: entry.isDir
                    ? null
                    : Text('${(entry.size / 1024).toStringAsFixed(1)} KB'),
                trailing: entry.isDir
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.download),
                        tooltip: t('下载', 'Download'),
                        onPressed:
                            _busy ? null : () => _download(listed, entry),
                      ),
                onTap: _busy || !entry.isDir
                    ? null
                    : () => _browse(remoteChild(listed, entry.name)),
              ),
          ],
        ],
      ),
    );
  }
}

class _SecretDialog extends StatefulWidget {
  const _SecretDialog({required this.title});

  final String title;

  @override
  State<_SecretDialog> createState() => _SecretDialogState();
}

class _SecretDialogState extends State<_SecretDialog> {
  final TextEditingController _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _text,
        obscureText: true,
        autofocus: true,
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _text.text),
          child: Text(t('确定', 'OK')),
        ),
      ],
    );
  }
}
