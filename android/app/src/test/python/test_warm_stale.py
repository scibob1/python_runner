"""A changed site-packages makes the server step aside; matplotlib is warmed up in the parent."""
import base64
import json
import os
import shutil
import site
import subprocess
import sys
import tempfile
import time
import unittest

HOOKS = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "main", "assets", "python_hooks"))
SERVER = os.path.join(HOOKS, "pyrunner_warm_server.py")
CLIENT = os.path.join(HOOKS, "pyrunner_warm_client.py")


class ServerCase(unittest.TestCase):
    def start_server(self, *extra, env_extra=None):
        self.directory = tempfile.mkdtemp(prefix="w")
        self.addCleanup(shutil.rmtree, self.directory, True)
        self.path = os.path.join(self.directory, "s")
        self.env = dict(os.environ)
        # the server runs with -S like on the device, where PYTHONPATH supplies the packages
        self.env["PYTHONPATH"] = os.pathsep.join(site.getsitepackages() + [site.getusersitepackages()])
        self.env.update(env_extra or {})
        self.log_file = open(os.path.join(self.directory, "log"), "wb")
        self.addCleanup(self.log_file.close)
        self.process = subprocess.Popen(
            [sys.executable, "-B", "-S", SERVER, "serve", "--socket", self.path, "--idle-exit", "120", *extra],
            env=self.env, stdout=self.log_file, stderr=subprocess.STDOUT)
        self.addCleanup(self.process.wait)
        self.addCleanup(self.process.terminate)
        deadline = time.time() + 60
        while not os.path.exists(self.path + ".json"):
            self.assertLess(time.time(), deadline, "server did not start")
            self.assertIsNone(self.process.poll(), "server exited early")
            time.sleep(0.05)

    def run_code(self, code):
        request = {"protocol": 1, "code": code, "cwd": "/", "env": self.env,
                   "python": sys.executable, "flags": ["-B"]}
        encoded = base64.b64encode(json.dumps(request).encode()).decode()
        done = subprocess.run(
            [sys.executable, "-B", "-S", CLIENT, "run", "--socket", self.path, "--request-b64", encoded],
            capture_output=True, text=True, timeout=60, env=self.env)
        return done.stdout.strip()

    def log_text(self):
        time.sleep(0.2)
        with open(os.path.join(self.directory, "log"), encoding="utf-8", errors="replace") as handle:
            return handle.read()


class StaleServerTest(ServerCase):
    PROBE = "import sys; print('warm' if 'colorsys' in sys.modules else 'cold')"

    def test_a_changed_site_packages_refuses_once_then_the_server_exits_when_idle(self):
        site_dir = tempfile.mkdtemp(prefix="site")
        self.addCleanup(shutil.rmtree, site_dir, True)
        self.start_server("--preload", "colorsys", "--watch", site_dir)
        self.assertEqual(self.run_code(self.PROBE), "warm")
        with open(os.path.join(site_dir, "newpkg.py"), "w") as handle:  # what a pip install does to the directory
            handle.write("x = 1\n")
        time.sleep(0.05)
        self.assertEqual(self.run_code(self.PROBE), "cold")  # refused, the client ran it cold
        deadline = time.time() + 10
        while self.process.poll() is None and time.time() < deadline:
            time.sleep(0.1)
        self.assertIsNotNone(self.process.poll(), "the stale server should have exited")
        self.assertFalse(os.path.exists(self.path))  # socket and status file removed
        self.assertFalse(os.path.exists(self.path + ".json"))
        log = self.log_text()
        self.assertIn("refused run (stale)", log)
        self.assertIn("exiting", log)

    def test_an_unchanged_site_packages_keeps_serving(self):
        site_dir = tempfile.mkdtemp(prefix="site")
        self.addCleanup(shutil.rmtree, site_dir, True)
        self.start_server("--preload", "colorsys", "--watch", site_dir)
        for _ in range(3):
            self.assertEqual(self.run_code(self.PROBE), "warm")
        self.assertIsNone(self.process.poll())


@unittest.skipUnless(subprocess.run([sys.executable, "-c", "import matplotlib"], capture_output=True).returncode == 0,
                     "matplotlib is not installed")
class MatplotlibWarmUpTest(ServerCase):
    def preload_entry(self):
        status = subprocess.run(
            [sys.executable, "-B", "-S", CLIENT, "status", "--socket", self.path],
            capture_output=True, text=True, timeout=30, env=self.env)
        return [p for p in json.loads(status.stdout)["preload"] if p["name"] == "matplotlib.pyplot"][0]

    def test_the_parent_draws_once_and_leaves_no_figure_behind(self):
        self.start_server("--preload", "matplotlib.pyplot", env_extra={"MPLBACKEND": "Agg"})
        entry = self.preload_entry()
        self.assertTrue(entry["ok"])
        self.assertIn("warmup_seconds", entry)
        out = self.run_code(
            "import sys\nimport matplotlib.pyplot as plt\n"
            "print('warm' if 'matplotlib.pyplot' in sys.modules else 'cold', plt.get_fignums())")
        self.assertEqual(out, "warm []")  # the warm-up figure was closed again

    def test_a_non_agg_backend_is_not_drawn_in_the_parent(self):
        self.start_server("--preload", "matplotlib.pyplot", env_extra={"MPLBACKEND": "pdf"})
        entry = self.preload_entry()
        self.assertTrue(entry["ok"])
        self.assertEqual(entry["warmup_seconds"], 0.0)


if __name__ == "__main__":
    unittest.main()
