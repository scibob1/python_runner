import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:python_runner/services/native_bridge.dart';

import '../../application/terminal/terminal_copy_support.dart';
import '../ssh_text.dart';

/// Shows the terminal text in a normal scrollable view so the system text
/// selection handles and toolbar can be used to pick exactly what to copy.
///
/// The edit button opens an editable *copy* of the text for tidying it up
/// before it is copied or exported. The copy never goes back into the
/// terminal screen or the logs.
class TerminalTextPage extends StatefulWidget {
  const TerminalTextPage({
    super.key,
    required this.text,
    this.fullText,
    this.omittedLines = 0,
  });

  /// The text shown on this page (may be only the end of the terminal).
  final String text;

  /// Everything the terminal holds; "copy all" copies this. Defaults to [text].
  final String? fullText;

  /// Lines of [fullText] that are not shown on this page.
  final int omittedLines;

  @override
  State<TerminalTextPage> createState() => _TerminalTextPageState();
}

class _TerminalTextPageState extends State<TerminalTextPage> {
  final ScrollController _scroll = ScrollController();
  final ScrollController _editScroll = ScrollController();
  late final TailClip _source;
  TextEditingController? _editor;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _source = tailClip(
      widget.fullText ?? widget.text,
      maxChars: kClipboardMaxChars,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToEnd());
  }

  @override
  void dispose() {
    _scroll.dispose();
    _editScroll.dispose();
    _editor?.dispose();
    super.dispose();
  }

  ScrollController get _activeScroll => _editing ? _editScroll : _scroll;

  void _jumpToEnd() {
    final controller = _activeScroll;
    if (controller.hasClients) {
      controller.jumpTo(controller.position.maxScrollExtent);
    }
  }

  void _toggleEdit() {
    setState(() {
      _editing = !_editing;
      if (_editing) _editor ??= TextEditingController(text: _source.text);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _jumpToEnd());
  }

  /// What "copy" and "export" work on: the edited copy while editing,
  /// otherwise the terminal text.
  String get _currentText =>
      _editing ? (_editor?.text ?? _source.text) : _source.text;

  void _toast(String message, {int seconds = 2}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: Duration(seconds: seconds)),
    );
  }

  Future<void> _copy(String text) async {
    final t = SshText.of(context);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    _toast(t('已复制', 'Copied'), seconds: 1);
  }

  Future<void> _copyAll() async {
    final t = SshText.of(context);
    final text = _currentText;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    final cut = !_editing && _source.truncated;
    _toast(
      cut
          ? t(
              '已复制最后部分（太长，省略前 ${_source.omittedLines} 行）',
              'Copied the end (too long, first ${_source.omittedLines} lines left out)',
            )
          : t('已复制', 'Copied'),
    );
  }

  Future<void> _export() async {
    final t = SshText.of(context);
    final text = _currentText;
    if (text.trim().isEmpty) {
      _toast(t('没有可导出的内容', 'Nothing to export'));
      return;
    }
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[^0-9]'), '')
        .substring(0, 14);
    try {
      final path = await NativeBridge().exportLog(
        text,
        fileName: 'terminal-text-$stamp.txt',
      );
      if (!mounted) return;
      _toast(
        path.isEmpty
            ? t('已导出', 'Exported')
            : t('已导出到 $path', 'Exported to $path'),
        seconds: 3,
      );
    } catch (e) {
      if (!mounted) return;
      _toast(t('导出失败：$e', 'Export failed: $e'));
    }
  }

  void _restoreOriginal() {
    _editor?.text = _source.text;
  }

  String _lastLines(int count) {
    final lines = widget.text.split('\n');
    if (lines.length <= count) return widget.text;
    return lines.sublist(lines.length - count).join('\n');
  }

  Widget _note(BuildContext context, String text, {bool warning = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          color: warning ? scheme.error : scheme.onSurfaceVariant,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _editing ? t('编辑副本', 'Edit a copy') : t('选择文字', 'Select text'),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_note),
            selectedIcon: const Icon(Icons.edit_off_outlined),
            isSelected: _editing,
            tooltip: _editing
                ? t('退出编辑', 'Stop editing')
                : t('编辑后导出', 'Edit, then export'),
            onPressed: _toggleEdit,
          ),
          IconButton(
            icon: const Icon(Icons.vertical_align_bottom),
            tooltip: t('跳到末尾', 'Jump to end'),
            onPressed: _jumpToEnd,
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              switch (value) {
                case 'all':
                  _copyAll();
                case 'last50':
                  _copy(_lastLines(50));
                case 'export':
                  _export();
                case 'restore':
                  _restoreOriginal();
              }
            },
            itemBuilder: (context) => [
              PopupMenuItem(
                value: 'all',
                child: Text(
                  _editing
                      ? t('复制编辑后的内容', 'Copy the edited text')
                      : t('复制全部', 'Copy all'),
                ),
              ),
              if (!_editing)
                PopupMenuItem(
                  value: 'last50',
                  child: Text(t('复制最后 50 行', 'Copy last 50 lines')),
                ),
              PopupMenuItem(
                value: 'export',
                child: Text(
                  _editing
                      ? t('导出编辑后的内容为文件', 'Export the edited text as a file')
                      : t('导出为文件', 'Export as a file'),
                ),
              ),
              if (_editing)
                PopupMenuItem(
                  value: 'restore',
                  child: Text(t('恢复为原文', 'Restore the original')),
                ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_editing) ...[
            _note(
              context,
              t(
                '这是一份副本：编辑只用于复制或导出，不会改动终端画面和日志。',
                'This is a copy: edits are only for copying or exporting and never change the terminal screen or the logs.',
              ),
            ),
            if (_source.truncated)
              _note(
                context,
                t(
                  '内容太长，副本只含最后部分（省略前 ${_source.omittedLines} 行）。',
                  'The text is long, so the copy holds only the end (first ${_source.omittedLines} lines left out).',
                ),
                warning: true,
              ),
            Expanded(
              child: TextField(
                controller: _editor,
                scrollController: _editScroll,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                keyboardType: TextInputType.multiline,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.all(12),
                ),
              ),
            ),
          ] else ...[
            _note(
              context,
              t(
                '长按文字，拖动手柄选择范围，再点系统弹出的“复制”。右上角菜单可以直接复制全部。',
                'Long-press text, drag the handles, then tap the system "Copy". The menu can copy everything at once.',
              ),
            ),
            if (widget.omittedLines > 0)
              _note(
                context,
                t(
                  '此页只显示最后 $kTextViewMaxLines 行（省略前 ${widget.omittedLines} 行）；菜单里的“复制全部”会复制完整内容。',
                  'Showing only the last $kTextViewMaxLines lines (first ${widget.omittedLines} omitted); "Copy all" in the menu copies everything.',
                ),
                warning: true,
              ),
            Expanded(
              child: Scrollbar(
                controller: _scroll,
                child: SingleChildScrollView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(
                    widget.text,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
