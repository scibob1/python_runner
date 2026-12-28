import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cast_store.dart';
import 'log_record.dart';
import 'log_redaction.dart';
import 'segmented_log_store.dart';
import 'terminal_channel_store.dart';
import 'ui_cost.dart';

/// Steps of connecting and checking a connection. Not recorded: what came of
/// them (connected, reconnect and why, ended, failed) is.
const Set<String> _unrecordedSteps = <String>{
  'connecting',
  'reconnecting',
  'connection checked',
  'connection check failed',
  'tmux exit',
};

/// The three on-disk logs (terminal, AI conversation, AI operations).
class TerminalLogs {
  TerminalLogs._();

  static final TerminalLogs instance = TerminalLogs._();

  static const String _recordTerminalKey = 'terminal_log_record_terminal';

  final Map<LogChannel, SegmentedLogStore> _stores =
      <LogChannel, SegmentedLogStore>{};
  Future<bool>? _init;
  bool _recordTerminal = true;

  /// Session numbers start again with every start of the app, so the terminal
  /// log adds the start time: `ssh-1@1224-180312`.
  final String _launch = _stamp(DateTime.now());

  static String _stamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  /// Whether terminal input and output are written to the terminal log. The
  /// AI logs are always kept, because they are the audit trail.
  bool get recordTerminal => _recordTerminal;

  Future<bool> _ensureReady() => _init ??= _initialize();

  Future<bool> _initialize() async {
    try {
      final support = await getApplicationSupportDirectory();
      final root = Directory('${support.path}/terminal_logs');
      for (final channel in LogChannel.values) {
        final directory = Directory('${root.path}/${channel.dirName}');
        _stores[channel] = channel == LogChannel.terminal
            ? TerminalChannelStore(
                directory: directory,
                casts: CastStore(Directory('${root.path}/casts')),
              )
            : SegmentedLogStore(directory: directory);
      }
      final prefs = await SharedPreferences.getInstance();
      _recordTerminal = prefs.getBool(_recordTerminalKey) ?? true;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> setRecordTerminal(bool value) async {
    _recordTerminal = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_recordTerminalKey, value);
  }

  /// Queues [record] for [channel], without tokens and passwords. Never throws.
  void add(LogChannel channel, LogRecord record) {
    if (channel == LogChannel.terminal && !_recordTerminal) return;
    if (record.k == 'session' && _unrecordedSteps.contains(record.s)) return;
    unawaited(_add(channel, record));
  }

  Future<void> _add(LogChannel channel, LogRecord record) async {
    if (!await _ensureReady()) return;
    final sid = channel == LogChannel.terminal && record.sid.isNotEmpty
        ? '${record.sid}@$_launch'
        : record.sid;
    UiCost.measure(
      'log redact+encode',
      () => _stores[channel]?.append(_redacted(record, sid)),
    );
  }

  LogRecord _redacted(LogRecord record, String sid) {
    final detail = record.d;
    return LogRecord(
      t: record.t,
      k: record.k,
      s: redactSecrets(record.s),
      sid: sid,
      a: record.a,
      i: record.i,
      d: detail == null ? null : redactSecrets(detail),
      x: record.x,
    );
  }

  /// The store of [channel], or null when the logs cannot be opened.
  Future<SegmentedLogStore?> store(LogChannel channel) async {
    if (!await _ensureReady()) return null;
    return _stores[channel];
  }

  /// Writes everything that is still queued (call when the app pauses).
  Future<void> flushAll() async {
    if (!await _ensureReady()) return;
    for (final store in _stores.values) {
      await store.flush();
    }
    await CastWriter.flushAll();
  }
}
