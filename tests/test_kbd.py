"""Tests for the keyboard matrix oracle."""

import os
import sys

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from kbd import STOP_COL, STOP_ROW_BIT, Keyboard


# Column 7, row 7 is STOP; after letting go it is not pressed any more.
def test_stop_detection():
    k = Keyboard()
    assert not k.stop_pressed()
    k.press(7, 7)
    assert k.stop_pressed()
    k.release_all()
    assert not k.stop_pressed()


# Another key is seen, but not as STOP.
def test_other_key_not_stop():
    k = Keyboard()
    k.press(0, 0)
    assert not k.stop_pressed()
    assert k.scan() == [(0xFE, 0x01)]


# The two values the KERNAL compares with.
def test_stop_constants():
    assert STOP_COL == 0x7F and STOP_ROW_BIT == 0x80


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
