"""`pyrunner_warm_client.py status` must not report a server that closes the connection as running."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

HOOKS = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "main", "assets", "python_hooks"))


class ClientStatusTest(unittest.TestCase):
    def start_server(self, *extra):
        directory = tempfile.mkdtemp(prefix="w")
        self.addCleanup(shutil.rmtree, directory, True)
        path = os.path.join(directory, "s")
        process = subprocess.Popen(
            [sys.executable, "-B", "-S", os.path.join(HOOKS, "pyrunner_warm_server.py"),
             "serve", "--socket", path, "--idle-exit", "30", *extra],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(process.wait)
        self.addCleanup(process.terminate)
        deadline = time.time() + 10
        while not os.path.exists(path + ".json"):
            self.assertLess(time.time(), deadline, "server did not start")
            time.sleep(0.05)
        return path

    def status(self, path):
        done = subprocess.run(
            [sys.executable, "-B", "-S", os.path.join(HOOKS, "pyrunner_warm_client.py"),
             "status", "--socket", path],
            capture_output=True, text=True, timeout=20)
        return done.returncode, json.loads(done.stdout)

    def test_reachable_server_reports_its_details(self):
        code, info = self.status(self.start_server())
        self.assertEqual(code, 0)
        self.assertTrue(info["running"])
        self.assertIn("pid", info)

    def test_server_that_closes_the_connection_is_not_running(self):
        code, info = self.status(self.start_server("--peer-uid", str(os.getuid() + 1)))
        self.assertEqual(code, 1)
        self.assertFalse(info["running"])

    def test_missing_server_is_not_running(self):
        code, info = self.status(os.path.join(tempfile.gettempdir(), "no-such-warm-socket"))
        self.assertEqual(code, 1)
        self.assertFalse(info["running"])


if __name__ == "__main__":
    unittest.main()
