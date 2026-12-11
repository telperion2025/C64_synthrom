"""Datasette (tape) oracle: header law, pulse families, CSAVE/CLOAD round trip.

Tape format per PRG: 192-byte header block (sync + name + start/end addrs),
short/long pulse families, motor + write lines via $01. Oracle for
src/kernal/tape.asm.
"""

SHORT = 0
LONG = 1

HEADER_LEN = 192
TAPE_BUFFER = 0x033C
MOTOR_BIT = 0x20
WRITE_BIT = 0x08


class Tape:
    def __init__(self):
        self.stream = bytearray()
        self.motor = False

    def _byte(self, b):
        self.stream.append(b)

    def save(self, name, start, end, mem):
        self.motor = True
        header = bytearray(HEADER_LEN)
        nb = name.encode("ascii")[:16]
        header[0] = 0x01
        header[1:1 + len(nb)] = nb
        header[17] = start & 0xFF
        header[18] = start >> 8
        header[19] = end & 0xFF
        header[20] = end >> 8
        self._byte(0x89)
        for b in header:
            self._byte(b)
        data = bytes(mem[start:end])
        self._byte(0x89)
        for b in data:
            self._byte(b)
        self.motor = False
        return bytes(self.stream)

    def load(self, mem):
        raw = self.stream
        pos = 0
        while pos < len(raw) and raw[pos] != 0x89:
            pos += 1
        pos += 1
        header = raw[pos:pos + HEADER_LEN]
        pos += HEADER_LEN
        if len(header) < HEADER_LEN:
            raise ValueError("short header")
        start = header[17] | (header[18] << 8)
        end = header[19] | (header[20] << 8)
        while pos < len(raw) and raw[pos] != 0x89:
            pos += 1
        pos += 1
        data = raw[pos:]
        for i, b in enumerate(data):
            if start + i < len(mem):
                mem[start + i] = _decode(b)
        return start, end, len(data)


def _decode(b):
    return b


def encode_pulses(data):
    pulses = []
    for b in data:
        for i in range(8):
            pulses.append(LONG if (b >> i) & 1 else SHORT)
    return pulses


def decode_pulses(pulses):
    out = bytearray()
    for i in range(0, len(pulses) - 7, 8):
        b = 0
        for j in range(8):
            if pulses[i + j] == LONG:
                b |= 1 << j
        out.append(b)
    return bytes(out)
