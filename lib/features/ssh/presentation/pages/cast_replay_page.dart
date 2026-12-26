import 'dart:async';

import 'package:flutter/material.dart';
import 'package:python_runner/services/native_bridge.dart';
import 'package:xterm2/xterm.dart';

import '../../application/log/cast_recorder.dart';
import '../../application/terminal/ssh_session.dart';
import '../../application/terminal/terminal_session.dart';
import '../ssh_text.dart';

/// Replays what [session] has shown so far. A server's output is redacted
/// before it is shown or saved.
Future<void> openCastReplay(BuildContext context, TerminalSession session) {
  var events = session.cast.events;
  final remote = session is SshSession;
  if (session is SshSession) {
    final profile = session.profile;
    events = redactCast(
      events,
      hosts: <String>[profile.host],
      port: profile.port == 22 ? null : profile.port,
    );
  }
  return Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => CastReplayPage(
        events: events,
        width: session.terminal.viewWidth,
        height: session.terminal.viewHeight,
        kind: session.kind,
        remote: remote,
        truncated: session.cast.truncated,
      ),
    ),
  );
}

/// Longer pauses than this are shortened while replaying.
const Duration _maxPause = Duration(milliseconds: 1500);

class CastReplayPage extends StatefulWidget {
  const CastReplayPage({
    super.key,
    required this.events,
    required this.width,
    required this.height,
    required this.kind,
    required this.remote,
    required this.truncated,
  });

  final List<CastEvent> events;
  final int width;
  final int height;
  final String kind;
  final bool remote;
  final bool truncated;

  @override
  State<CastReplayPage> createState() => _CastReplayPageState();
}

class _CastReplayPageState extends State<CastReplayPage> {
  Terminal _terminal = _newTerminal();
  Timer? _timer;

  /// How many events are on the screen.
  int _shown = 0;
  int _speed = 1;
  double? _dragging;

  static Terminal _newTerminal() =>
      Terminal(maxLines: 10000)..write('\x1b[?45h');

  bool get _playing => _timer != null;

  @override
  void initState() {
    super.initState();
    _play();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _play() {
    if (_shown >= widget.events.length) _seek(0);
    _schedule();
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    final events = widget.events;
    if (_shown >= events.length) return;
    var pause = _shown == 0
        ? Duration.zero
        : events[_shown].at - events[_shown - 1].at;
    if (pause > _maxPause) pause = _maxPause;
    var wait = pause ~/ _speed;
    if (wait < const Duration(milliseconds: 16)) {
      wait = const Duration(milliseconds: 16);
    }
    _timer = Timer(wait, () {
      // Output that came within one frame is written together.
      final until = events[_shown].at + const Duration(milliseconds: 16) * _speed;
      setState(() {
        while (_shown < events.length && events[_shown].at <= until) {
          _terminal.write(events[_shown].data);
          _shown++;
        }
        _schedule();
      });
    });
  }

  /// Draws the screen as it was after [count] events.
  void _seek(int count) {
    final terminal = _newTerminal();
    terminal.write(widget.events.take(count).map((e) => e.data).join());
    _terminal = terminal;
    _shown = count;
  }

  Future<void> _save() async {
    final t = SshText.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (widget.remote) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(t('导出前请确认', 'Check before exporting')),
          content: Text(
            t(
              '已尽力去掉主机名和 IP，但不能保证没有遗漏。命令结果里可能还有服务器信息，分享前请先回放检查。',
              'Host names and addresses were removed as far as they could be recognised, but some may remain. Replay and check before sharing.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('导出', 'Export')),
            ),
          ],
        ),
      );
      if (sure != true) return;
    }
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(RegExp(r'[^0-9]'), '')
        .substring(0, 14);
    try {
      final path = await NativeBridge().exportLog(
        toAsciicast(
          widget.events,
          width: widget.width,
          height: widget.height,
          title: widget.kind,
        ),
        fileName: 'terminal-${widget.kind}-$stamp.cast',
      );
      messenger.showSnackBar(
        SnackBar(content: Text(t('已导出到 $path', 'Exported to $path'))),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text(t('导出失败：$e', 'Export failed: $e'))),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    final total = widget.events.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(t('回放', 'Replay')),
        actions: [
          IconButton(
            icon: const Icon(Icons.save_alt),
            tooltip: t('导出 asciicast', 'Export asciicast'),
            onPressed: total == 0 ? null : () => unawaited(_save()),
          ),
        ],
      ),
      body: SafeArea(
        child: total == 0
            ? Center(
                child: Text(
                  t('还没有输出', 'No output yet'),
                  style: const TextStyle(color: Colors.white70),
                ),
              )
            : Column(
                children: [
                  if (widget.truncated)
                    Text(
                      t('太长，最早的部分已丢弃', 'Too long, the oldest part is gone'),
                      style: const TextStyle(color: Colors.amber, fontSize: 12),
                    ),
                  Expanded(
                    child: TerminalView(
                      _terminal,
                      key: ObjectKey(_terminal),
                      readOnly: true,
                      padding: const EdgeInsets.all(6),
                    ),
                  ),
                  Row(
                    children: [
                      IconButton(
                        color: Colors.white,
                        icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
                        onPressed: () => setState(_playing ? _pause : _play),
                      ),
                      Expanded(
                        child: Slider(
                          max: total.toDouble(),
                          value: _dragging ?? _shown.toDouble(),
                          onChangeStart: (_) => setState(_pause),
                          onChanged: (value) =>
                              setState(() => _dragging = value),
                          onChangeEnd: (value) => setState(() {
                            _dragging = null;
                            _seek(value.round());
                          }),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _speed = _speed >= 8 ? 1 : _speed * 2;
                          if (_playing) _schedule();
                        }),
                        child: Text('$_speed×'),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}
