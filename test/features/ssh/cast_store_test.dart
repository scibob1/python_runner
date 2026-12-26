import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/cast_store.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('cast'));
  tearDown(() => dir.deleteSync(recursive: true));

  CastWriter writer(CastStore store, String name, {bool on = true}) =>
      CastWriter(
        store: () async => store,
        name: name,
        size: () => (40, 20),
        enabled: () => on,
      );

  test('appends over several writes and reads back', () async {
    final store = CastStore(dir);
    final cast = writer(store, '20261226-180312-debian-pty-1')..add('a\r\n');
    await cast.flush();
    cast.add('\x1b[32mb');
    await CastWriter.flushAll();
    final entry = (await store.list()).single;
    expect(entry.title, '12-26 18:03:12  debian-pty-1');
    final recording = await store.read(entry.file);
    expect(recording.width, 40);
    expect(recording.events.map((e) => e.data), ['a\r\n', '\x1b[32mb']);
  });

  test('records nothing while recording is off', () async {
    final store = CastStore(dir);
    await (writer(store, 'x', on: false)..add('a')).flush();
    expect(await store.list(), isEmpty);
  });

  test('stops a full file and drops the oldest ones', () async {
    final store = CastStore(dir, maxFileBytes: 120, maxTotalBytes: 300);
    for (final name in ['1', '2', '3']) {
      final cast = writer(store, name);
      for (var i = 0; i < 10; i++) {
        cast.add('0123456789');
      }
      await cast.flush();
    }
    final entries = await store.list();
    expect(entries.map((e) => e.name), ['3', '2']);
    final events = (await store.read(entries.first.file)).events;
    expect(events.last.data, contains('full'));
    expect(events.length, lessThan(10));
  });
}
