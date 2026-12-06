#!/usr/bin/env python3
"""Warm Python runtime server for the Debian runtime.

Under proot every system call is traced (about 0.45 ms each), so importing numpy costs
seconds on every script start. This server imports a configurable list of libraries once and
then forks a child per script: the child runs the same launcher code a cold start would run,
but the libraries are already in sys.modules.

    python3 pyrunner_warm_server.py serve --socket PATH [--preload numpy,matplotlib.pyplot]
                                          [--idle-exit SECONDS] [--max-runs N] [--watch DIR ...]
                                          [--peer-uid UID]

Protocol (AF_UNIX stream; frame = 1 byte type + 4 byte big-endian length + payload):
    client -> server   R run request (JSON)   I stdin bytes   E stdin EOF
                       S signal (1 byte)      P status        Q stop the server
    server -> client   A accepted (JSON)      N refused (JSON {"reason": ...})
                       O stdout bytes         X stderr bytes  Z exit (JSON {"code", "signal"})

A refused request is never an error: the client falls back to a cold start. Reasons:
"stale" (site-packages changed since the preload), "env" (an environment variable that
libraries read once at import differs), "busy", "version", "stopping".

The server is single threaded (selectors), so forking never happens while another thread
holds a lock. Standard library only. Start-up of the server itself is not time critical;
the client (pyrunner_warm_client.py) is.
"""
import builtins
import importlib
import json
import os
import selectors
import signal
import socket
import struct
import sys
import time
import types

PROTOCOL = 1
_HEADER = struct.Struct(">cI")
MAX_FRAME = 32 * 1024 * 1024
HIGH_WATER = 4 * 1024 * 1024
FORWARDED_SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)

# Read once while the interpreter or a library starts: a run whose value differs from the
# server's cannot use a warm process (it would silently keep the server's value). TZ is not in
# the list: the forked child applies it with time.tzset() (the app always passes a TZ, the
# server may have none, and measured on the device that alone made every run fall back cold).
SENSITIVE_ENV = frozenset((
    "LANG", "PYTHONIOENCODING", "PYTHONUTF8", "PYTHONUNBUFFERED", "PYTHONDONTWRITEBYTECODE",
    "PYTHONWARNINGS", "PYTHONOPTIMIZE", "PYTHONDEVMODE", "PYTHONMALLOC", "PYTHONFAULTHANDLER",
    "PYTHONHASHSEED", "PYTHONSAFEPATH", "PYTHONPYCACHEPREFIX", "PYTHONHOME", "PYTHONNOUSERSITE",
))
SENSITIVE_ENV_PREFIXES = ("OPENBLAS_", "OMP_", "MKL_", "NUMEXPR_", "VECLIB_", "GOTO_", "KMP_",
                          "BLIS_", "NUMBA_", "MPL", "LC_")


def pack(kind, payload=b""):
    return _HEADER.pack(kind, len(payload)) + payload


class FrameReader:
    def __init__(self):
        self.buffer = bytearray()

    def feed(self, data):
        self.buffer += data
        frames = []
        while len(self.buffer) >= _HEADER.size:
            kind, length = _HEADER.unpack_from(self.buffer)
            if length > MAX_FRAME:
                raise ValueError("frame too large")
            if len(self.buffer) < _HEADER.size + length:
                break
            frames.append((kind, bytes(self.buffer[_HEADER.size:_HEADER.size + length])))
            del self.buffer[:_HEADER.size + length]
        return frames


def env_conflicts(server_env, run_env):
    names = set(server_env) | set(run_env)
    return sorted(
        name for name in names
        if (name in SENSITIVE_ENV or name.startswith(SENSITIVE_ENV_PREFIXES))
        and server_env.get(name) != run_env.get(name))


def site_fingerprint(directories):
    result = {}
    for directory in directories:
        try:
            info = os.stat(directory)
            result[directory] = [info.st_mtime_ns, info.st_ino]
        except OSError:
            result[directory] = None
    return result


def default_watch_dirs(environ):
    entries = [e for e in environ.get("PYTHONPATH", "").split(":") if e]
    return [e for e in entries if "site-packages" in e or "dist-packages" in e]


def peer_uid(sock):
    try:
        data = sock.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i"))
        return struct.unpack("3i", data)[1]
    except (OSError, AttributeError, struct.error):
        return None


