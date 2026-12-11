"""Tests for the keyboard matrix oracle."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from kbd import STOP_COL, STOP_ROW_BIT, Keyboard


def test_stop_detection():
    k = Keyboard()
    assert not k.stop_pressed()
    k.press(7, 7)
    assert k.stop_pressed()
    k.release_all()
    assert not k.stop_pressed()


def test_other_key_not_stop():
    k = Keyboard()
    k.press(0, 0)
    assert not k.stop_pressed()
    assert k.scan() == [(0xFE, 0x01)]


def test_stop_constants():
    assert STOP_COL == 0x7F and STOP_ROW_BIT == 0x80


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
