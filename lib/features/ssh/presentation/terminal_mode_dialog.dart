import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/proot_debug_prefs.dart';
import '../application/terminal/guest_exec_shim.dart';
import '../application/terminal_mode_prefs.dart';
import 'ssh_text.dart';

/// Lets the person choose how new local and Debian terminals handle input,
/// with what each mode is good and bad at.
Future<void> showTerminalModeDialog(BuildContext context) async {
  var mode = await TerminalModePrefs.load();
  var display = await TerminalModePrefs.loadDebianDisplay();
  var debug = await ProotDebugPrefs.load();
  await GuestExecShim.ensureSource();
  final shimInstalled = await GuestExecShim.isInstalled();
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
                  '输入由 shell 自己处理：方向键、历史、Tab 补全、全屏程序可用。长命令怎么显示，本机 Shell 和 Debian 终端一起按下面的选项来。',
                  'The shell handles input itself: arrow keys, history, Tab completion and full-screen programs work. How long commands are shown, for the local shell and the Debian terminal together, follows the option below.',
                ),
                const Divider(),
                Text(
                  t(
                    'PTY 模式下的长命令显示（本机 Shell 和 Debian 终端一起变）',
                    'Long commands in PTY mode (local shell and Debian terminal together)',
                  ),
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                displayOption(
                  DebianPtyDisplay.wrap,
                  '折行显示',
                  'Wrap',
                  '命令折行，完整显示，复制和选文本都是完整的。Debian 终端用 bash 折行；Android 自带的 sh 做不到折行，所以本机 Shell 会用传统引擎打开（同样折行完整，但没有 Tab 补全和光标移动）。缺点：Debian 里命令折到多行后旋转屏幕，可能出现空行，或删除停在行首。',
                  'Long commands wrap and show in full, so copying and selecting get everything. The Debian terminal wraps in bash; Android\'s own sh cannot wrap, so the local shell opens with the classic engine (also wrapped and complete, but without Tab completion or cursor movement). Downside: in Debian, after a rotation a command wrapped over several rows can leave blank rows or stop deletion at a row start.',
                ),
                displayOption(
                  DebianPtyDisplay.scroll,
                  '单行滚动，执行后补全',
                  'One line, full text after running',
                  '输入时只显示光标附近一段，旋转屏幕不会错乱，Tab 补全和光标移动都在。Debian 终端：按回车后用暗色再打印一次完整命令（命令接近屏幕宽度时）。本机 Shell：每条命令执行时都会再完整打印一遍（Android 自带的 sh 没法只对长命令这样）。复制就不会缺字。',
                  'While typing, only the part near the cursor is shown, so rotating is safe, and Tab completion and cursor movement work. Debian terminal: after Enter the full command is printed once more in a dim colour (when it is about as long as the screen is wide). Local shell: every command is printed once more in full when it runs (Android\'s own sh cannot do that for long commands only). Copying is complete either way.',
                ),
                const Divider(),
                Text(
                  t(
                    'Debian 脚本兼容层（实验）',
                    'Debian script compatibility (experimental)',
                  ),
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  t(
                    '这台手机上，在 Debian 里直接运行以 #! 开头的脚本会报“bad interpreter: Bad address”，apt 的签名检查、dpkg 的安装脚本、./configure 都会因此失败。装上这个小库后，脚本改由解释器直接启动。',
                    'On this phone, running a script that starts with #! directly inside Debian fails with "bad interpreter: Bad address", which breaks apt signature checks, dpkg install scripts and ./configure. With this small library, scripts are started through their interpreter instead.',
                  ),
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Text(
                  shimInstalled
                      ? t(
                          '状态：已安装，新开的 Debian 终端会自动启用。关闭它：rm ${GuestExecShim.guestLibraryPath}',
                          'Status: installed; new Debian terminals use it. To turn it off: rm ${GuestExecShim.guestLibraryPath}',
                        )
                      : t(
                          '状态：未安装。在 Debian 终端里运行下面这一行，编译一次（Debian 里要有 gcc）：',
                          'Status: not installed. Run this line once in a Debian terminal (Debian needs gcc):',
                        ),
                  style: Theme.of(ctx).textTheme.bodySmall,
                ),
                if (!shimInstalled) ...[
                  const SizedBox(height: 4),
                  SelectableText(
                    GuestExecShim.compileCommand,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.copy, size: 16),
                    label: Text(t('复制命令', 'Copy the command')),
                    onPressed: () => Clipboard.setData(
                      const ClipboardData(text: GuestExecShim.compileCommand),
                    ),
                  ),
                ],
                const Divider(),
                Text(
                  t('排查用：proot 调试信息', 'Troubleshooting: proot debug output'),
                  style: Theme.of(ctx).textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final entry in <(ProotDebugLevel, String, String)>[
                      (ProotDebugLevel.off, '关', 'Off'),
                      (ProotDebugLevel.brief, '简要', 'Brief'),
                      (ProotDebugLevel.detailed, '详细', 'Detailed'),
                    ])
                      ChoiceChip(
                        label: Text(t(entry.$2, entry.$3)),
                        selected: debug == entry.$1,
                        onSelected: (_) async {
                          await ProotDebugPrefs.save(entry.$1);
                          setState(() => debug = entry.$1);
                        },
                      ),
                  ],
                ),
                Text(
                  t(
                    '打开后，新开的 Debian 终端里 proot 会把自己的调试信息直接打印在终端里（内容很多），只用来查 Debian 里的问题，平时请保持“关”。',
                    'When on, proot prints its own debug output into new Debian terminals (a lot of it). Only for finding problems inside Debian; keep it Off otherwise.',
                  ),
                  style: Theme.of(ctx).textTheme.bodySmall,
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
