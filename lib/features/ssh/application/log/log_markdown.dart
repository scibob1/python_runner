import 'command_groups.dart';
import 'log_record.dart';
import 'log_redaction.dart';

/// A terminal log as Markdown: one chapter per session, a heading per command
/// with its output in a code block. [newestFirst] is in the order the log store
/// reads pages.
String logMarkdown(List<LogRecord> newestFirst) {
  String two(int n) => n.toString().padLeft(2, '0');
  String stamp(LogRecord r) {
    final t = r.time;
    return '${t.year}-${two(t.month)}-${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  final sessions = <String, List<CommandGroup>>{};
  for (final group in groupByCommand(newestFirst).reversed) {
    (sessions[group.head.sid] ??= <CommandGroup>[]).add(group);
  }
  final out = StringBuffer();
  void block(String text) {
    var fence = '```';
    while (text.contains(fence)) {
      fence += '`';
    }
    out
      ..writeln('$fence text')
      ..writeln(text)
      ..writeln(fence)
      ..writeln();
  }

  sessions.forEach((session, groups) {
    out
      ..writeln('# ${session.isEmpty ? 'log' : session}')
      ..writeln();
    for (final group in groups) {
      final head = group.head;
      if (group.kind == CommandGroupKind.output &&
          group.outputText.isEmpty &&
          group.inline.isEmpty) {
        continue;
      }
      switch (group.kind) {
        case CommandGroupKind.command:
          out
            ..writeln('## ${stamp(head)}')
            ..writeln();
          block(group.commandLine);
        case CommandGroupKind.output:
          out
            ..writeln('## ${stamp(head)}')
            ..writeln();
        case CommandGroupKind.event:
          out
            ..writeln('- ${stamp(head)} ${head.s}')
            ..writeln();
      }
      if (group.outputText.isNotEmpty) block(group.outputText);
      for (final record in group.inline) {
        out
          ..writeln('- ${stamp(record)} ${record.s}')
          ..writeln();
      }
    }
  });
  return redactSecrets(out.toString());
}
