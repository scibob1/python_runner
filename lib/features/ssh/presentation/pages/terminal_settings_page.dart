import 'dart:async';

import 'package:flutter/material.dart';

import '../../application/terminal_mode_prefs.dart';
import '../ssh_text.dart';

/// How new local and Debian terminals handle input and how long PTY commands are
/// shown, with what each choice is good and bad at.
class TerminalSettingsPage extends StatefulWidget {
  const TerminalSettingsPage({super.key});

  @override
  State<TerminalSettingsPage> createState() => _TerminalSettingsPageState();
}

class _TerminalSettingsPageState extends State<TerminalSettingsPage> {
  TerminalMode _mode = TerminalMode.classic;
  PtyLineDisplay _display = PtyLineDisplay.wrap;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final mode = await TerminalModePrefs.load();
    final display = await TerminalModePrefs.loadLineDisplay();
    if (!mounted) return;
    setState(() {
      _mode = mode;
      _display = display;
      _loaded = true;
    });
  }

  Widget _radio(bool selected) => Icon(
    selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
  );

  Widget _section(String text) => Padding(
    padding: const EdgeInsets.only(top: 20, bottom: 4),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall),
  );

  Widget _note(String text) =>
      Text(text, style: Theme.of(context).textTheme.bodySmall);

  Widget _modeOption(
    SshText t,
    TerminalMode value,
    String titleZh,
    String titleEn,
    String bodyZh,
    String bodyEn,
  ) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      selected: _mode == value,
      leading: _radio(_mode == value),
      title: Text(t(titleZh, titleEn)),
      subtitle: Text(t(bodyZh, bodyEn)),
      onTap: () async {
        await TerminalModePrefs.save(value);
        if (mounted) setState(() => _mode = value);
      },
    );
  }

  Widget _displayOption(
    SshText t,
    PtyLineDisplay value,
    String titleZh,
    String titleEn,
    String bodyZh,
    String bodyEn,
  ) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      dense: true,
      selected: _display == value,
      leading: _radio(_display == value),
      title: Text(t(titleZh, titleEn)),
      subtitle: Text(t(bodyZh, bodyEn)),
      onTap: () async {
        await TerminalModePrefs.saveLineDisplay(value);
        if (mounted) setState(() => _display = value);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(t('终端模式', 'Terminal mode'))),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                _modeOption(
                  t,
                  TerminalMode.classic,
                  '传统模式（应用内行编辑）',
                  'Classic (the app edits the line)',
                  '长命令折行后完整显示。缺点：横屏或旋转屏幕后，在折行处删除可能卡住；不能移动光标位置；Tab 没有补全；没有 vim、top 这类全屏程序。',
                  'Long commands wrap and show in full. Downsides: after a rotation, deleting across a wrapped row can get stuck; the cursor cannot be moved; Tab does not complete; no full-screen programs such as vim or top.',
                ),
                _modeOption(
                  t,
                  TerminalMode.pty,
                  'PTY 模式（真终端）',
                  'PTY (a real terminal)',
                  '输入由 shell 自己处理：方向键、历史、Tab 补全、全屏程序可用。长命令怎么显示，本机 Shell 和 Debian 终端一起按下面的选项来。PTY 打不开时会自动改用传统模式。',
                  'The shell handles input itself: arrow keys, history, Tab completion and full-screen programs work. How long commands are shown, for the local shell and the Debian terminal together, follows the option below. If the PTY cannot be opened, the classic mode is used instead.',
                ),
                _section(
                  t(
                    'PTY 模式下的长命令显示（本机 Shell 和 Debian 终端一起变）',
                    'Long commands in PTY mode (local shell and Debian terminal together)',
                  ),
                ),
                _displayOption(
                  t,
                  PtyLineDisplay.wrap,
                  '折行显示',
                  'Wrap',
                  '命令折行，完整显示，复制和选文本都是完整的。Debian 终端用 bash 折行；Android 自带的 sh 做不到折行，所以本机 Shell 会用传统引擎打开（同样折行完整，但没有 Tab 补全和光标移动）。缺点：Debian 里命令折到多行后旋转屏幕，可能出现空行，或删除停在行首。',
                  "Long commands wrap and show in full, so copying and selecting get everything. The Debian terminal wraps in bash; Android's own sh cannot wrap, so the local shell opens with the classic engine (also wrapped and complete, but without Tab completion or cursor movement). Downside: in Debian, after a rotation a command wrapped over several rows can leave blank rows or stop deletion at a row start.",
                ),
                _displayOption(
                  t,
                  PtyLineDisplay.scroll,
                  '单行滚动，执行后补全',
                  'One line, full text after running',
                  '输入时只显示光标附近一段，旋转屏幕不会错乱，Tab 补全和光标移动都在。Debian 终端：按回车后用暗色再打印一次完整命令（命令接近屏幕宽度时）。本机 Shell：每条命令执行时都会再完整打印一遍（Android 自带的 sh 没法只对长命令这样）。复制就不会缺字。',
                  "While typing, only the part near the cursor is shown, so rotating is safe, and Tab completion and cursor movement work. Debian terminal: after Enter the full command is printed once more in a dim colour (when it is about as long as the screen is wide). Local shell: every command is printed once more in full when it runs (Android's own sh cannot do that for long commands only). Copying is complete either way.",
                ),
                const SizedBox(height: 16),
                _note(
                  t(
                    '只影响之后新建的“本机 Shell”和“Debian 终端”，已打开的不变。',
                    'Only affects new "Local shell" and "Debian terminal" sessions; open ones stay as they are.',
                  ),
                ),
              ],
            ),
    );
  }
}
