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


class PeerUidTest(unittest.TestCase):
    """--peer-uid decides who may connect; the server never derives it itself.

    Under proot the server cannot find its own uid: getuid() and the credentials of a socketpair
    or of a connection to itself report the fake root uid 0, a connection from another process
    reports the real app uid (10175 on the HarmonyOS test device). A uid worked out inside the
    server therefore rejected every real client there.
    """

    def start(self, *extra):
        import subprocess
        directory = tempfile.mkdtemp(prefix="w")
        self.addCleanup(shutil.rmtree, directory, True)
        path = os.path.join(directory, "s")
        process = subprocess.Popen(
            [sys.executable, "-B", "-S", os.path.join(os.path.abspath(HOOKS), "pyrunner_warm_server.py"),
             "serve", "--socket", path, "--idle-exit", "30", *extra],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(process.wait)
        self.addCleanup(process.terminate)
        import time
        deadline = time.time() + 10
        while not os.path.exists(path + ".json"):
            self.assertLess(time.time(), deadline, "server did not start")
            time.sleep(0.05)
        return path

    @staticmethod
    def ask_status(path):
        import socket
        import struct
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(5)
        try:
            sock.connect(path)
            sock.sendall(b"P" + struct.pack(">I", 0))
            return sock.recv(4096)
        except (ConnectionResetError, BrokenPipeError):
            return b""  # closed by the server without a reply (an RST when it had unread data)
        finally:
            sock.close()

    def test_no_uid_check_by_default(self):
        reply = self.ask_status(self.start())
        self.assertTrue(reply.startswith(b"A"), reply)

    def test_matching_uid_is_served(self):
        reply = self.ask_status(self.start("--peer-uid", str(os.getuid())))
        self.assertTrue(reply.startswith(b"A"), reply)

    def test_other_uid_is_closed_without_a_reply(self):
        reply = self.ask_status(self.start("--peer-uid", str(os.getuid() + 1)))
        self.assertEqual(reply, b"")


if __name__ == "__main__":
    unittest.main()
