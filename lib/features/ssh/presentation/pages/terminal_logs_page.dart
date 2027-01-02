import 'package:flutter/material.dart';
import 'package:python_runner/services/native_bridge.dart';

import '../../application/log/command_groups.dart';
import '../../application/log/log_markdown.dart';
import '../../application/log/log_record.dart';
import '../../application/log/segmented_log_store.dart';
import '../../application/log/terminal_logs.dart';
import '../ssh_text.dart';
import '../widgets/command_group_tile.dart';
import '../widgets/log_record_tile.dart';
import 'cast_list_page.dart';

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// The three logs: terminal sessions, AI conversation and AI operations.
/// Each can be shown as a summary, standard or detailed, searched, and
/// exported or deleted. The terminal log can also be read by command.
class TerminalLogsPage extends StatefulWidget {
  const TerminalLogsPage({super.key, this.initialChannel = LogChannel.terminal});

  final LogChannel initialChannel;

  @override
  State<TerminalLogsPage> createState() => _TerminalLogsPageState();
}

class _TerminalLogsPageState extends State<TerminalLogsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(
    length: LogChannel.values.length,
    vsync: this,
    initialIndex: widget.initialChannel.index,
  );
  final TextEditingController _search = TextEditingController();
  int _level = 1;
  int _reload = 0;
  bool _grouped = true;
  final Map<LogChannel, String?> _session = <LogChannel, String?>{
    for (final channel in LogChannel.values) channel: null,
  };

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) setState(() {});
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  LogChannel get _channel => LogChannel.values[_tabs.index];

  String _label(SshText t, LogChannel channel) => switch (channel) {
        LogChannel.terminal => t('终端页', 'Terminal'),
        LogChannel.conversation => t('AI 对话', 'AI chat'),
        LogChannel.operations => t('AI 操作', 'AI operations'),
      };

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _export() async {
    final t = SshText.of(context);
    final channel = _channel;
    final format = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(t('导出${_label(t, channel)}日志', 'Export ${_label(t, channel)} log')),
        children: [
          if (channel == LogChannel.terminal)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'md'),
              child: Text(
                t(
                  'Markdown（按命令整理；选了会话就只导出该会话）',
                  'Markdown (by command; only the selected session, if one is selected)',
                ),
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'log'),
            child: Text(
              t(
                '可读文本（按当前详略级别）',
                'Readable text (at the current detail level)',
              ),
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'jsonl'),
            child: Text(
              t(
                'JSON Lines（完整详细、便于程序处理）',
                'JSON Lines (full detail, machine readable)',
              ),
            ),
          ),
        ],
      ),
    );
    if (format == null || !mounted) return;
    final jsonl = format == 'jsonl';
    final store = await TerminalLogs.instance.store(channel);
    if (store == null) {
      if (mounted) _toast(t('日志目录不可用', 'The log directory is not available'));
      return;
    }
    final text = format == 'md'
        ? logMarkdown(await _allRecords(store, _session[channel]))
        : await store.exportText(
            maxImportance: jsonl ? 2 : _level,
            sessionId: _session[channel],
            jsonl: jsonl,
          );
    if (!mounted) return;
    if (text.trim().isEmpty) {
      _toast(t('没有可导出的内容', 'Nothing to export'));
      return;
    }
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    try {
      final path = await NativeBridge().exportLog(
        text,
        fileName: 'pyrunner_${channel.dirName}_$stamp.$format',
      );
      if (!mounted) return;
      _toast(
        path.isEmpty
            ? t('已导出', 'Exported')
            : t('已导出到 $path', 'Exported to $path'),
      );
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }

  /// Newest first, at most 20000 records.
  Future<List<LogRecord>> _allRecords(
    SegmentedLogStore store,
    String? sessionId,
  ) async {
    final records = <LogRecord>[];
    while (records.length < 20000) {
      final page = await store.readPage(
        limit: 500,
        beforeMicros: records.isEmpty ? null : records.last.t,
        sessionId: sessionId,
        maxImportance: 2,
      );
      records.addAll(page);
      if (page.length < 500) break;
    }
    return records;
  }

  Future<void> _delete() async {
    final t = SshText.of(context);
    final channel = _channel;
    final session = _session[channel];
    final scope = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(t('删除${_label(t, channel)}日志', 'Delete the ${_label(t, channel)} log')),
        children: [
          if (session != null)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, 'session'),
              child: Text(t('只删当前会话（$session）', 'Only this session ($session)')),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'old'),
            child: Text(t('删除 7 天前的记录', 'Delete records older than 7 days')),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, 'all'),
            child: Text(t('全部删除', 'Delete everything')),
          ),
        ],
      ),
    );
    if (scope == null || !mounted) return;
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('确认删除？', 'Delete?')),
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
    if (sure != true || !mounted) return;
    final store = await TerminalLogs.instance.store(channel);
    if (store == null) return;
    switch (scope) {
      case 'session':
        await store.deleteSession(session!);
      case 'old':
        await store.deleteBefore(
          DateTime.now().subtract(const Duration(days: 7)),
        );
      default:
        await store.deleteAll();
    }
    if (!mounted) return;
    setState(() {
      _session[channel] = null;
      _reload++;
    });
    _toast(t('已删除', 'Deleted'));
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    final isTerminal = _channel == LogChannel.terminal;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('日志', 'Logs')),
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            for (final channel in LogChannel.values)
              Tab(text: _label(t, channel)),
          ],
        ),
        actions: [
          if (isTerminal)
            IconButton(
              icon: const Icon(Icons.play_circle_outline),
              tooltip: t('终端回放', 'Terminal replay'),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(builder: (_) => const CastListPage()),
              ),
            ),
          PopupMenuButton<String>(
            onSelected: (value) async {
              switch (value) {
                case 'export':
                  await _export();
                case 'delete':
                  await _delete();
                case 'record':
                  await TerminalLogs.instance
                      .setRecordTerminal(!TerminalLogs.instance.recordTerminal);
                  if (mounted) setState(() {});
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(value: 'export', child: Text(t('导出…', 'Export…'))),
              PopupMenuItem(value: 'delete', child: Text(t('删除…', 'Delete…'))),
              if (isTerminal)
                CheckedPopupMenuItem(
                  value: 'record',
                  checked: TerminalLogs.instance.recordTerminal,
                  child: Text(t('记录终端输入输出', 'Record terminal input and output')),
                ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                segments: [
                  ButtonSegment(value: 0, label: Text(t('简略', 'Summary'))),
                  ButtonSegment(value: 1, label: Text(t('标准', 'Standard'))),
                  ButtonSegment(value: 2, label: Text(t('详细', 'Detailed'))),
                ],
                selected: {_level},
                onSelectionChanged: (selection) =>
                    setState(() => _level = selection.first),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                switch (_level) {
                  0 => t('只显示每条记录的一句话摘要', 'One line per record'),
                  1 => t('精简显示：输出只显示前几行，AI 调用只显示关键项', 'Digest: output is cut to a few lines, AI calls show only the essentials'),
                  _ => t('完整显示：每次运行脚本的全部终端输出、完整 JSON、读取记录', 'Everything: all terminal output of every script run, full JSON, read records'),
                },
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    autocorrect: false,
                    textInputAction: TextInputAction.search,
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Icons.search, size: 18),
                      hintText: t('搜索命令或输出', 'Search commands and output'),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () => setState(_search.clear),
                            ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
                if (isTerminal) ...[
                  const SizedBox(width: 8),
                  FilterChip(
                    label: Text(t('按命令', 'By command')),
                    selected: _grouped,
                    onSelected: (value) => setState(() => _grouped = value),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                for (final channel in LogChannel.values)
                  _LogList(
                    key: ValueKey('${channel.name}-$_level-$_reload-${_session[channel]}'),
                    channel: channel,
                    level: _level,
                    sessionId: _session[channel],
                    grouped: _grouped && channel == LogChannel.terminal,
                    query: _search.text.trim(),
                    onSession: (id) => setState(() => _session[channel] = id),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LogList extends StatefulWidget {
  const _LogList({
    super.key,
    required this.channel,
    required this.level,
    required this.sessionId,
    required this.grouped,
    required this.query,
    required this.onSession,
  });

  final LogChannel channel;
  final int level;
  final String? sessionId;
  final bool grouped;
  final String query;
  final ValueChanged<String?> onSession;

  @override
  State<_LogList> createState() => _LogListState();
}

class _LogListState extends State<_LogList> {
  static const int _pageSize = 200;

  /// While searching, older pages are read until this many matches are on
  /// screen or this many records have been looked at.
  static const int _wantedMatches = 20;
  static const int _searchLimit = 5000;

  final ScrollController _scroll = ScrollController();
  final List<LogRecord> _records = <LogRecord>[];
  LogStats? _stats;
  bool _loading = true;
  bool _busy = false;
  bool _hasMore = true;
  bool _unavailable = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) _load();
    });
    _load();
  }

  @override
  void didUpdateWidget(covariant _LogList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.query != widget.query) _searchMore();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!_hasMore || _busy) return;
    _busy = true;
    try {
      final first = _records.isEmpty;
      final store = await TerminalLogs.instance.store(widget.channel);
      if (store == null) {
        if (mounted) {
          setState(() {
            _unavailable = true;
            _loading = false;
          });
        }
        return;
      }
      final page = await store.readPage(
        limit: _pageSize,
        beforeMicros: first ? null : _records.last.t,
        sessionId: widget.sessionId,
        maxImportance: widget.level,
      );
      final stats = first ? await store.stats() : _stats;
      if (!mounted) return;
      setState(() {
        _records.addAll(page);
        _hasMore = page.length >= _pageSize;
        _loading = false;
        _stats = stats;
      });
    } finally {
      _busy = false;
    }
    if (mounted) _searchMore();
  }

  bool _recordMatches(LogRecord record) {
    final needle = widget.query.toLowerCase();
    return record.s.toLowerCase().contains(needle) ||
        (record.d?.toLowerCase().contains(needle) ?? false);
  }

  int get _matchCount {
    if (widget.query.isEmpty) return _records.length;
    return widget.grouped
        ? groupByCommand(_records).where((g) => g.matches(widget.query)).length
        : _records.where(_recordMatches).length;
  }

  /// Reads older pages while a search has too few matches to show.
  void _searchMore() {
    if (widget.query.isEmpty || !_hasMore || _busy) return;
    if (_records.length >= _searchLimit) return;
    if (_matchCount >= _wantedMatches) return;
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_unavailable) {
      return Center(child: Text(t('日志目录不可用', 'The log directory is not available')));
    }
    final sessions = <String>{
      if (widget.sessionId != null) widget.sessionId!,
      for (final record in _records)
        if (record.sid.isNotEmpty) record.sid,
    }.toList();
    final stats = _stats;
    final searching = widget.query.isNotEmpty;
    final List<Object> items = widget.grouped
        ? <Object>[
            for (final group in groupByCommand(_records))
              if (!searching || group.matches(widget.query)) group,
          ]
        : <Object>[
            for (final record in _records)
              if (!searching || _recordMatches(record)) record,
          ];
    final searchedAll = !_hasMore || _records.length >= _searchLimit;
    return Column(
      children: [
        if (stats != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                t(
                  '占用 ${_formatBytes(stats.bytes)}，${stats.segments} 个分片（已封存的分片用 gzip 压缩）',
                  '${_formatBytes(stats.bytes)} on disk, ${stats.segments} segments (sealed ones are gzip-compressed)',
                ),
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        if (sessions.isNotEmpty)
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(t('全部', 'All')),
                    selected: widget.sessionId == null,
                    onSelected: (_) => widget.onSession(null),
                  ),
                ),
                for (final id in sessions)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(id),
                      selected: widget.sessionId == id,
                      onSelected: (_) => widget.onSession(id),
                    ),
                  ),
              ],
            ),
          ),
        if (searching)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                searchedAll
                    ? t('找到 ${items.length} 条', '${items.length} found')
                    : t(
                        '找到 ${items.length} 条（已查看最近 ${_records.length} 条记录，继续下滑会查更早的）',
                        '${items.length} found (looked through the latest ${_records.length} records; scroll down to look further back)',
                      ),
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text(
                    searching
                        ? t('没有匹配的记录', 'No matching records')
                        : t('还没有记录', 'No records yet'),
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.only(bottom: 24),
                  itemCount: items.length + (_hasMore ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (index >= items.length) {
                      return const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    final item = items[index];
                    if (item is CommandGroup) {
                      return item.kind == CommandGroupKind.event
                          ? LogRecordTile(record: item.head, level: widget.level)
                          : CommandGroupTile(
                              key: ValueKey('${item.head.sid}-${item.head.t}'),
                              group: item,
                              level: widget.level,
                            );
                    }
                    return LogRecordTile(
                      record: item as LogRecord,
                      level: widget.level,
                    );
                  },
                ),
        ),
      ],
    );
  }
}
