import 'log_record.dart';
import 'shell_prompt.dart';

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
  CommandGroup._(this.kind, this.head, {this.prompt, this.symbol = r'$'});

  /// The prompt the command was typed at, when the output before it showed one.
  final String? prompt;

  /// Stands for the prompt when none was seen: `#` for root, else `$`.
  final String symbol;

  /// The command with its prompt, as it looked in the terminal.
  String get commandLine => '${prompt ?? symbol} ${head.s}';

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

  /// All output text, in order, without the prompts it ended in.
  String get outputText => outputs
      .map((record) => splitPrompt(record.d ?? record.s).body)
      .where((body) => body.isNotEmpty)
      .join('\n');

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
  final prompts = <String, String>{};
  final symbols = <String, String>{};
  for (final record in newestFirst.reversed) {
    if (record.k == 'out') {
      final prompt = splitPrompt(record.d ?? record.s).prompt;
      if (prompt != null) prompts[record.sid] = prompt;
    } else if (record.s.startsWith('connected as ') ||
        record.s.startsWith('opened ')) {
      // A new shell: an older prompt of the same session no longer applies.
      prompts.remove(record.sid);
      final root = record.s.startsWith('connected as root') ||
          record.s == 'opened debian shell';
      symbols[record.sid] = root ? '#' : r'$';
    }
    final current = open[record.sid];
    if (record.k == 'cmd' && record.s != '^C') {
      final group = CommandGroup._(
        CommandGroupKind.command,
        record,
        prompt: prompts[record.sid],
        symbol: symbols[record.sid] ?? r'$',
      );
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
