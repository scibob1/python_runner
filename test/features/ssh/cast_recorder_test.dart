import 'package:flutter_test/flutter_test.dart';
import 'package:python_runner/features/ssh/application/log/cast_recorder.dart';

String _redacted(List<String> chunks, {List<String> hosts = const []}) {
  final events = [for (final c in chunks) CastEvent(Duration.zero, c)];
  return redactCast(events, hosts: hosts).map((e) => e.data).join();
}

void main() {
  test('hides a prompt host split by colors and chunks, and its mentions', () {
    final out = _redacted([
      '\x1b[32mroot@\x1b[1mmy',
      'box\x1b[0m:~# hostname\r\nmybox\r\n',
    ]);
    expect(out, isNot(contains('mybox')));
    expect(out, isNot(contains('box')));
    expect(out, contains('root@'));
    expect(out, contains('# hostname'));
  });

  test('hides the Kali prompt, window titles and the known host', () {
    final out = _redacted(
      ['\x1b]0;a@secret: ~\x07root㉿kali# ping Example.org\r\n'],
      hosts: ['example.org'],
    );
    expect(out, 'root㉿***# ping ***\r\n');
  });

  test('hides addresses and ports but keeps times and versions', () {
    final out = _redacted([
      '10.0.0.5 fe80::1ff:23 aa:bb:cc:dd:ee:ff port 2222 at 12:34:56 v1.2.3\r\n',
    ]);
    expect(out, '*** *** *** port *** at 12:34:56 v1.2.3\r\n');
  });

  test('hides a non-default port and leaves a reversed slice alone', () {
    final events = [
      const CastEvent(Duration.zero, 'ssh -p 2200 h:2200 x[::-1] 22000'),
    ];
    final out = redactCast(events, port: 2200).single.data;
    expect(out, 'ssh -p *** h:*** x[::-1] 22000');
  });

  test('drops the oldest output past the limit', () {
    final recorder = CastRecorder(maxChars: 5)
      ..add('abc')
      ..add('def');
    expect(recorder.events.map((e) => e.data), ['def']);
    expect(recorder.truncated, isTrue);
  });

  test('writes an asciicast header and one line per event', () {
    final lines = toAsciicast(
      const [CastEvent(Duration(seconds: 3), 'hi')],
      width: 40,
      height: 20,
      title: 'ssh',
    ).trim().split('\n');
    expect(lines.first, contains('"version":2'));
    expect(lines[1], '[0.0,"o","hi"]');
  });
}