class Run:
    def __init__(self, conn, pid, stdin_fd, out_fd, err_fd):
        self.conn = conn
        self.pid = pid
        self.stdin_fd = stdin_fd
        self.out_fd = out_fd
        self.err_fd = err_fd
        self.pending_stdin = bytearray()
        self.stdin_eof = False
        self.status = None
        self.finished = False


class Conn:
    def __init__(self, sock):
        self.sock = sock
        self.reader = FrameReader()
        self.out = bytearray()
        self.run = None
        self.requested = False
        self.close_after_flush = False
        self.closed = False


class Server:
    def __init__(self, socket_path, preload, idle_exit=0, max_runs=8, watch=None, allowed_uid=None):
        self.socket_path = socket_path
        self.status_path = socket_path + ".json"
        self.preload = preload
        self.idle_exit = idle_exit
        self.max_runs = max_runs
        self.base_env = dict(os.environ)
        self.watch = list(watch) if watch else default_watch_dirs(os.environ)
        self.fingerprint = {}
        self.preloaded = []
        self.sel = selectors.DefaultSelector()
        self.registered = {}
        self.conns = set()
        self.runs = []
        self.listener = None
        self.wake_r = self.wake_w = None
        self.stopping = False
        self.restart_when_idle = False
        self.started = time.time()
        self.last_activity = time.time()
        # Only clients whose SO_PEERCRED uid equals this are served; None = no uid check (the socket
        # file is 0600 in the app's private directory). The value must come from the caller: under
        # proot the server cannot work out its own uid, because getuid() and the credentials of
        # socketpair / same-process connections report the fake root uid 0, while a connection
        # from another process reports the real app uid (measured on the HarmonyOS test device).
        self.allowed_uid = allowed_uid
        self.server_pythonpath = [e for e in self.base_env.get("PYTHONPATH", "").split(":") if e]

    # -- start-up -------------------------------------------------------------------------

    def log(self, message):
        sys.stderr.write("[warm %s] %s\n" % (time.strftime("%H:%M:%S"), message))
        sys.stderr.flush()

    def load_preloads(self):
        for name in self.preload:
            start = time.time()
            try:
                importlib.import_module(name)
                imported = time.time()
                self.preloaded.append({"name": name, "seconds": round(imported - start, 2), "ok": True,
                                       "warmup_seconds": self.warm_up(name)})
            except BaseException as exc:  # a broken optional library must not stop the server
                self.preloaded.append({"name": name, "seconds": round(time.time() - start, 2),
                                       "ok": False, "error": "%s: %s" % (type(exc).__name__, exc)})
                self.log("preload %s failed: %s: %s" % (name, type(exc).__name__, exc))
        self.fingerprint = site_fingerprint(self.watch)

    def warm_up(self, name):
        """Do once in the parent what the first use of a library costs in every forked child.

        matplotlib: the first figure draw after a fork still took about 1.1 s on the device
        (font and renderer set-up), so the parent draws one and closes it. Only for the Agg
        backend: a GUI backend would open a window or need a display, and the run's MPL* variables
        must equal the server's anyway. Returns the seconds spent (0.0 when nothing was done).
        """
        if name != "matplotlib.pyplot":
            return 0.0
        start = time.time()
        try:
            import matplotlib.pyplot as plt
            if str(plt.get_backend()).lower() != "agg":
                return 0.0
            figure = plt.figure()
            axes = figure.add_subplot()
            axes.plot([0, 1], [0, 1])
            axes.set_title("warm-up")
            figure.canvas.draw()
            plt.close(figure)
        except BaseException as exc:  # a failing warm-up only costs the speed-up
            self.log("matplotlib warm-up failed: %s: %s" % (type(exc).__name__, exc))
        return round(time.time() - start, 2)

    def open_listener(self):
        directory = os.path.dirname(self.socket_path)
        if directory:
            os.makedirs(directory, exist_ok=True)
        try:
            os.unlink(self.socket_path)
        except FileNotFoundError:
            pass
        listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        listener.bind(self.socket_path)
        os.chmod(self.socket_path, 0o600)
        listener.listen(16)
        listener.setblocking(False)
        self.listener = listener
        # A pipe, not a socketpair: set_wakeup_fd() fstat()s the descriptor, and under proot on
        # the HarmonyOS test device fstat on a socket fails with EBADF (measured with
        # os.fstat / signal.set_wakeup_fd on a socketpair end; pipes work).
        self.wake_r, self.wake_w = os.pipe()
        os.set_blocking(self.wake_r, False)
        os.set_blocking(self.wake_w, False)
        signal.set_wakeup_fd(self.wake_w, warn_on_full_buffer=False)
        signal.signal(signal.SIGCHLD, lambda *_: None)
        signal.signal(signal.SIGTERM, lambda *_: setattr(self, "stopping", True))
        signal.signal(signal.SIGINT, lambda *_: setattr(self, "stopping", True))
        self.set_events(self.listener, selectors.EVENT_READ, "listen")
        self.set_events(self.wake_r, selectors.EVENT_READ, "wake")

    def write_status(self):
        data = {
            "protocol": PROTOCOL, "pid": os.getpid(), "started": self.started, "ready": True,
            "preload": self.preloaded, "watch": self.fingerprint, "socket": self.socket_path,
            "python": sys.version.split()[0],
        }
        temporary = self.status_path + ".tmp"
        with open(temporary, "w", encoding="utf-8") as handle:
            json.dump(data, handle)
        os.replace(temporary, self.status_path)

    def status_payload(self):
        return json.dumps({
            "protocol": PROTOCOL, "pid": os.getpid(), "started": self.started,
            "preload": self.preloaded, "runs": len(self.runs), "stale": self.is_stale(),
            "uptime": round(time.time() - self.started, 1),
        }).encode()

    def is_stale(self):
        return site_fingerprint(self.watch) != self.fingerprint

    # -- selector helpers -----------------------------------------------------------------

    def set_events(self, fileobj, events, data):
        fd = fileobj if isinstance(fileobj, int) else fileobj.fileno()
        current = self.registered.get(fd)
        if events == 0:
            if current is not None:
                self.sel.unregister(fd)
                del self.registered[fd]
        elif current is None:
            self.sel.register(fd, events, data)
            self.registered[fd] = (events, data)
        elif current != (events, data):
            self.sel.modify(fd, events, data)
            self.registered[fd] = (events, data)

    def drop_fd(self, fd):
        if fd in self.registered:
            try:
                self.sel.unregister(fd)
            except (KeyError, ValueError, OSError):
                pass
            del self.registered[fd]

    # -- main loop ------------------------------------------------------------------------

    def serve(self):
        self.load_preloads()
        self.open_listener()
        self.write_status()
        self.log("ready: %s" % json.dumps(self.preloaded))
        try:
            self.loop()
        finally:
            self.shutdown()

    def loop(self):
        while not self.stopping:
            for key, events in self.sel.select(1.0):
                tag = key.data
                if tag == "listen":
                    self.accept()
                elif tag == "wake":
                    try:
                        while os.read(self.wake_r, 4096):
                            pass
                    except (BlockingIOError, InterruptedError):
                        pass
                elif tag[0] == "conn":
                    conn = tag[1]
                    if events & selectors.EVENT_READ and not conn.closed:
                        self.conn_readable(conn)
                    if events & selectors.EVENT_WRITE and not conn.closed:
                        self.conn_writable(conn)
                elif tag[0] == "pipe":
                    self.pipe_event(tag[1], tag[2], events)
            self.reap()
            if self.restart_when_idle and not self.runs and not self.conns:
                self.log("exiting: installed packages changed, the next run starts a fresh server")
                return
            if (self.idle_exit and not self.runs and not self.conns
                    and time.time() - self.last_activity > self.idle_exit):
                self.log("idle for %ss, exiting" % self.idle_exit)
                return

    def accept(self):
        try:
            sock, _ = self.listener.accept()
        except (BlockingIOError, InterruptedError):
            return
        uid = peer_uid(sock)
        if self.allowed_uid is not None and uid != self.allowed_uid:
            sock.close()
            return
        sock.setblocking(False)
        conn = Conn(sock)
        self.conns.add(conn)
        self.last_activity = time.time()
        self.update_conn(conn)

    def update_conn(self, conn):
        if conn.closed:
            return
        events = selectors.EVENT_READ
        if conn.out:
            events |= selectors.EVENT_WRITE
        self.set_events(conn.sock, events, ("conn", conn))
        if conn.run is not None:
            self.update_run(conn.run)

    def send(self, conn, data):
        if not conn.closed:
            conn.out += data
            self.update_conn(conn)

    def conn_writable(self, conn):
        try:
            sent = conn.sock.send(conn.out)
            del conn.out[:sent]
        except (BlockingIOError, InterruptedError):
            return
        except OSError:
            self.close_conn(conn)
            return
        if not conn.out and conn.close_after_flush:
            self.close_conn(conn)
        else:
            self.update_conn(conn)

    def conn_readable(self, conn):
        try:
            data = conn.sock.recv(65536)
        except (BlockingIOError, InterruptedError):
            return
        except OSError:
            data = b""
        if not data:
            self.close_conn(conn)
            return
        self.last_activity = time.time()
        try:
            frames = conn.reader.feed(data)
        except ValueError:
            self.close_conn(conn)
            return
        for kind, payload in frames:
            if conn.closed:
                break
            self.handle_frame(conn, kind, payload)

    def handle_frame(self, conn, kind, payload):
        if kind == b"R":
            if conn.requested:
                self.close_conn(conn)
            else:
                conn.requested = True
                self.start_run(conn, payload)
        elif kind == b"I" and conn.run is not None:
            conn.run.pending_stdin += payload
            self.update_run(conn.run)
        elif kind == b"E" and conn.run is not None:
            conn.run.stdin_eof = True
            self.update_run(conn.run)
        elif kind == b"S" and conn.run is not None and conn.run.status is None and payload:
            if payload[0] in FORWARDED_SIGNALS:
                try:
                    os.kill(conn.run.pid, payload[0])
                except OSError:
                    pass
        elif kind == b"P":
            self.send(conn, pack(b"A", self.status_payload()))
            conn.close_after_flush = True
        elif kind == b"Q":
            # the loop ends right after this frame and shutdown() closes every connection without
            # flushing, so the (tiny) answer goes out directly instead of through conn.out
            try:
                conn.sock.send(pack(b"A", b"{}"))
            except OSError:
                pass
            self.stopping = True

    # -- runs -----------------------------------------------------------------------------

    def refuse(self, conn, reason, detail=""):
        # names only, never values: an environment variable may hold a secret
        self.log("refused run (%s)%s" % (reason, ": " + detail if detail else ""))
        self.send(conn, pack(b"N", json.dumps({"reason": reason}).encode()))
        conn.close_after_flush = True

    def start_run(self, conn, payload):
        try:
            request = json.loads(payload.decode("utf-8"))
            code, cwd, env = request["code"], request["cwd"], request["env"]
            if not (isinstance(code, str) and isinstance(cwd, str) and isinstance(env, dict)):
                raise TypeError("bad request")
        except (ValueError, KeyError, TypeError):
            self.refuse(conn, "version")
            return
        if request.get("protocol", PROTOCOL) != PROTOCOL:
            self.refuse(conn, "version")
        elif self.stopping:
            self.refuse(conn, "stopping")
        elif len([r for r in self.runs if not r.finished]) >= self.max_runs:
            self.refuse(conn, "busy")
        elif self.is_stale():
            # site-packages changed after the preload: this run goes cold, and the server steps
            # aside as soon as nothing runs so that the next run starts one that sees the change
            self.restart_when_idle = True
            self.refuse(conn, "stale", "a watched site-packages directory changed")
        else:
            conflicts = env_conflicts(self.base_env, env)
            if conflicts:
                self.refuse(conn, "env", "differs from the server's: " + ",".join(conflicts))
                return
            self.fork_run(conn, request)

    def fork_run(self, conn, request):
        stdin_r, stdin_w = os.pipe()
        out_r, out_w = os.pipe()
        err_r, err_w = os.pipe()
        sys.stdout.flush()
        sys.stderr.flush()
        pid = os.fork()
        if pid == 0:
            try:
                # the parent ends of this run's pipes must not leak into the child, or the
                # child would hold the write end of its own stdin and never see EOF
                self.run_child(request, stdin_r, out_w, err_w, (stdin_w, out_r, err_r))
            finally:
                os._exit(70)
        for fd in (stdin_r, out_w, err_w):
            os.close(fd)
        for fd in (stdin_w, out_r, err_r):
            os.set_blocking(fd, False)
        run = Run(conn, pid, stdin_w, out_r, err_r)
        conn.run = run
        self.runs.append(run)
        self.send(conn, pack(b"A", json.dumps({"pid": pid}).encode()))

    def server_fds(self):
        fds = list(self.registered)
        fds.append(self.sel.fileno())
        fds.append(self.wake_w)
        return fds

    def run_child(self, request, stdin_r, out_w, err_w, parent_ends=()):
        """Runs in the forked child; never returns."""
        interrupted = False
        code = 0
        try:
            os.setsid()
            os.dup2(stdin_r, 0)
            os.dup2(out_w, 1)
            os.dup2(err_w, 2)
            keep = {0, 1, 2}
            for fd in self.server_fds() + [stdin_r, out_w, err_w] + list(parent_ends) + [
                    f for r in self.runs for f in (r.stdin_fd, r.out_fd, r.err_fd) if f is not None]:
                if fd not in keep:
                    try:
                        os.close(fd)
                    except OSError:
                        pass
            signal.set_wakeup_fd(-1)
            signal.signal(signal.SIGCHLD, signal.SIG_DFL)
            signal.signal(signal.SIGTERM, signal.SIG_DFL)
            signal.signal(signal.SIGHUP, signal.SIG_DFL)
            signal.signal(signal.SIGINT, signal.default_int_handler)
            self.prepare_child(request)
            main = types.ModuleType("__main__")
            main.__dict__["__builtins__"] = builtins
            sys.modules["__main__"] = main
            exec(compile(request["code"], "<string>", "exec"), main.__dict__)
        except SystemExit as exc:
            code = system_exit_code(exc)
        except KeyboardInterrupt:
            interrupted = True
            self.report_exception()
        except BaseException:
            code = 1
            self.report_exception()
        self.finish_child(code, interrupted)

    def prepare_child(self, request):
        os.chdir(request["cwd"])
        os.environ.clear()
        os.environ.update(request["env"])
        if hasattr(time, "tzset"):
            time.tzset()  # TZ may differ from the server's (or be missing in it)
        run_path = [e for e in request["env"].get("PYTHONPATH", "").split(":") if e]
        base = [p for p in sys.path if p not in self.server_pythonpath]
        head = base[:1] if base and base[0] == "" else []
        tail = base[len(head):]
        sys.path[:] = head + run_path + tail
        sys.argv = ["-c"]
        sys.stdin = open(0, "r", encoding=getattr(sys.stdin, "encoding", None) or "utf-8",
                         errors="replace", closefd=False)

    @staticmethod
    def report_exception():
        try:
            sys.excepthook(*sys.exc_info())
        except BaseException:
            pass

    @staticmethod
    def finish_child(code, interrupted):
        try:
            import threading
            threading._shutdown()
        except BaseException:
            pass
        try:
            import atexit
            atexit._run_exitfuncs()
        except BaseException:
            pass
        for stream in (sys.stdout, sys.stderr):
            try:
                stream.flush()
            except BaseException:
                pass
        if interrupted:
            signal.signal(signal.SIGINT, signal.SIG_DFL)
            os.kill(os.getpid(), signal.SIGINT)
        os._exit(code & 0xFF)

    def update_run(self, run):
        conn = run.conn
        want_read = conn is not None and not conn.closed and len(conn.out) < HIGH_WATER
        for fd, label in ((run.out_fd, b"O"), (run.err_fd, b"X")):
            if fd is not None:
                self.set_events(fd, selectors.EVENT_READ if want_read else 0, ("pipe", run, label))
        if run.stdin_fd is not None:
            if run.pending_stdin:
                self.set_events(run.stdin_fd, selectors.EVENT_WRITE, ("pipe", run, b"I"))
            else:
                self.set_events(run.stdin_fd, 0, None)
                if run.stdin_eof:
                    self.close_run_fd(run, "stdin_fd")

    def close_run_fd(self, run, attribute):
        fd = getattr(run, attribute)
        if fd is not None:
            self.drop_fd(fd)
            try:
                os.close(fd)
            except OSError:
                pass
            setattr(run, attribute, None)

    def pipe_event(self, run, label, events):
        if label == b"I":
            try:
                written = os.write(run.stdin_fd, run.pending_stdin)
                del run.pending_stdin[:written]
            except (BlockingIOError, InterruptedError):
                pass
            except OSError:
                run.pending_stdin.clear()
                self.close_run_fd(run, "stdin_fd")
            self.update_run(run)
            return
        attribute = "out_fd" if label == b"O" else "err_fd"
        fd = getattr(run, attribute)
        if fd is None:
            return
        try:
            data = os.read(fd, 65536)
        except (BlockingIOError, InterruptedError):
            return
        except OSError:
            data = b""
        if data:
            if run.conn is not None:
                self.send(run.conn, pack(label, data))
        else:
            self.close_run_fd(run, attribute)
            self.finish_if_done(run)

    def reap(self):
        for run in list(self.runs):
            if run.status is None:
                try:
                    pid, status = os.waitpid(run.pid, os.WNOHANG)
                except ChildProcessError:
                    pid, status = run.pid, 0
                if pid:
                    run.status = status
            self.finish_if_done(run)

    def finish_if_done(self, run):
        if run.finished or run.status is None:
            return
        if run.conn is not None and (run.out_fd is not None or run.err_fd is not None):
            return
        run.finished = True
        self.close_run_fd(run, "stdin_fd")
        for attribute in ("out_fd", "err_fd"):
            self.close_run_fd(run, attribute)
        if run.conn is not None and not run.conn.closed:
            if os.WIFSIGNALED(run.status):
                info = {"code": 128 + os.WTERMSIG(run.status), "signal": os.WTERMSIG(run.status)}
            else:
                info = {"code": os.WEXITSTATUS(run.status), "signal": None}
            self.send(run.conn, pack(b"Z", json.dumps(info).encode()))
            run.conn.close_after_flush = True
            run.conn.run = None
            self.update_conn(run.conn)
        if run in self.runs:
            self.runs.remove(run)

    def close_conn(self, conn):
        if conn.closed:
            return
        conn.closed = True
        self.drop_fd(conn.sock.fileno())
        try:
            conn.sock.close()
        except OSError:
            pass
        self.conns.discard(conn)
        run = conn.run
        if run is not None and not run.finished:
            # the client went away (Stop pressed, app killed): end the whole run
            run.conn = None
            conn.run = None
            self.kill_run(run)
            for attribute in ("stdin_fd", "out_fd", "err_fd"):
                self.close_run_fd(run, attribute)

    @staticmethod
    def kill_run(run):
        for target in (lambda: os.killpg(run.pid, signal.SIGKILL), lambda: os.kill(run.pid, signal.SIGKILL)):
            try:
                target()
                return
            except OSError:
                continue

    def shutdown(self):
        for run in list(self.runs):
            self.kill_run(run)
        for conn in list(self.conns):
            self.close_conn(conn)
        deadline = time.time() + 2
        while self.runs and time.time() < deadline:
            self.reap()
            time.sleep(0.05)
        for path in (self.socket_path, self.status_path):
            try:
                os.unlink(path)
            except OSError:
                pass


