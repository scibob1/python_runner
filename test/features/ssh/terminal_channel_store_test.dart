import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/cast_store.dart';
import 'package:python_runner/features/ssh/application/log/terminal_channel_store.dart';

void main() {
  late Directory dir;
  late CastStore casts;
  late TerminalChannelStore store;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('channel');
    casts = CastStore(Directory('${dir.path}/casts'));
    store = TerminalChannelStore(
      directory: Directory('${dir.path}/terminal'),
      casts: casts,
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  CastWriter writer(String name) => CastWriter(
    store: () async => casts,
    name: name,
    size: () => (40, 20),
    enabled: () => true,
  );

  test('deleting everything removes the recordings too', () async {
    final cast = writer('a')..add('one');
    await store.deleteAll();
    expect(await casts.list(), isEmpty);

    // A session that is still open starts a new file with a header.
    cast.add('two');
    await cast.flush();
    final recording = await casts.read((await casts.list()).single.file);
    expect(recording.width, 40);
    expect(recording.events.single.data, 'two');
  });

  test('deleting old records keeps newer recordings', () async {
    await (writer('old')..add('x')).flush();
    await (writer('new')..add('y')).flush();
    File('${dir.path}/casts/old.cast').setLastModifiedSync(DateTime(2020));
    await store.deleteBefore(DateTime(2021));
    expect((await casts.list()).map((e) => e.name), ['new']);
  });
}
