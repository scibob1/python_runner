import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../application/terminal/debian_shell_bridge.dart';
import '../application/terminal/proot_loader_probe.dart';
import 'ssh_text.dart';

/// Measures how often Debian programs end with exit 182 and records why.
class LoaderProbePage extends StatefulWidget {
  const LoaderProbePage({super.key});

  @override
  State<LoaderProbePage> createState() => _LoaderProbePageState();
}

class _LoaderProbePageState extends State<LoaderProbePage> {
  bool _running = false;
  String _text = '';

  Future<void> _run() async {
    final t = SshText.of(context);
    const bridge = DebianShellBridge();
    setState(() => _running = true);
    void say(String zh, String en) {
      if (mounted) setState(() => _text = t(zh, en));
    }

    String result;
    var tempDir = '';
    try {
      final launch = await bridge.prepare();
      tempDir = launch.tempDir;
      say(
        '第 1 步：原加载器跑 200 次…请保持在前台',
        'Step 1: 200 runs with the original loader… keep the app in front',
      );
      final quiet = await runProbeRound(launch, probeScript(200));
      final path = retryLoaderPath(launch);
      final loader = await File(path).exists() ? path : null;
      ProbeRound? fallback;
      if (loader != null) {
        say(
          '第 2 步：新加载器跑 200 次…\n${quiet.describe()}',
          'Step 2: 200 runs with the new loader…\n${quiet.describe()}',
        );
        fallback = await runProbeRound(
          launch,
          probeScript(200),
          loader: loader,
        );
      }
      final trace = ProotTraceCollector();
      ProbeRound? traced;
      // Only a failure that is still there is worth the slow, verbose round.
      final last = fallback ?? quiet;
      if (last.failureCount > 0 || !last.finished) {
        say('第 3 步：抓取一次失败的系统调用（较慢）…', 'Step 3: tracing one failure (slower)…');
        traced = await runProbeRound(
          launch,
          probeScript(150, stopAtFirstFailure: true),
          verbose: 4,
          loader: loader,
          onTrace: trace.add,
        );
      }
      result = probeReport(
        compatMode: launch.compatMode,
        quiet: quiet,
        fallback: fallback,
        traced: traced,
        trace: trace,
      );
    } catch (e) {
      result = t('探测失败：$e', 'The probe failed: $e');
    } finally {
      await bridge.release(tempDir);
    }
    if (!mounted) return;
    setState(() {
      _running = false;
      _text = result;
    });
  }

  Future<void> _copy() async {
    final t = SshText.of(context);
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: _text));
    messenger.showSnackBar(SnackBar(content: Text(t('已复制', 'Copied'))));
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(t('退出码 182 探测', 'Exit 182 probe')),
        actions: [
          IconButton(
            icon: const Icon(Icons.copy_all_outlined),
            tooltip: t('复制全部', 'Copy all'),
            onPressed: _running || _text.isEmpty
                ? null
                : () => unawaited(_copy()),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton(
              onPressed: _running ? null : () => unawaited(_run()),
              child: Text(t('开始探测', 'Start')),
            ),
            if (_running) const LinearProgressIndicator(),
            const SizedBox(height: 12),
            SelectableText(
              _text,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
