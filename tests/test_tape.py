"""Tests for the tape oracle: CSAVE/CLOAD round trip and header law."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from tape import HEADER_LEN, Tape


def test_roundtrip():
    mem = bytearray(65536)
    for i in range(100):
        mem[0x1000 + i] = i
    t = Tape()
    t.save("PROG", 0x1000, 0x1064, mem)
    assert t.motor is False
    mem2 = bytearray(65536)
    t2 = Tape()
    t2.stream = t.stream
    start, end, n = t2.load(mem2)
    assert start == 0x1000
    assert end == 0x1064
    assert n == 100
    assert bytes(mem2[0x1000:0x1064]) == bytes(mem[0x1000:0x1064])


def test_header_law():
    mem = bytearray(65536)
    mem[0xC000] = 0xAA
    t = Tape()
    t.save("X", 0xC000, 0xC001, mem)
    hdr = t.stream[1:1 + HEADER_LEN]
    assert hdr[0] == 0x01
    assert hdr[1] == ord("X")
    assert hdr[17] == 0x00 and hdr[18] == 0xC0


def test_pulse_roundtrip():
    from tape import decode_pulses, encode_pulses
    data = bytes(range(256))
    assert decode_pulses(encode_pulses(data)) == data


def main():
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    failed = 0
    for t in tests:
        try:
            t()
            print("ok   %s" % t.__name__)
        except AssertionError as e:
            failed += 1
            print("FAIL %s: %s" % (t.__name__, e))
    print("%d/%d passed" % (len(tests) - failed, len(tests)))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
