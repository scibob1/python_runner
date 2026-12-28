import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/terminal/output_ring.dart';

void main() {
  test('keeps the newest characters across pieces', () {
    final ring = OutputRing(capacity: 10, chunkSize: 4)
      ..append('abc')
      ..append('defgh')
      ..append('ijklm');
    expect(ring.end, 13);
    final slice = ring.read(0);
    expect(slice.dropped, isTrue);
    expect(slice.text, 'defghijklm');
    expect(slice.next, 13);
  });

  test('reads on from a cursor, a few characters at a time', () {
    final ring = OutputRing(chunkSize: 4)..append('hello ');
    final first = ring.read(0, maxChars: 4);
    expect(first.text, 'hell');
    ring.append('world');
    final rest = ring.read(first.next);
    expect(rest.text, 'o world');
    expect(ring.read(rest.next).text, '');
  });

  test('one piece longer than the whole ring keeps its end', () {
    final ring = OutputRing(capacity: 5)..append('0123456789');
    expect(ring.read(0).text, '56789');
    expect(ring.end, 10);
  });
}
