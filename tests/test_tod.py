"""Tests for the TOD clock oracle."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from tod import TodClock


def test_set_read_tick():
    c = TodClock()
    c.set(3600 * 60)
    assert c.read() == 3600 * 60
    c.tick(30)
    assert c.read() == 3600 * 60 + 30


def test_tod_roundtrip():
    c = TodClock()
    c.set(0)
    c.from_tod(5, 30, 14, 9, 1)
    tenths, s, m, h, pm = c.to_tod()
    assert (tenths, s, m, h, pm) == (5, 30, 14, 9, 1)


def test_midnight_wrap():
    c = TodClock()
    c.set(24 * 3600 * 60 - 1)
    c.tick(1)
    assert c.read() == 0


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
