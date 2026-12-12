#!/usr/bin/env python3
"""Lets flutter_pty2 open the PTY slave on Android builds that hide /dev/pts.

On some Android builds an app may open /dev/ptmx but may not look inside
/dev/pts, so opening the slave by path fails with EACCES (the library then
reports "openpty failed: Permission denied"). The master can hand out its own
slave with ioctl(TIOCGPTPEER), which needs no path lookup. This script adds
that fallback to the library's C source in the pub cache. Run it after
`flutter pub get` and before any build. Safe to run twice; it fails loudly if
the library is not the version it was written for.
"""
import json
import pathlib
import sys
import urllib.parse

VERSION_DIR = 'flutter_pty2-4.0.0'
MARKER = '0x5441'
ANCHOR = """    *slave_fd = open(slave_name, O_RDWR | O_NOCTTY);
    if (*slave_fd < 0) {
        const int error_number = errno;
        close(*master_fd);"""
PATCHED = """    *slave_fd = open(slave_name, O_RDWR | O_NOCTTY);
    if (*slave_fd < 0 && (errno == EACCES || errno == EPERM)) {
        // Some Android builds do not let an app look inside /dev/pts, so the
        // slave cannot be opened by path. The master can hand out its own
        // slave directly (TIOCGPTPEER, Linux 4.13+).
        *slave_fd = ioctl(*master_fd, 0x5441, O_RDWR | O_NOCTTY);
    }
    if (*slave_fd < 0) {
        const int error_number = errno;
        close(*master_fd);"""


def package_root(config_path: pathlib.Path) -> pathlib.Path:
    config = json.loads(config_path.read_text(encoding='utf-8'))
    for package in config['packages']:
        if package['name'] != 'flutter_pty2':
            continue
        uri = package['rootUri']
        if uri.startswith('file://'):
            return pathlib.Path(urllib.parse.unquote(urllib.parse.urlparse(uri).path))
        return (config_path.parent / uri).resolve()
    sys.exit('flutter_pty2 is not in %s' % config_path)


def main() -> None:
    config_path = pathlib.Path('.dart_tool/package_config.json')
    if not config_path.exists():
        sys.exit('run `flutter pub get` first (%s is missing)' % config_path)
    root = package_root(config_path)
    if root.name != VERSION_DIR:
        sys.exit('expected %s, found %s: update this patch' % (VERSION_DIR, root.name))
    source = root / 'src' / 'unix' / 'pty_unix_spawn.c'
    text = source.read_text(encoding='utf-8')
    if MARKER in text:
        print('flutter_pty2 already patched:', source)
        return
    if text.count(ANCHOR) != 1:
        sys.exit('anchor not found exactly once in %s: update this patch' % source)
    source.write_text(text.replace(ANCHOR, PATCHED), encoding='utf-8', newline='')
    print('flutter_pty2 patched:', source)


if __name__ == '__main__':
    main()
