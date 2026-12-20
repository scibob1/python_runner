import 'log_record.dart';

enum CommandGroupKind {
  /// A command with the output it produced and what happened while it ran.
  command,

  /// Output that no logged command precedes (the session was already running).
  output,

  /// Anything else: a session opened or ended, an AI call, a message.
  event,
}

/// A command and everything it printed, for reading the log by command.
class CommandGroup {
  CommandGroup._(this.kind, this.head);

  final CommandGroupKind kind;

  /// The command, the first output record, or the event.
  final LogRecord head;

  /// Output records, oldest first (for [CommandGroupKind.output] this includes
  /// [head]).
  final List<LogRecord> outputs = <LogRecord>[];

  /// Records that happened while the command ran: Ctrl+C, the app going to the
  /// background or being frozen.
  final List<LogRecord> inline = <LogRecord>[];

  /// The newest record of the group.
  LogRecord get last {
    var newest = head;
    for (final record in outputs) {
      if (record.t > newest.t) newest = record;
    }
    for (final record in inline) {
      if (record.t > newest.t) newest = record;
    }
    return newest;
  }

  /// From the command to its last output or event. Null when there is nothing
  /// after the command to measure against (the real run time is at least this).
  Duration? get duration {
    if (kind != CommandGroupKind.command) return null;
    if (outputs.isEmpty && inline.isEmpty) return null;
    return Duration(microseconds: last.t - head.t);
  }

  /// All output text, in order.
  String get outputText =>
      outputs.map((record) => record.d ?? record.s).join('\n');

  int get outputLines {
    final text = outputText;
    return text.isEmpty ? 0 : '\n'.allMatches(text).length + 1;
  }

  /// Whether the command, its output or its events contain [needle]
  /// (ignoring case).
  bool matches(String needle) {
    final lower = needle.toLowerCase();
    bool hit(LogRecord record) =>
        record.s.toLowerCase().contains(lower) ||
        (record.d?.toLowerCase().contains(lower) ?? false);
    return hit(head) || outputs.any(hit) || inline.any(hit);
  }
}

/// Groups the records of a terminal log ([newestFirst], as the log page loads
/// them) by command. Each session is followed on its own: a command takes the
/// output records that come after it until the next command or session event.
/// The groups come back newest first.
List<CommandGroup> groupByCommand(List<LogRecord> newestFirst) {
  final groups = <CommandGroup>[];
  final open = <String, CommandGroup>{};
  for (final record in newestFirst.reversed) {
    final current = open[record.sid];
    if (record.k == 'cmd' && record.s != '^C') {
      final group = CommandGroup._(CommandGroupKind.command, record);
      open[record.sid] = group;
      groups.add(group);
    } else if (record.k == 'out') {
      var group = current;
      if (group == null) {
        group = CommandGroup._(CommandGroupKind.output, record);
        open[record.sid] = group;
        groups.add(group);
      }
      group.outputs.add(record);
    } else if ((record.k == 'cmd' || record.k == 'lifecycle') &&
        current != null &&
        current.kind == CommandGroupKind.command) {
      current.inline.add(record);
    } else {
      open.remove(record.sid);
      groups.add(CommandGroup._(CommandGroupKind.event, record));
    }
  }
  return groups.reversed.toList();
}
