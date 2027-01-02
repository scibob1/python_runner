"""Environment handling of the warm server: TZ is applied with tzset(), other conflicts are logged."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import base64

HOOKS = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "main", "assets", "python_hooks"))
SERVER = os.path.join(HOOKS, "pyrunner_warm_server.py")
CLIENT = os.path.join(HOOKS, "pyrunner_warm_client.py")

PROBE = (
    "import sys, time, os\n"
    "print('preloaded=%s tz=%s timezone=%s' % ('colorsys' in sys.modules, os.environ.get('TZ'), time.timezone))\n"
)


class WarmEnvTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.mkdtemp(prefix="w")
        self.addCleanup(shutil.rmtree, self.directory, True)
        self.path = os.path.join(self.directory, "s")
        self.log_path = os.path.join(self.directory, "log")
        env = {k: v for k, v in os.environ.items() if k != "TZ"}
        self.server_env = env
        log = open(self.log_path, "wb")
        self.addCleanup(log.close)
        self.process = subprocess.Popen(
            [sys.executable, "-B", "-S", SERVER, "serve", "--socket", self.path, "--preload", "colorsys",
             "--idle-exit", "60"], env=env, stdout=log, stderr=subprocess.STDOUT)
        self.addCleanup(self.process.wait)
        self.addCleanup(self.process.terminate)
        deadline = time.time() + 10
        while not os.path.exists(self.path + ".json"):
            self.assertLess(time.time(), deadline, "server did not start")
            time.sleep(0.05)

    def run_code(self, env_changes, code=None):
        env = dict(self.server_env)
        env.update(env_changes)
        request = {"protocol": 1, "code": code or PROBE,
                   "cwd": "/", "env": env, "python": sys.executable, "flags": ["-B"]}
        encoded = base64.b64encode(json.dumps(request).encode()).decode()
        done = subprocess.run(
            [sys.executable, "-B", "-S", CLIENT, "run", "--socket", self.path, "--request-b64", encoded],
            capture_output=True, text=True, timeout=30, env=self.server_env)
        return done.stdout.strip()

    def server_log(self):
        time.sleep(0.2)
        with open(self.log_path, encoding="utf-8", errors="replace") as handle:
            return handle.read()

    def test_a_different_tz_still_runs_warm_and_is_applied(self):
        out = self.run_code({"TZ": "UTC-8"})
        self.assertIn("preloaded=True", out)  # served by the warm child, not refused
        self.assertIn("tz=UTC-8", out)
        self.assertIn("timezone=-28800", out)  # tzset() re-read TZ in the forked child

    def test_missing_tz_after_the_server_had_one_is_applied_too(self):
        self.assertIn("timezone=0", self.run_code({}))

    def test_other_sensitive_conflicts_fall_back_cold_and_name_the_variable_in_the_log(self):
        out = self.run_code({"LANG": "xx_YY.UTF-8"})
        self.assertIn("preloaded=False", out)  # cold start: the client ran the code itself
        log = self.server_log()
        self.assertIn("refused run", log)
        self.assertIn("env", log)
        self.assertIn("LANG", log)
        self.assertNotIn("xx_YY", log)  # names only, never values


if __name__ == "__main__":
    unittest.main()
