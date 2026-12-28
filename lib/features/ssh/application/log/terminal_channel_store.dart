import 'cast_store.dart';
import 'segmented_log_store.dart';

/// The terminal log. Its recordings (for replay) show the same output, so
/// deleting everything, or everything old, takes them along. Deleting a single
/// session leaves them; the replay list can delete them one by one.
class TerminalChannelStore extends SegmentedLogStore {
  TerminalChannelStore({required super.directory, required this.casts});

  final CastStore casts;

  @override
  Future<void> deleteAll() async {
    await super.deleteAll();
    // Output still waiting to be written would otherwise come back.
    await CastWriter.flushAll();
    await casts.deleteAll();
  }

  @override
  Future<int> deleteBefore(DateTime cutoff) async {
    final removed = await super.deleteBefore(cutoff);
    await casts.deleteBefore(cutoff);
    return removed;
  }
}
