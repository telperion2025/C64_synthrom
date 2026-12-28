"""Minimal VICE remote-monitor socket client (stdlib only)."""

import re
import socket

# The monitor's prompt, as the last thing in an answer: (C:$E5CF)
_PROMPT_RE = re.compile(r"(?m)^\(C:\$[0-9a-fA-F]+\)\s*$")


class ViceMonitorError(Exception):
    pass


class ViceMonitor:
    def __init__(self, host="127.0.0.1", port=6510, timeout=5.0):
        self.host = host
        self.port = port
        self.timeout = timeout
        self._sock = None

    def connect(self):  # connect and skip the greeting
        self._sock = socket.create_connection((self.host, self.port), timeout=self.timeout)
        self._sock.settimeout(self.timeout)
        self._read_response()

    # Send one command and return its output.
    def cmd(self, command):
        if self._sock is None:
            raise ViceMonitorError("not connected")
        self._sock.sendall(command.encode("ascii") + b"\n")
        return self._read_response()

    # Read until the prompt comes, the connection ends or nothing arrives for
    # `timeout` seconds.
    def _read_response(self):
        chunks = []
        while True:
            try:
                data = self._sock.recv(4096)
            except socket.timeout:
                break
            if not data:
                break
            chunks.append(data)  # the prompt may come in two pieces: look at all of it
            text = b"".join(chunks).decode("ascii", errors="replace")
            if _PROMPT_RE.search(text):
                break
        return b"".join(chunks).decode("ascii", errors="replace")

    # "quit" ends the emulator too.
    def close(self):
        try:
            if self._sock is not None:
                self.cmd("quit")
        finally:
            if self._sock is not None:
                self._sock.close()
                self._sock = None
