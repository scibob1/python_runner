import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:python_runner/pages/app_file_picker_page.dart';
import 'package:share_plus/share_plus.dart';

import '../../application/terminal/debian_files.dart';
import '../ssh_text.dart';

const String _exportDir = '/sdcard/Download/PythonRunner/debian_export';

/// Moves files between the phone and the Debian file system.
class DebianFilesPage extends StatefulWidget {
  const DebianFilesPage({super.key});

  @override
  State<DebianFilesPage> createState() => _DebianFilesPageState();
}

class _DebianFilesPageState extends State<DebianFilesPage> {
  String _root = '';

  /// The folder shown, as a path inside Debian.
  String _dir = '/root';
  List<DebianEntry> _entries = const <DebianEntry>[];
  bool _busy = true;
  String? _error;

  String get _hostDir => '$_root$_dir';

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    final support = (await getApplicationSupportDirectory()).path;
    _root = '$support/linux_like/rootfs';
    await _refresh();
  }

  Future<void> _refresh() async {
    var entries = const <DebianEntry>[];
    String? error;
    try {
      entries = await listDebianDir(_hostDir);
    } on FileSystemException catch (e) {
      error = e.message;
    }
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _error = error;
      _busy = false;
    });
  }

  void _go(String dir) {
    setState(() {
      _dir = dir;
      _busy = true;
    });
    unawaited(_refresh());
  }

  void _up() {
    final slash = _dir.lastIndexOf('/');
    _go(slash <= 0 ? '' : _dir.substring(0, slash));
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Runs [work] with the progress bar on, then shows what it returns.
  Future<void> _run(Future<String?> Function() work) async {
    setState(() => _busy = true);
    String? message;
    try {
      message = await work();
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    if (message != null) _toast(message);
    await _refresh();
  }

  Future<void> _upload() async {
    final t = SshText.of(context);
    final picked = await FilePicker.pickFiles(
      allowMultiple: true,
      withData: false,
    );
    if (picked == null || !mounted) return;
    final dir = _hostDir;
    await _run(() async {
      var count = 0;
      for (final file in picked.files) {
        final path = file.path;
        if (path == null || path.isEmpty) continue;
        await copyWithoutOverwrite(File(path), dir, file.name);
        count++;
      }
      return t('已上传 $count 个文件', 'Uploaded $count file(s)');
    });
  }

  Future<void> _export(DebianEntry entry, String dir) async {
    final t = SshText.of(context);
    await _run(() async {
      final file = await copyWithoutOverwrite(File(entry.path), dir, entry.name);
      return t('已导出到 ${file.path}', 'Exported to ${file.path}');
    });
  }

  Future<void> _exportTo(DebianEntry entry) async {
    final t = SshText.of(context);
    final folder = await AppFilePickerPage.pickFolder(
      context,
      title: t('选择导出位置', 'Choose where to export'),
    );
    if (folder == null || folder.path.isEmpty || !mounted) return;
    await _export(entry, folder.path);
  }

  Future<void> _share(DebianEntry entry) => _run(() async {
        await SharePlus.instance.share(
          ShareParams(files: [XFile(entry.path)]),
        );
        return null;
      });

  Widget _tile(SshText t, DebianEntry entry) {
    if (entry.isDir) {
      return ListTile(
        leading: const Icon(Icons.folder_outlined),
        title: Text(entry.name),
        onTap: _busy ? null : () => _go('$_dir/${entry.name}'),
      );
    }
    return ListTile(
      leading: const Icon(Icons.insert_drive_file_outlined),
      title: Text(entry.name),
      subtitle: Text('${(entry.size / 1024).toStringAsFixed(1)} KB'),
      trailing: PopupMenuButton<String>(
        enabled: !_busy,
        onSelected: (value) {
          switch (value) {
            case 'export':
              unawaited(_export(entry, _exportDir));
            case 'exportTo':
              unawaited(_exportTo(entry));
            case 'share':
              unawaited(_share(entry));
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(
            value: 'export',
            child: Text(t('导出到下载目录', 'Export to Downloads')),
          ),
          PopupMenuItem(
            value: 'exportTo',
            child: Text(t('导出到…', 'Export to…')),
          ),
          PopupMenuItem(value: 'share', child: Text(t('分享…', 'Share…'))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    final error = _error;
    return Scaffold(
      appBar: AppBar(title: Text(t('Debian 文件', 'Debian files'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy || error != null ? null : _upload,
        icon: const Icon(Icons.upload_file),
        label: Text(t('上传到这里', 'Upload here')),
      ),
      body: Column(
        children: [
          ListTile(
            leading: IconButton(
              icon: const Icon(Icons.arrow_upward),
              tooltip: t('上一级', 'Up'),
              onPressed: _busy || _dir.isEmpty ? null : _up,
            ),
            title: Text(_dir.isEmpty ? '/' : _dir),
            trailing: IconButton(
              icon: const Icon(Icons.home_outlined),
              tooltip: '/root',
              onPressed: _busy ? null : () => _go('/root'),
            ),
          ),
          if (_busy) const LinearProgressIndicator(),
          Expanded(
            child: error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        t(
                          '打不开这个目录（还没有打开过 Debian 终端的话，请先打开一次）：$error',
                          'Cannot open this folder (open a Debian terminal once first if you never have): $error',
                        ),
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.only(bottom: 96),
                    children: [for (final e in _entries) _tile(t, e)],
                  ),
          ),
        ],
      ),
    );
  }
}
