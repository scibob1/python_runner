import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/log/cast_store.dart';
import '../../application/log/terminal_casts.dart';
import '../ssh_text.dart';
import 'cast_replay_page.dart';

/// The saved terminal recordings, newest first.
class CastListPage extends StatefulWidget {
  const CastListPage({super.key});

  @override
  State<CastListPage> createState() => _CastListPageState();
}

class _CastListPageState extends State<CastListPage> {
  CastStore? _store;
  List<CastEntry>? _entries;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    // What running terminals have not written yet belongs in the list too.
    await CastWriter.flushAll();
    final store = await terminalCastStore();
    final entries = await store?.list() ?? <CastEntry>[];
    if (!mounted) return;
    setState(() {
      _store = store;
      _entries = entries;
    });
  }

  Future<void> _open(CastEntry entry) async {
    final store = _store;
    if (store == null) return;
    await CastWriter.flushAll();
    final recording = await store.read(entry.file);
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => CastReplayPage(entry: entry, recording: recording),
      ),
    );
  }

  Future<bool> _confirm(String question) async {
    final t = SshText.of(context);
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(question),
        content: Text(t('删除后无法恢复。', 'This cannot be undone.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(t('删除', 'Delete')),
          ),
        ],
      ),
    );
    return sure ?? false;
  }

  Future<void> _delete(CastEntry entry) async {
    final t = SshText.of(context);
    if (!await _confirm(t('删除这条回放？', 'Delete this recording?'))) return;
    await _store?.delete(entry);
    await _load();
  }

  Future<void> _deleteAll() async {
    final t = SshText.of(context);
    if (!await _confirm(t('删除全部回放？', 'Delete all recordings?'))) return;
    await _store?.deleteAll();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    final entries = _entries;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('终端回放', 'Terminal replay')),
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_sweep_outlined),
            tooltip: t('全部删除', 'Delete everything'),
            onPressed: entries == null || entries.isEmpty
                ? null
                : () => unawaited(_deleteAll()),
          ),
        ],
      ),
      body: entries == null
          ? const Center(child: CircularProgressIndicator())
          : entries.isEmpty
              ? Center(
                  child: Text(
                    t(
                      '还没有回放。本机和 Debian 终端的输出会记录在这里。',
                      'No recordings yet. Local and Debian terminals are recorded here.',
                    ),
                    textAlign: TextAlign.center,
                  ),
                )
              : ListView.builder(
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    return ListTile(
                      leading: const Icon(Icons.play_circle_outline),
                      title: Text(entry.title),
                      subtitle: Text(
                        '${(entry.bytes / 1024).toStringAsFixed(1)} KB',
                      ),
                      onTap: () => unawaited(_open(entry)),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        tooltip: t('删除', 'Delete'),
                        onPressed: () => unawaited(_delete(entry)),
                      ),
                    );
                  },
                ),
    );
  }
}
