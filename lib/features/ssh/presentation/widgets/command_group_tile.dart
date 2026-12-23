import 'package:flutter/material.dart';

import '../../application/log/command_groups.dart';
import '../../application/log/log_record.dart';
import '../ssh_text.dart';

String _duration(Duration value) {
  final ms = value.inMilliseconds;
  if (ms < 1000) return '$ms ms';
  final seconds = ms / 1000;
  if (seconds < 60) return '${seconds.toStringAsFixed(1)} s';
  final minutes = value.inMinutes;
  return '$minutes min ${value.inSeconds - minutes * 60} s';
}

/// A command with its output, for the terminal log read by command: the
/// command line, who typed it and when, how long it ran, what happened while it
/// ran, and the output (cut to a digest at the standard level, with a button to
/// show it all).
class CommandGroupTile extends StatefulWidget {
  const CommandGroupTile({super.key, required this.group, required this.level});

  final CommandGroup group;
  final int level;

  @override
  State<CommandGroupTile> createState() => _CommandGroupTileState();
}

class _CommandGroupTileState extends State<CommandGroupTile> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = SshText.of(context);
    final group = widget.group;
    final level = widget.level;
    final head = group.head;
    final isCommand = group.kind == CommandGroupKind.command;
    final color = switch (head.a) {
      'human' => scheme.primary,
      'ai' => scheme.tertiary,
      _ => scheme.outline,
    };
    final who = switch (head.a) {
      'human' => t('你', 'You'),
      'ai' => 'AI',
      _ => t('系统', 'System'),
    };
    final time = head.time;
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${two(time.month)}-${two(time.day)} ${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
    final full = group.outputText;
    final probe = LogRecord(t: head.t, k: 'out', s: '', d: full);
    final digest = visibleLogDetail(probe, 1);
    final canExpand = level == 1 && digest != null && digest != full;
    final shown = level >= 2 || (_expanded && level >= 1)
        ? (full.isEmpty ? null : full)
        : visibleLogDetail(probe, level);
    final keys = isCommand ? visibleLogDetail(head, level) : null;
    final duration = group.duration;
    final lines = group.outputLines;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 3,
            height: 36,
            margin: const EdgeInsets.only(right: 8, top: 2),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isCommand ? Icons.chevron_right : Icons.subject,
                      size: 13,
                      color: color,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isCommand ? t('命令', 'Command') : t('输出', 'Output'),
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: color,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '$who${head.sid.isEmpty ? '' : ' · ${head.sid}'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: scheme.outline),
                      ),
                    ),
                    if (duration != null)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(
                          _duration(duration),
                          style: TextStyle(fontSize: 10.5, color: scheme.outline),
                        ),
                      ),
                    Text(
                      stamp,
                      style: TextStyle(fontSize: 10.5, color: scheme.outline),
                    ),
                  ],
                ),
                if (isCommand) ...[
                  const SizedBox(height: 2),
                  SelectableText(
                    group.commandLine,
                    style: const TextStyle(
                      fontSize: 13,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                if (keys != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: SelectableText(
                      keys,
                      style: TextStyle(fontSize: 10.5, color: scheme.outline),
                    ),
                  ),
                if (level >= 1)
                  for (final event in group.inline)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        '• ${event.s}${event.k == 'lifecycle' && event.d != null ? '  (${event.d})' : ''}',
                        style: TextStyle(fontSize: 10.5, color: scheme.outline),
                      ),
                    ),
                if (level == 0 && lines > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      t('输出 $lines 行', '$lines lines of output'),
                      style: TextStyle(fontSize: 11, color: scheme.outline),
                    ),
                  ),
                if (shown != null)
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(top: 4),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SelectableText(
                      shown,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        fontFamily: 'monospace',
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (canExpand)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                      ),
                      onPressed: () => setState(() => _expanded = !_expanded),
                      child: Text(
                        _expanded
                            ? t('收起输出', 'Show less')
                            : t('展开全部输出', 'Show all output'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
