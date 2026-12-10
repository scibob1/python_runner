import 'package:flutter/material.dart';

import '../application/terminal_mode_prefs.dart';
import 'ssh_text.dart';

/// Lets the person choose how new local and Debian terminals handle input,
/// with what each mode is good and bad at.
Future<void> showTerminalModeDialog(BuildContext context) async {
  var mode = await TerminalModePrefs.load();
  var display = await TerminalModePrefs.loadDebianDisplay();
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

        Widget displayOption(
          DebianPtyDisplay value,
          String titleZh,
          String titleEn,
          String bodyZh,
          String bodyEn,
        ) {
          final selected = display == value;
          return ListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            selected: selected,
            leading: Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
            ),
            title: Text(t(titleZh, titleEn)),
            subtitle: Text(t(bodyZh, bodyEn)),
            onTap: () async {
              await TerminalModePrefs.saveDebianDisplay(value);
              setState(() => display = value);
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
                  '输入由 shell 自己处理：方向键、历史、Tab 补全、全屏程序可用。本机 Shell 的长命令只显示光标附近一段（单行横向滚动），旋转屏幕不会错乱；Debian 终端的长命令显示见下面的选项。',
                  'The shell handles input itself: arrow keys, history, Tab completion and full-screen programs work. In the local shell a long command shows only the part near the cursor (one-line horizontal scrolling), so rotating is safe; for the Debian terminal see the option below.',
                ),
                const Divider(),
                Text(
                  t(
                    'PTY 模式下 Debian 终端的长命令显示',
                    'Long commands in the Debian terminal (PTY mode)',
                  ),
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                displayOption(
                  DebianPtyDisplay.wrap,
                  '折行显示',
                  'Wrap',
                  '完整显示，复制和选文本都是完整的。缺点：命令折到多行后旋转屏幕，可能出现空行，或删除停在行首。',
                  'Shown in full, so copying and selecting get everything. Downside: after a rotation a command wrapped over several rows can leave blank rows or stop deletion at a row start.',
                ),
                displayOption(
                  DebianPtyDisplay.scroll,
                  '单行滚动，执行后补全',
                  'One line, full text after running',
                  '输入时只显示光标附近一段，旋转屏幕不会错乱；按回车后会在下面用暗色再打印一次完整命令（命令接近屏幕宽度时），复制就不会缺字。',
                  'While typing, only the part near the cursor is shown, so rotating is safe. After Enter the full command is printed once more below in a dim colour (when it is about as long as the screen is wide), so copying is complete.',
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
