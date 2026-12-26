/// Finds the shell prompt that output ends with, so that the log can put it in
/// front of the command typed at it (with the real `#` or `$`) instead of
/// leaving it at the end of the previous output.
library;

/// The last line of a prompt: `user@host:~#`, `[root@box ~]$`, `└─#`, `~ $`,
/// `sh-5.1$`, Android's `1|phone:/ $`, or a bare `#` / `$`. A line that only
/// happens to end in `#` or `$` does not match.
final RegExp _lastLine = RegExp(
  r'^(?:\([^()\n]*\) ?)?'
  r'(?:[\w.+-]+@[\w.-]+(?:[: ][^\n#$]*?)?'
  r'|\[[^\]\n]*\]'
  r'|└─+(?:\([^()\n]*\))?'
  r'|(?:\d+\|)?(?:[\w.+-]*:)?[~/][^\s#$]*'
  r'|(?:ba|da|z)?sh(?:-[\d.]+)?'
  r')? ?[#$]$',
);

class SplitOutput {
  const SplitOutput(this.body, this.prompt);

  /// The output without the prompt.
  final String body;

  /// The prompt, one or two lines, or null when the text does not end in one.
  final String? prompt;
}

SplitOutput splitPrompt(String text) {
  final lines = text.split('\n');
  var end = lines.length;
  while (end > 0 && lines[end - 1].trim().isEmpty) {
    end--;
  }
  if (end == 0 || !_lastLine.hasMatch(lines[end - 1].trimRight())) {
    return SplitOutput(text, null);
  }
  var start = end - 1;
  // Two-line prompts (Kali and the like) draw their first line with `┌──`.
  if (start > 0 && lines[start - 1].startsWith('┌─')) start--;
  return SplitOutput(
    lines.sublist(0, start).join('\n').trimRight(),
    lines.sublist(start, end).map((line) => line.trimRight()).join('\n'),
  );
}
