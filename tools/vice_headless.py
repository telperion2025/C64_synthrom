"""Headless VICE session runner over the remote monitor."""

import os
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from vice_mon import ViceMonitor


# One emulator process with a monitor connection. This is the simple version
# for the survey tools; vice_test.py has the one for the tests.
class ViceSession:
    def __init__(self, vice_bin="x64", port=6510, host="127.0.0.1",
                 basic=None, kernal=None, chargen=None,
                 disk8=None, autostart=None):
        self.vice_bin = vice_bin
        self.port = port
        self.host = host
        self.roms = {"-basic": basic, "-kernal": kernal, "-chargen": chargen}
        self.disk8 = disk8
        self.autostart = autostart
        self.proc = None
        self.mon = None

    # Start VICE with the ROMs, disk and program given, and wait until the
    # monitor answers.
    def start(self, wait_s=20.0):
        cmd = [self.vice_bin, "-remotemonitor",
               "-remotemonitoraddress", "%s:%d" % (self.host, self.port)]
        for flag, path in self.roms.items():
            if path:
                cmd += [flag, path]
        if self.disk8:
            cmd += ["-8", self.disk8]
        if self.autostart:
            cmd += ["-autostart", self.autostart]
        self.proc = subprocess.Popen(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        deadline = time.time() + wait_s
        while time.time() < deadline:
            try:
                self.mon = ViceMonitor(self.host, self.port)
                self.mon.connect()
                return
            except OSError:
                time.sleep(0.5)
        raise RuntimeError("VICE remote monitor did not come up on %s:%d" % (self.host, self.port))

    # (Host seconds: the machine runs at its normal speed.)
    def run_for(self, seconds):
        time.sleep(seconds)

    # Have the monitor save the memory to a file and read that. The file
    # starts with the two bytes of the load address.
    def read_mem(self, start, end):
        fd, path = tempfile.mkstemp(suffix=".bin")
        os.close(fd)
        try:
            self.mon.cmd('bank ram')
            self.mon.cmd('save "%s" 0 $%04X $%04X' % (path, start, end))
            with open(path, "rb") as f:
                return f.read()
        finally:
            os.unlink(path)

    # The 1000 screen codes.
    def screen_ram(self):
        return self.read_mem(0x0400, 0x07E7)

    # The 1000 colours.
    def color_ram(self):
        return self.read_mem(0xD800, 0xDBE7)

    # End VICE: ask first, and kill it when it has not gone after 5 seconds.
    def quit(self):
        if self.mon is not None:
            self.mon.close()
            self.mon = None
        if self.proc is not None:
            self.proc.terminate()
            try:
                self.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.proc.kill()
            self.proc = None
