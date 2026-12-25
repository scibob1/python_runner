import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../application/warm_prefs.dart';
import 'ssh_text.dart';

/// Lets the user turn the warm Python runtime on and choose what it imports
/// ahead of time.
Future<void> showWarmRuntimeDialog(BuildContext context) async {
  final support = (await getApplicationSupportDirectory()).path;
  final current = await loadWarmSettings(support);
  if (!context.mounted) return;
  final result = await showDialog<WarmSettings>(
    context: context,
    builder: (_) => _WarmDialog(current: current, supportDir: support),
  );
  if (result != null) await saveWarmSettings(support, result);
}

class _WarmDialog extends StatefulWidget {
  const _WarmDialog({required this.current, required this.supportDir});

  final WarmSettings current;
  final String supportDir;

  @override
  State<_WarmDialog> createState() => _WarmDialogState();
}

class _WarmDialogState extends State<_WarmDialog> {
  late bool _enabled = widget.current.enabled;
  late final TextEditingController _preload =
      TextEditingController(text: widget.current.preload);

  @override
  void dispose() {
    _preload.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final installed = importableModules(debianPackageDirs(widget.supportDir));
    final chosen = await showDialog<List<String>>(
      context: context,
      builder: (_) => _ModulePicker(
        installed: installed,
        chosen: parsePreload(_preload.text),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => _preload.text = chosen.join(','));
  }

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    return AlertDialog(
      title: Text(t('预热运行环境', 'Warm runtime')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(t('启用预热', 'Enable warm runtime')),
              value: _enabled,
              onChanged: (value) => setState(() => _enabled = value),
            ),
            TextField(
              controller: _preload,
              autocorrect: false,
              minLines: 1,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: t('预加载的模块', 'Modules to preload'),
                helperText: t(
                  '填导入名，逗号分隔，如 numpy,sklearn',
                  'Import names, comma separated, e.g. numpy,sklearn',
                ),
              ),
            ),
            TextButton.icon(
              onPressed: _pick,
              icon: const Icon(Icons.checklist, size: 18),
              label: Text(t('从已装包中选择…', 'Choose from installed…')),
            ),
            Text(
              t(
                '目前只对脚本页运行的脚本生效。修改列表后，下一次运行会重启预热服务（这一次按普通方式启动）。预加载越多，占用内存越多。',
                'Used by scripts run from the script page. After a change the next run restarts the warm server (and starts the normal way). More modules use more memory.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            WarmSettings(enabled: _enabled, preload: _preload.text),
          ),
          child: Text(t('保存', 'Save')),
        ),
      ],
    );
  }
}

class _ModulePicker extends StatefulWidget {
  const _ModulePicker({required this.installed, required this.chosen});

  final List<String> installed;
  final List<String> chosen;

  @override
  State<_ModulePicker> createState() => _ModulePickerState();
}

class _ModulePickerState extends State<_ModulePicker> {
  late final Set<String> _chosen = widget.chosen.toSet();
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final t = SshText.of(context);
    final shown = widget.installed
        .where((name) => name.toLowerCase().contains(_filter))
        .toList();
    return AlertDialog(
      title: Text(t('已装的模块', 'Installed modules')),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              autocorrect: false,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: t('搜索', 'Search'),
              ),
              onChanged: (value) =>
                  setState(() => _filter = value.trim().toLowerCase()),
            ),
            Flexible(
              child: shown.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(t('没有找到', 'Nothing found')),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: shown.length,
                      itemBuilder: (_, index) {
                        final name = shown[index];
                        return CheckboxListTile(
                          dense: true,
                          title: Text(name),
                          value: _chosen.contains(name),
                          onChanged: (value) => setState(() {
                            if (value ?? false) {
                              _chosen.add(name);
                            } else {
                              _chosen.remove(name);
                            }
                          }),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _chosen.toList()),
          child: Text(t('确定', 'OK')),
        ),
      ],
    );
  }
}
