"""The `file` command of the warm client, which the terminal's `pyrun` calls."""
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest

HOOKS = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "main", "assets", "python_hooks"))
SERVER = os.path.join(HOOKS, "pyrunner_warm_server.py")
CLIENT = os.path.join(HOOKS, "pyrunner_warm_client.py")

SCRIPT = """import sys
def main():
    print('preloaded=%s args=%s' % ('colorsys' in sys.modules, sys.argv[1:]))
    print(input())
    sys.exit(3)
if __name__ == '__main__':
    main()
"""


class WarmFileTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.mkdtemp(prefix="w")
        self.addCleanup(shutil.rmtree, self.directory, True)
        self.socket = os.path.join(self.directory, "s")
        with open(os.path.join(self.directory, "t.py"), "w") as handle:
            handle.write(SCRIPT)

    def pyrun(self):
        return subprocess.run(
            [sys.executable, "-B", "-S", CLIENT, "file", "--socket", self.socket,
             "t.py", "--socket", "a b"],
            cwd=self.directory, input="typed\n", capture_output=True, text=True, timeout=30)

    def test_without_a_server_the_script_runs_the_normal_way(self):
        done = self.pyrun()
        self.assertEqual(3, done.returncode)
        self.assertEqual("preloaded=False args=['--socket', 'a b']\ntyped\n", done.stdout)
        self.assertIn("cold start: no server", done.stderr)

    def test_with_a_server_the_script_runs_warm(self):
        server = subprocess.Popen(
            [sys.executable, "-B", "-S", SERVER, "serve", "--socket", self.socket,
             "--preload", "colorsys", "--idle-exit", "60"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(server.wait)
        self.addCleanup(server.terminate)
        deadline = time.time() + 10
        while not os.path.exists(self.socket + ".json"):
            self.assertLess(time.time(), deadline, "server did not start")
            time.sleep(0.05)
        done = self.pyrun()
        self.assertEqual(3, done.returncode, done.stderr)
        self.assertEqual("preloaded=True args=['--socket', 'a b']\ntyped\n", done.stdout)


if __name__ == "__main__":
    unittest.main()
