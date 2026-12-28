"""Tests for the M2 reference data: CBM float model + BASIC token/error tables."""

import os
import sys

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from cbm_float import CbmFloat
from basic_tokens import TOKENS, ERRORS, PRINT_ABBREV


def f(x):
    return CbmFloat.from_float(x)


def test_known_encodings():
    # bit 7 of the first mantissa byte is the sign; the leading 1 is implied
    assert f(1.0).to_bytes() == bytes([0x81, 0x00, 0, 0, 0])
    assert f(2.0).to_bytes() == bytes([0x82, 0x00, 0, 0, 0])
    assert f(0.5).to_bytes() == bytes([0x80, 0x00, 0, 0, 0])
    assert f(-1.0).to_bytes() == bytes([0x81, 0x80, 0, 0, 0])
    assert f(10.0).to_bytes() == bytes([0x84, 0x20, 0, 0, 0])
    assert CbmFloat().to_bytes() == bytes(5)


# One example for each operation, with signs.
def test_arithmetic():
    assert abs(f(1.0).add(f(2.0)).to_float() - 3.0) < 1e-6
    assert abs(f(2.0).mul(f(3.0)).to_float() - 6.0) < 1e-6
    assert abs(f(6.0).div(f(3.0)).to_float() - 2.0) < 1e-6
    assert abs(f(0.5).add(f(0.5)).to_float() - 1.0) < 1e-6
    assert abs(f(5.0).sub(f(8.0)).to_float() + 3.0) < 1e-6
    assert abs(f(-2.0).mul(f(4.0)).to_float() + 8.0) < 1e-6
    assert f(3.0).cmp(f(3.0)) == 0
    assert f(2.0).cmp(f(3.0)) == -1
    assert f(-3.0).cmp(f(2.0)) == -1


# Whole numbers there and back.
def test_int_conversion():
    assert CbmFloat.from_int(42).to_int() == 42
    assert CbmFloat.from_int(-7).to_int() == -7
    assert CbmFloat.from_int(0).to_bytes() == bytes(5)


# A few tokens by their published value, and the number of them ($80-$CB and
# pi).
def test_token_table():
    assert TOKENS[0x80] == "END"
    assert TOKENS[0xCB] == "GO"
    assert TOKENS[0xCA] == "MID$"
    assert TOKENS[0xB9] == "POS"
    assert TOKENS[0x9D] == "CMD"
    assert TOKENS[0x9E] == "SYS"
    assert TOKENS[0x9F] == "OPEN"
    assert TOKENS[0xA0] == "CLOSE"
    assert TOKENS[0x99] == "PRINT"
    assert TOKENS[0xFF] == "π"
    assert len(TOKENS) == 0xCB - 0x80 + 2
    assert PRINT_ABBREV["?"] == 0x99


# Whole statements as the bytes that end up in memory.
def test_token_bytes_per_prg():
    from basic_line import tokenize
    assert tokenize("SYS 2061") == bytes([0x9E, 0x20, 0x32, 0x30, 0x36, 0x31])  # "2061" stays text
    assert tokenize("GO TO") == bytes([0xCB, 0x20, 0xA4])
    assert tokenize("PRINT POS(0)") == bytes([0x99, 0x20, 0xB9, 0x28, 0x30, 0x29])
    assert tokenize("MID$") == bytes([0xCA])


# The messages are there, and none twice.
def test_error_table():
    assert "SYNTAX ERROR" in ERRORS
    assert "UNDEF'D STATEMENT" in ERRORS
    assert len(ERRORS) == len(set(ERRORS))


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
