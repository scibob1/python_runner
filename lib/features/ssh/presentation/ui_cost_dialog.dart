import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../application/log/ui_cost.dart';
import 'ssh_text.dart';

bool _watchingFrames = false;

void _onFrames(List<FrameTiming> timings) {
  for (final timing in timings) {
    UiCost.add('frame build', timing.buildDuration);
    UiCost.add('frame raster', timing.rasterDuration);
  }
}

void _watchFrames() {
  if (_watchingFrames) return;
  _watchingFrames = true;
  SchedulerBinding.instance.addTimingsCallback(_onFrames);
}

/// Shows the times collected by [UiCost]. Frames are counted from the first
/// time this is opened.
Future<void> showUiCostDialog(BuildContext context) {
  _watchFrames();
  final report = UiCost.report();
  return showDialog<void>(
    context: context,
    builder: (ctx) {
      final t = SshText.of(ctx);
      return AlertDialog(
        title: Text(t('耗时统计', 'Time spent')),
        content: SingleChildScrollView(
          child: SelectableText(
            report,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              UiCost.reset();
              Navigator.pop(ctx);
            },
            child: Text(t('清零', 'Reset')),
          ),
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: report)),
            child: Text(t('复制', 'Copy')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('关闭', 'Close')),
          ),
        ],
      );
    },
  );
}
