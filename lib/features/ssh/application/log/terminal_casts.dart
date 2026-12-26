import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'cast_store.dart';
import 'log_record.dart';
import 'terminal_logs.dart';

Future<CastStore?>? _store;

/// The recordings of this app, next to the other terminal logs.
Future<CastStore?> terminalCastStore() => _store ??= _open();

Future<CastStore?> _open() async {
  try {
    final support = await getApplicationSupportDirectory();
    // Also reads whether recording is switched on.
    await TerminalLogs.instance.store(LogChannel.terminal);
    return CastStore(Directory('${support.path}/terminal_logs/casts'));
  } catch (_) {
    return null;
  }
}

/// The writer of a session's recording. Servers are not recorded: their output
/// names them, and the logs must not.
CastWriter? terminalCastWriter({
  required String id,
  required String kind,
  required (int, int) Function() size,
}) {
  if (kind == 'ssh') return null;
  String two(int n) => n.toString().padLeft(2, '0');
  final now = DateTime.now();
  final stamp = '${now.year}${two(now.month)}${two(now.day)}-'
      '${two(now.hour)}${two(now.minute)}${two(now.second)}';
  return CastWriter(
    store: terminalCastStore,
    // Session ids read `local-1`; keep only the number.
    name: '$stamp-$kind-${id.split('-').last}',
    size: size,
    enabled: () => TerminalLogs.instance.recordTerminal,
  );
}
