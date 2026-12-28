"""Tests for the tape model (tools/tape.py): the documented CBM tape format.

The model writes the .TAP files VICE plays to our KERNAL and reads the ones
VICE records from it, so it is checked here on its own: byte encoding, the
check bit, block layout, header layout and a .TAP round trip. The VICE cases
in tools/vice_test.py (case_tape_*) check the ROM against it.
"""

import os
import sys
import tempfile

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

import tape
from tape import LONG, MEDIUM, SHORT


def test_byte_pulses():
    # $01: marker L M, bit 0 = 1 (M S), seven 0 bits (S M), one 1 bit so far
    # (odd) -> check bit 0 (S M)
    p = tape.byte_pulses(0x01)
    assert p[:2] == [LONG, MEDIUM]
    assert p[2:4] == [MEDIUM, SHORT]
    assert p[4:18] == [SHORT, MEDIUM] * 7
    assert p[18:20] == [SHORT, MEDIUM]
    assert len(p) == 20


# The first pulse of each of the nine pairs is medium for a 1.
def test_check_bit_makes_ones_odd():
    for b in range(256):
        p = tape.byte_pulses(b)
        ones = sum(1 for k in range(9) if p[2 + 2 * k] == MEDIUM)
        assert ones % 2 == 1, "byte $%02X" % b


# Type, start, end, 16 characters of name, and spaces to the end.
def test_header_layout():
    h = tape.header(tape.T_PRG_ABS, 0xC000, 0xC123, "GAME")
    assert len(h) == tape.HEADER_LEN
    assert h[0] == 3
    assert h[1:5] == bytes([0x00, 0xC0, 0x23, 0xC1])
    assert h[5:21] == b"GAME" + b" " * 12
    assert h[21:] == b" " * (192 - 21)


# Each block is on the tape twice, and both copies are read.
def test_block_both_copies():
    data = bytes(range(40))
    blocks = tape.decode_blocks(tape.block_pulses(data, leader=100))
    assert blocks == [(0x89, data, True), (0x09, data, True)]


def test_bad_checksum_seen():
    p = tape.block_pulses(b"\x10\x20", leader=50)
    # flip bit 0 of the first data byte in the first copy (both bit pulses);
    # the check bit is flipped too, so parity still passes: only the
    # checksum catches it
    start = 50 + 9 * 20  # leader, countdown of 9 bytes
    i = start + 2  # bit 0 of the byte
    p[i:i + 2] = [MEDIUM, SHORT]
    j = start + 18  # the check bit
    p[j:j + 2] = [MEDIUM, SHORT] if p[j] == SHORT else [SHORT, MEDIUM]
    blocks = tape.decode_blocks(p)
    assert blocks[0][2] is False and blocks[1][2] is True


# A program written to a .TAP file and read back.
def test_tap_roundtrip():
    data = bytes((i * 7 + 3) & 0xFF for i in range(500))
    pulses = tape.program_pulses("PROG", 0x0801, data)
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "t.tap")
        tape.write_tap(path, pulses)
        back = tape.read_tap(path)
    files = tape.files_on_tape(back)
    assert len(files) == 1
    hdr, body = files[0]
    assert hdr[0] == tape.T_PRG and hdr[1:5] == bytes([0x01, 0x08, 0xF5, 0x09])  # $0801 and $0801 + 500
    assert body == data


def test_data_file_blocks():
    data = bytes(range(1, 192)) * 2         # exactly two full blocks
    blocks = tape.decode_blocks(tape.data_file_pulses("LOG", data, eot=True))
    firsts = [d for cd, d, ok in blocks if cd == 0x89]
    assert firsts[0][0] == tape.T_SEQ_HDR and firsts[0][5:8] == b"LOG"
    assert [b[0] for b in firsts[1:4]] == [2, 2, 2]
    assert firsts[3][1] == 0                # the terminator in a block of its own
    assert firsts[4][0] == tape.T_EOT
    assert tape.data_file_bytes(firsts[1:4]) == data


# With no fault the pulses stay as they are; with speed, flutter and jitter
# each one stays within the limits asked for.
def test_worn_tape():
    p = tape.block_pulses(b"WORN", leader=200)
    assert tape.worn(p) == p
    slow = tape.worn(p, speed=0.9, flutter=0.03, jitter=24)
    assert len(slow) == len(p)
    assert all(abs(w - c / 0.9) <= c / 0.9 * 0.03 + 25 for w, c in zip(slow, p))
    assert slow == tape.worn(p, speed=0.9, flutter=0.03, jitter=24)   # seeded


# Run every function here whose name starts with test_, in the order of the
# names, and count the failures. The exit code is 1 when one failed, which
# stops make.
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
