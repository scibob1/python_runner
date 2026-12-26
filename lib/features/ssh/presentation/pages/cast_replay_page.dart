import 'dart:async';

import 'package:flutter/material.dart';
import 'package:python_runner/services/native_bridge.dart';
import 'package:xterm2/xterm.dart';

import '../../application/log/cast_store.dart';
import '../ssh_text.dart';

/// Longer pauses than this are shortened while replaying.
const Duration _maxPause = Duration(milliseconds: 1500);

class CastReplayPage extends StatefulWidget {
  const CastReplayPage({
    super.key,
    required this.entry,
    required this.recording,
  });

  final CastEntry entry;
  final CastRecording recording;

  @override
  State<CastReplayPage> createState() => _CastReplayPageState();
}

class _CastReplayPageState extends State<CastReplayPage> {
  late final List<CastEvent> _events = widget.recording.events;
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
    if (_shown >= _events.length) _seek(0);
    _schedule();
  }

  void _pause() {
    _timer?.cancel();
    _timer = null;
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    final events = _events;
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
    terminal.write(_events.take(count).map((e) => e.data).join());
    _terminal = terminal;
    _shown = count;
  }

  /// The recording file is already in asciicast form.
  Future<void> _save() async {
    final t = SshText.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final path = await NativeBridge().exportLog(
        await widget.entry.file.readAsString(),
        fileName: 'terminal-${widget.entry.name}.cast',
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
    final total = _events.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: Text(widget.entry.title),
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
