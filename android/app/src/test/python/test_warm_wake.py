"""The warm server's signal wake-up channel must be a pipe (device finding, see below)."""
import os
import shutil
import signal
import stat
import sys
import tempfile
import unittest

HOOKS = os.path.join(os.path.dirname(__file__), "..", "..", "main", "assets", "python_hooks")
sys.path.insert(0, os.path.abspath(HOOKS))

import pyrunner_warm_server as warm  # noqa: E402


class WakeChannelTest(unittest.TestCase):
    def test_wakeup_descriptor_is_a_pipe_not_a_socket(self):
        # On the HarmonyOS test device fstat() on a socket fd fails with EBADF under proot, and
        # signal.set_wakeup_fd() fstat()s its argument, so the wake channel must be a pipe.
        directory = tempfile.mkdtemp(prefix="w")
        server = warm.Server(os.path.join(directory, "s"), preload=[], idle_exit=0, max_runs=0, watch=[])
        try:
            server.open_listener()
            for fd in (server.wake_r, server.wake_w):
                self.assertTrue(stat.S_ISFIFO(os.fstat(fd).st_mode))
            self.assertIn(server.wake_w, server.server_fds())
        finally:
            signal.set_wakeup_fd(-1)
            for fd in (server.wake_r, server.wake_w):
                os.close(fd)
            server.listener.close()
            shutil.rmtree(directory, ignore_errors=True)


if __name__ == "__main__":
    unittest.main()
