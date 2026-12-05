"""Host-side tests of the warm runtime: a real server and real clients over a real unix socket."""
import base64
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import textwrap
import time
import unittest

HOOKS = os.path.join(os.path.dirname(__file__), "..", "..", "main", "assets", "python_hooks")
SERVER = os.path.abspath(os.path.join(HOOKS, "pyrunner_warm_server.py"))
CLIENT = os.path.abspath(os.path.join(HOOKS, "pyrunner_warm_client.py"))
sys.path.insert(0, os.path.dirname(SERVER))

import pyrunner_warm_server as warm  # noqa: E402


def is_dead(pid):
    try:
        with open("/proc/%d/stat" % pid) as handle:
            return handle.read().rsplit(")", 1)[1].split()[0] == "Z"
    except OSError:
        return True


def wait_for(predicate, timeout=10.0):
    end = time.time() + timeout
    while time.time() < end:
        if predicate():
            return True
        time.sleep(0.05)
    return predicate()


class WarmCase(unittest.TestCase):
    preload = ""
    server_args = ()
    start_server = True

    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix="w")
        self.sock = os.path.join(self.dir, "s")
        self.libs = os.path.join(self.dir, "libs")
        os.makedirs(self.libs)
        self.import_log = os.path.join(self.dir, "imports.log")
        with open(os.path.join(self.libs, "slowmod.py"), "w") as handle:
            handle.write("import os\nopen(%r, 'a').write(str(os.getpid()) + '\\n')\nPID = os.getpid()\n"
                         % self.import_log)
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(("PYTHON", "OMP_", "OPENBLAS_", "MKL_"))}
        self.env["PYTHONPATH"] = self.libs
        self.env["PYTHONUNBUFFERED"] = "1"
        self.server = None
        self.clients = []
        if self.start_server:
            self.start()

    def start(self, extra=()):
        with open(os.path.join(self.dir, "server.log"), "w") as log:
            self.server = subprocess.Popen(
                [sys.executable, "-B", SERVER, "serve", "--socket", self.sock,
                 "--preload", self.preload] + list(self.server_args) + list(extra),
                env=self.env, stdin=subprocess.DEVNULL, stdout=log, stderr=log)
        ok = wait_for(lambda: os.path.exists(self.sock + ".json") or self.server.poll() is not None, 30)
        self.assertTrue(ok and self.server.poll() is None, self.server_log())

    def server_log(self):
        try:
            with open(os.path.join(self.dir, "server.log")) as handle:
                return handle.read()
        except OSError:
            return ""

    def tearDown(self):
        for client in self.clients:
            if client.poll() is None:
                client.kill()
                client.wait()
        if self.server is not None and self.server.poll() is None:
            self.server.terminate()
            try:
                self.server.wait(10)
            except subprocess.TimeoutExpired:
                self.server.kill()
        shutil.rmtree(self.dir, ignore_errors=True)

    def request(self, code, env=None, cwd=None):
        run_env = dict(self.env)
        run_env.update(env or {})
        payload = {"code": textwrap.dedent(code), "cwd": cwd or self.dir, "env": run_env,
                   "python": sys.executable, "flags": ["-B"]}
        return base64.b64encode(json.dumps(payload).encode()).decode()

    def client_args(self, code, env=None, cwd=None, sock=None):
        return [sys.executable, "-B", "-S", CLIENT, "run", "--socket", sock or self.sock,
                "--request-b64", self.request(code, env, cwd)]

    def run_client(self, code, stdin=b"", env=None, cwd=None, timeout=60, sock=None):
        return subprocess.run(self.client_args(code, env, cwd, sock), input=stdin, capture_output=True,
                              timeout=timeout, env=dict(self.env, PYRUNNER_WARM_DEBUG="1"))

    def spawn_client(self, code, env=None, cwd=None):
        client = subprocess.Popen(self.client_args(code, env, cwd), stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=dict(self.env))
        self.clients.append(client)
        return client


