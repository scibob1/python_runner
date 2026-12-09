import 'package:flutter/material.dart';

import '../application/terminal_mode_prefs.dart';
import 'ssh_text.dart';

/// Lets the person choose how new local and Debian terminals handle input,
/// with what each mode is good and bad at.
Future<void> showTerminalModeDialog(BuildContext context) async {
  var mode = await TerminalModePrefs.load();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) {
        final t = SshText.of(ctx);
        Widget option(
          TerminalMode value,
          String titleZh,
          String titleEn,
          String bodyZh,
          String bodyEn,
        ) {
          final selected = mode == value;
          return ListTile(
            contentPadding: EdgeInsets.zero,
            selected: selected,
            leading: Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
            ),
            title: Text(t(titleZh, titleEn)),
            subtitle: Text(t(bodyZh, bodyEn)),
            onTap: () async {
              await TerminalModePrefs.save(value);
              setState(() => mode = value);
            },
          );
        }

        return AlertDialog(
          title: Text(t('终端模式', 'Terminal mode')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                option(
                  TerminalMode.classic,
                  '传统模式（应用内行编辑）',
                  'Classic (the app edits the line)',
                  '长命令折行后完整显示。缺点：横屏或旋转屏幕后，在折行处删除可能卡住；不能移动光标位置；Tab 没有补全；没有 vim、top 这类全屏程序。',
                  'Long commands wrap and show in full. Downsides: after a rotation, deleting across a wrapped row can get stuck; the cursor cannot be moved; Tab does not complete; no full-screen programs such as vim or top.',
                ),
                option(
                  TerminalMode.pty,
                  'PTY 模式（真终端）',
                  'PTY (a real terminal)',
                  '输入由 shell 自己处理：方向键、历史、Tab 补全、全屏程序可用。过长的命令只显示光标附近的一段（单行横向滚动），旋转屏幕不会错乱；缺点是看不到整条命令。',
                  'The shell handles input itself: arrow keys, history, Tab completion and full-screen programs work. A long command shows only the part near the cursor (one-line horizontal scrolling), so rotating the screen is safe; the downside is that the whole command is not visible.',
                ),
                const SizedBox(height: 8),
                Text(
                  t(
                    '只影响之后新建的“本机 Shell”和“Debian 终端”，已打开的不变。',
                    'Only affects new "Local shell" and "Debian terminal" sessions; open ones stay as they are.',
                  ),
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('完成', 'Done')),
            ),
          ],
        );
      },
    ),
  );
}
