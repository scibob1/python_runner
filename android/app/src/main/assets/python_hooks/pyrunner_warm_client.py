#!/usr/bin/env python3
"""Client of the warm runtime (see pyrunner_warm_server.py).

    python3 -B -S pyrunner_warm_client.py run --socket PATH --request-b64 BASE64
    python3 -B -S pyrunner_warm_client.py status --socket PATH
    python3 -B -S pyrunner_warm_client.py stop --socket PATH
    python3 -B -S pyrunner_warm_client.py file --socket PATH SCRIPT [ARG...]

`run` takes a JSON request {"code", "cwd", "env", "python", "flags"}: the code is the same
launcher a cold start would run with `python <flags> -c <code>`. The client asks the server
to run it in a forked, already warmed-up child and relays stdin/stdout/stderr and the exit
status. When there is no server, or it refuses the run (stale site-packages, a different
environment, too many runs), the client replaces itself with exactly that cold command, so a
run never fails because the warm runtime is unavailable.

`file` is what the `pyrun` command of the Debian terminal calls: it runs a script file in the
warm process, or as a plain `python3 SCRIPT` when that is not possible.

This file is started for every script, so it only imports what it needs and avoids argparse.
"""
import os
import sys

import json
import select
import signal
import socket
import struct

_HEADER = struct.Struct(">cI")
_FORWARD = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)


def pack(kind, payload=b""):
    return _HEADER.pack(kind, len(payload)) + payload


class Frames:
    def __init__(self):
        self.buffer = bytearray()

    def feed(self, data):
        self.buffer += data
        frames = []
        while len(self.buffer) >= _HEADER.size:
            kind, length = _HEADER.unpack_from(self.buffer)
            if len(self.buffer) < _HEADER.size + length:
                break
            frames.append((kind, bytes(self.buffer[_HEADER.size:_HEADER.size + length])))
            del self.buffer[:_HEADER.size + length]
        return frames


def write_all(fd, data):
    view = memoryview(data)
    while view:
        try:
            written = os.write(fd, view)
        except BlockingIOError:
            select.select([], [fd], [])
            continue
        view = view[written:]


def cold(request, reason):
    """Replace this process with the cold launcher."""
    plain = request.get("cold_argv")
    # someone who typed `pyrun` is told why the run is not a warm one
    if plain or os.environ.get("PYRUNNER_WARM_DEBUG"):
        write_all(2, ("[warm] cold start: %s\n" % reason).encode())
    python = request["python"]
    os.chdir(request["cwd"])
    args = plain or list(request.get("flags", [])) + ["-c", request["code"]]
    os.execve(python, [python] + args, request["env"])


def connect(path, timeout=2.0):
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.settimeout(timeout)
    sock.connect(path)
    return sock


def read_frames(sock, frames, count=1):
    """Blocking read until at least `count` frames are available."""
    result = []
    while len(result) < count:
        data = sock.recv(65536)
        if not data:
            return result
        result += frames.feed(data)
    return result


def run(socket_path, request):
    try:
        sock = connect(socket_path)
        sock.sendall(pack(b"R", json.dumps(request).encode()))
        frames = Frames()
        first = read_frames(sock, frames)
    except (OSError, ValueError) as exc:
        return cold(request, "no server (%s)" % exc)
    if not first or first[0][0] != b"A":
        reason = "refused"
        if first and first[0][0] == b"N":
            try:
                reason = json.loads(first[0][1].decode())["reason"]
            except (ValueError, KeyError):
                pass
        return cold(request, reason)
    pending = first[1:]
    sock.settimeout(None)

    wake_r, wake_w = os.pipe()
    os.set_blocking(wake_w, False)
    signal.set_wakeup_fd(wake_w, warn_on_full_buffer=False)
    for number in _FORWARD:
        signal.signal(number, lambda *_: None)

    stdin_open = True
    exit_info = None
    out_fds = {b"O": 1, b"X": 2}
    while exit_info is None:
        for kind, payload in pending:
            if kind in out_fds:
                write_all(out_fds[kind], payload)
            elif kind == b"Z":
                exit_info = json.loads(payload.decode())
        pending = []
        if exit_info is not None:
            break
        watch = [sock, wake_r] + ([0] if stdin_open else [])
        try:
            readable, _, _ = select.select(watch, [], [])
        except InterruptedError:
            continue
        if wake_r in readable:
            for number in os.read(wake_r, 64):
                if number in _FORWARD:
                    sock.sendall(pack(b"S", bytes([number])))
        if stdin_open and 0 in readable:
            try:
                data = os.read(0, 65536)
            except OSError:
                data = b""
            sock.sendall(pack(b"I", data) if data else pack(b"E"))
            if not data:
                stdin_open = False
        if sock in readable:
            data = sock.recv(65536)
            if not data:
                write_all(2, b"[warm] connection to the warm runtime was lost\n")
                return 1
            pending = frames.feed(data)
    signal.set_wakeup_fd(-1)
    if exit_info.get("signal"):
        signal.signal(exit_info["signal"], signal.SIG_DFL)
        os.kill(os.getpid(), exit_info["signal"])
    return int(exit_info.get("code", 0))


def simple_command(socket_path, kind):
    try:
        sock = connect(socket_path)
        sock.sendall(pack(kind))
        frames = Frames()
        reply = read_frames(sock, frames)
    except OSError as exc:
        write_all(1, (json.dumps({"running": False, "error": str(exc)}) + "\n").encode())
        return 1
    if not reply or reply[0][0] != b"A":
        # connected but the server closed the connection without answering (for example it
        # rejected this client): that is not a usable server
        write_all(1, (json.dumps({"running": False, "error": "no reply from the server"}) + "\n").encode())
        return 1
    info = json.loads(reply[0][1].decode() or "{}")
    info["running"] = True
    write_all(1, (json.dumps(info) + "\n").encode())
    return 0


# The child's output is a pipe, which Python would buffer in blocks: flush by line instead.
_FILE_LAUNCHER = """import os, runpy, sys
path, args = %r, %r
sys.argv = [path] + args
sys.path.insert(0, os.path.dirname(os.path.abspath(path)))
for stream in (sys.stdout, sys.stderr):
    stream.reconfigure(line_buffering=True)
runpy.run_path(path, run_name="__main__")
"""


def file_request(script, args):
    return {"protocol": 1, "code": _FILE_LAUNCHER % (script, list(args)), "cwd": os.getcwd(),
            "env": dict(os.environ), "python": sys.executable, "cold_argv": [script] + list(args)}


def option(argv, name):
    if name in argv:
        index = argv.index(name)
        if index + 1 < len(argv):
            return argv[index + 1]
    return None


def main(argv):
    command = argv[1] if len(argv) > 1 else ""
    if command == "file":
        # positional, so that the script's own arguments are left alone
        if len(argv) < 5 or argv[2] != "--socket":
            write_all(2, b"usage: pyrun SCRIPT [ARG...]\n")
            return 2
        return run(argv[3], file_request(argv[4], argv[5:]))
    socket_path = option(argv, "--socket")
    if not socket_path or command not in ("run", "status", "stop"):
        write_all(2, b"usage: pyrunner_warm_client.py run|status|stop --socket PATH [--request-b64 B64]\n")
        return 2
    if command == "status":
        return simple_command(socket_path, b"P")
    if command == "stop":
        return simple_command(socket_path, b"Q")
    import base64
    encoded = option(argv, "--request-b64")
    if not encoded:
        write_all(2, b"--request-b64 is required\n")
        return 2
    return run(socket_path, json.loads(base64.b64decode(encoded)))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