class StreamsAndExitTest(WarmCase):
    def test_stdout_stderr_and_exit_code(self):
        result = self.run_client("""
            import sys
            print('to out')
            print('to err', file=sys.stderr)
            sys.exit(3)
        """)
        self.assertEqual(result.returncode, 3, result.stderr)
        self.assertEqual(result.stdout, b"to out\n")
        self.assertEqual(result.stderr, b"to err\n")

    def test_exit_code_variants(self):
        cases = [("sys.exit(None)", 0), ("sys.exit(300)", 300 & 0xFF), ("os._exit(7)", 7),
                 ("sys.exit('message')", 1)]
        for statement, expected in cases:
            result = self.run_client("import os, sys\n%s\n" % statement)
            self.assertEqual(result.returncode, expected, statement)
        self.assertIn(b"message", self.run_client("import sys\nsys.exit('message')\n").stderr)

    def test_uncaught_exception_prints_traceback_and_exits_1(self):
        result = self.run_client("raise ValueError('boom')\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn(b"Traceback", result.stderr)
        self.assertIn(b"ValueError: boom", result.stderr)

    def test_stdin_is_relayed_line_by_line_and_to_eof(self):
        result = self.run_client("""
            first = input()
            rest = __import__('sys').stdin.read()
            print(first.upper(), repr(rest))
        """, stdin=b"alpha\nbeta\ngamma\n")
        self.assertEqual(result.stdout, b"ALPHA 'beta\\ngamma\\n'\n", result.stderr)

    def test_main_module_name_and_argv(self):
        result = self.run_client("import sys\nprint(__name__, sys.argv)\n")
        self.assertEqual(result.stdout, b"__main__ ['-c']\n")

    def test_cwd_environment_and_sys_path(self):
        work = os.path.join(self.dir, "work")
        extra = os.path.join(self.dir, "extra")
        os.makedirs(work)
        os.makedirs(extra)
        result = self.run_client("""
            import os, sys
            print(os.getcwd())
            print(os.environ.get('MY_VAR'), 'HOME' in os.environ)
            print(sys.path.index(%r) < sys.path.index(%r))
        """ % (extra, self.libs), env={"MY_VAR": "v1", "PYTHONPATH": extra + ":" + self.libs}, cwd=work)
        lines = result.stdout.decode().splitlines()
        self.assertEqual(lines[0], os.path.realpath(work), result.stderr)
        self.assertEqual(lines[1], "v1 " + str("HOME" in self.env))
        self.assertEqual(lines[2], "True")

    def test_atexit_and_non_daemon_threads_finish_before_the_run_ends(self):
        result = self.run_client("""
            import atexit, threading, time
            atexit.register(lambda: print('atexit'))
            threading.Thread(target=lambda: (time.sleep(0.3), print('thread'))).start()
            print('main')
        """)
        self.assertEqual(result.stdout.decode().split(), ["main", "thread", "atexit"], result.stderr)

    def test_large_output_is_relayed_completely(self):
        result = self.run_client("""
            import sys
            chunk = bytes(range(256)) * 4096
            for _ in range(8):
                sys.stdout.buffer.write(chunk)
            sys.stdout.buffer.flush()
            sys.stderr.buffer.write(b'e' * 1000000)
            sys.stderr.buffer.flush()
        """)
        expected = (bytes(range(256)) * 4096) * 8
        self.assertEqual(len(result.stdout), len(expected))
        self.assertEqual(hashlib.md5(result.stdout).hexdigest(), hashlib.md5(expected).hexdigest())
        self.assertEqual(len(result.stderr), 1000000)

    def test_parallel_runs_are_independent(self):
        clients = [self.spawn_client("import time\ntime.sleep(0.3)\nprint(%d)\n" % number)
                   for number in range(4)]
        outputs = sorted(client.communicate(timeout=60)[0].decode().strip() for client in clients)
        self.assertEqual(outputs, ["0", "1", "2", "3"])
        self.assertTrue(all(client.returncode == 0 for client in clients))


class PreloadTest(WarmCase):
    preload = "slowmod,not_a_real_module_xyz"

    def test_preloaded_module_is_imported_once_and_shared_with_children(self):
        first = self.run_client("import os, slowmod\nprint(slowmod.PID, os.getpid(), os.getppid())\n")
        second = self.run_client("import slowmod\nprint(slowmod.PID)\n")
        server_pid, child_pid, parent_pid = [int(x) for x in first.stdout.split()]
        self.assertEqual(server_pid, self.server.pid, first.stderr)
        self.assertEqual(parent_pid, self.server.pid)
        self.assertNotEqual(child_pid, self.server.pid)
        self.assertEqual(int(second.stdout), self.server.pid)
        with open(self.import_log) as handle:
            self.assertEqual(handle.read().split(), [str(self.server.pid)])

    def test_failed_preload_is_reported_but_does_not_stop_the_server(self):
        with open(self.sock + ".json") as handle:
            status = json.load(handle)
        by_name = {item["name"]: item for item in status["preload"]}
        self.assertTrue(by_name["slowmod"]["ok"])
        self.assertFalse(by_name["not_a_real_module_xyz"]["ok"])
        self.assertIn("ModuleNotFoundError", by_name["not_a_real_module_xyz"]["error"])
        self.assertEqual(self.run_client("print('still works')\n").stdout, b"still works\n")

    def test_status_and_stop_commands(self):
        status = subprocess.run([sys.executable, "-B", "-S", CLIENT, "status", "--socket", self.sock],
                                capture_output=True, timeout=30)
        info = json.loads(status.stdout)
        self.assertTrue(info["running"])
        self.assertEqual(info["pid"], self.server.pid)
        self.assertFalse(info["stale"])
        stop = subprocess.run([sys.executable, "-B", "-S", CLIENT, "stop", "--socket", self.sock],
                              capture_output=True, timeout=30)
        self.assertEqual(stop.returncode, 0)
        self.assertEqual(self.server.wait(10), 0)
        self.assertFalse(os.path.exists(self.sock))
        self.assertFalse(os.path.exists(self.sock + ".json"))


class SignalsAndCancelTest(WarmCase):
    def test_sigint_reaches_the_script_as_keyboard_interrupt(self):
        client = self.spawn_client("""
            import time
            print('ready', flush=True)
            time.sleep(30)
        """)
        self.assertEqual(client.stdout.readline(), b"ready\n")
        client.send_signal(signal.SIGINT)
        stderr = client.stderr.read()
        self.assertEqual(client.wait(10), -signal.SIGINT)
        self.assertIn(b"KeyboardInterrupt", stderr)

    def test_a_script_killed_by_a_signal_is_reported_as_that_signal(self):
        result = self.run_client("import os, signal\nos.kill(os.getpid(), signal.SIGTERM)\n")
        self.assertEqual(result.returncode, -signal.SIGTERM)

    def test_client_disconnect_kills_the_script_and_its_descendants(self):
        pids = os.path.join(self.dir, "pids")
        client = self.spawn_client("""
            import os, subprocess, time
            helper = subprocess.Popen(['sleep', '60'])
            open(%r, 'w').write('%%d %%d' %% (os.getpid(), helper.pid))
            print('ready', flush=True)
            time.sleep(60)
        """ % pids)
        self.assertEqual(client.stdout.readline(), b"ready\n")
        script_pid, helper_pid = [int(x) for x in open(pids).read().split()]
        client.kill()  # what Stop does: the whole proot tree, client included, is killed
        client.wait()
        self.assertTrue(wait_for(lambda: is_dead(script_pid) and is_dead(helper_pid), 10),
                        "script or its child survived the disconnect")


class FallbackTest(WarmCase):
    preload = "slowmod"
    server_args = ("--max-runs", "1")

    def test_site_packages_change_makes_the_server_refuse_and_the_client_start_cold(self):
        watched = os.path.join(self.dir, "watched")
        os.makedirs(watched)
        self.server.terminate()
        self.server.wait(10)
        self.start(extra=("--watch", watched))
        ok = self.run_client("import slowmod\nprint(slowmod.PID == %d)\n" % self.server.pid)
        self.assertEqual(ok.stdout, b"True\n", ok.stderr)
        os.makedirs(os.path.join(watched, "newpkg"))  # e.g. pip installed something
        stale = self.run_client("import os, slowmod\nprint(slowmod.PID == os.getpid())\n")
        self.assertEqual(stale.stdout, b"True\n", stale.stderr)  # imported afresh in the cold process
        self.assertIn(b"cold start: stale", stale.stderr)

    def test_sensitive_environment_difference_starts_cold(self):
        result = self.run_client("import os\nprint(os.environ['OMP_NUM_THREADS'])\n",
                                 env={"OMP_NUM_THREADS": "3"})
        self.assertEqual(result.stdout, b"3\n")
        self.assertIn(b"cold start: env", result.stderr)

    def test_without_a_server_the_client_starts_cold(self):
        result = self.run_client("print('cold ok')\n", sock=os.path.join(self.dir, "missing"))
        self.assertEqual(result.stdout, b"cold ok\n")
        self.assertIn(b"cold start: no server", result.stderr)

    def test_too_many_runs_start_cold(self):
        first = self.spawn_client("import time\nprint('ready', flush=True)\ntime.sleep(20)\n")
        self.assertEqual(first.stdout.readline(), b"ready\n")
        second = self.run_client("print('second')\n")
        self.assertEqual(second.stdout, b"second\n")
        self.assertIn(b"cold start: busy", second.stderr)


class IdleExitTest(WarmCase):
    server_args = ("--idle-exit", "1")

    def test_server_exits_when_idle(self):
        self.assertEqual(self.server.wait(15), 0)
        self.assertFalse(os.path.exists(self.sock))


class ProtocolUnitTest(unittest.TestCase):
    def test_frames_split_across_reads_and_coalesced(self):
        data = warm.pack(b"O", b"hello") + warm.pack(b"Z", b"{}")
        reader = warm.FrameReader()
        frames = []
        for index in range(len(data)):
            frames += reader.feed(data[index:index + 1])
        self.assertEqual(frames, [(b"O", b"hello"), (b"Z", b"{}")])
        self.assertEqual(warm.FrameReader().feed(data), frames)

    def test_oversized_frames_are_rejected(self):
        with self.assertRaises(ValueError):
            warm.FrameReader().feed(warm.pack(b"O", b"")[:1] + (warm.MAX_FRAME + 1).to_bytes(4, "big"))

    def test_environment_conflicts_only_concern_variables_read_at_start_up(self):
        server = {"HOME": "/root", "PYTHONPATH": "/a", "OMP_NUM_THREADS": "2"}
        run = {"HOME": "/work", "PYTHONPATH": "/b:/a", "OMP_NUM_THREADS": "2", "MY_VAR": "1"}
        self.assertEqual(warm.env_conflicts(server, run), [])
        self.assertEqual(warm.env_conflicts(server, dict(run, OMP_NUM_THREADS="4")), ["OMP_NUM_THREADS"])
        self.assertEqual(warm.env_conflicts(server, dict(run, MPLBACKEND="Agg")), ["MPLBACKEND"])
        self.assertEqual(warm.env_conflicts(server, dict(run, LANG="C.UTF-8")), ["LANG"])

    def test_default_watch_dirs_are_the_site_directories_of_pythonpath(self):
        environ = {"PYTHONPATH": "/python-runner/site-packages:/x/project:/usr/lib/python3/dist-packages"}
        self.assertEqual(warm.default_watch_dirs(environ),
                         ["/python-runner/site-packages", "/usr/lib/python3/dist-packages"])


if __name__ == "__main__":
    unittest.main()