def system_exit_code(exc):
    code = exc.code
    if code is None:
        return 0
    if isinstance(code, int):
        return code
    try:
        sys.stderr.write("%s\n" % (code,))
        sys.stderr.flush()
    except BaseException:
        pass
    return 1


def parse_serve(argv):
    options = {"socket": None, "preload": [], "idle_exit": 0, "max_runs": 8, "watch": [], "peer_uid": None}
    index = 0
    while index < len(argv):
        name = argv[index]
        value = argv[index + 1] if index + 1 < len(argv) else None
        if name == "--socket":
            options["socket"] = value
        elif name == "--preload":
            options["preload"] = [m for m in (value or "").split(",") if m.strip()]
        elif name == "--idle-exit":
            options["idle_exit"] = float(value)
        elif name == "--max-runs":
            options["max_runs"] = int(value)
        elif name == "--watch":
            options["watch"].append(value)
        elif name == "--peer-uid":
            options["peer_uid"] = int(value)
        else:
            raise SystemExit("unknown option %s" % name)
        index += 2
    if not options["socket"]:
        raise SystemExit("--socket is required")
    return options


def main(argv):
    if len(argv) < 2 or argv[1] != "serve":
        raise SystemExit("usage: pyrunner_warm_server.py serve --socket PATH [--preload a,b] "
                         "[--idle-exit S] [--max-runs N] [--watch DIR] [--peer-uid UID]")
    options = parse_serve(argv[2:])
    Server(options["socket"], options["preload"], options["idle_exit"], options["max_runs"],
           options["watch"], options["peer_uid"]).serve()


if __name__ == "__main__":
    main(sys.argv)
