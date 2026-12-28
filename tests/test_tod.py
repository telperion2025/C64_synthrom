"""Tests for the jiffy clock (TI) oracle."""

import os
import sys

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from tod import ROLLOVER, JiffyClock


# The lowest byte is the one that counts fastest.
def test_little_endian_bytes():
    c = JiffyClock()
    c.set(0x010203)
    assert (c.lo(), c.mid(), c.hi()) == (0x03, 0x02, 0x01)


# $4F19FF is one jiffy before midnight; $4F1A00 would be 24:00:00.
def test_rollover_at_24h_boundary():
    c = JiffyClock()
    c.set(0x4F19FF)
    c.tick(1)
    assert c.read() == 0


# One jiffy, and one second.
def test_tick_and_rollover():
    c = JiffyClock()
    c.set(ROLLOVER - 1)
    c.tick(1)
    assert c.read() == 0
    c.set(0)
    c.tick(60)
    assert c.read() == 60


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
