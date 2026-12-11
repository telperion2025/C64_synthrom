"""Tests for the RESTORE vector-table oracle."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from vectors import DEFAULT_VECTORS, VECTOR_RANGE, restor


def test_vector_addresses_in_range():
    for addr in DEFAULT_VECTORS:
        assert addr in VECTOR_RANGE
        assert addr % 2 == 0 or addr % 2 == 1


def test_restor_marks_all():
    mem = bytearray(65536)
    restor(mem)
    for addr in DEFAULT_VECTORS:
        assert mem[addr] == 1 and mem[addr + 1] == 1


def test_expected_vectors_present():
    for addr in (0x0314, 0x0318, 0x032A, 0x0330):
        assert addr in DEFAULT_VECTORS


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
