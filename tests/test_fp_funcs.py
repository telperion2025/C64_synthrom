"""Tests for the FP function reference layer."""

import math
import os
import sys

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

import cbm_fp_funcs as F
from cbm_float import CbmFloat


def f(x):
    return CbmFloat.from_float(x)


def near(a, b):
    assert abs(a - b) < 1e-6, "%r != %r" % (a, b)


# One value of each function that is known by heart.
def test_math_funcs():
    near(F.sqr(f(16.0)).to_float(), 4.0)
    near(F.log(f(math.e)).to_float(), 1.0)
    near(F.exp(f(1.0)).to_float(), math.e)
    near(F.sin(f(0.0)).to_float(), 0.0)
    near(F.cos(f(0.0)).to_float(), 1.0)
    near(F.tan(f(0.0)).to_float(), 0.0)
    near(F.atn(f(1.0)).to_float(), math.pi / 4)


# The same seed gives the same number, and all are from 0 up to 1.
def test_rnd_range_and_determinism():
    r1 = F.Rnd(42.0)
    r2 = F.Rnd(42.0)
    a = F.rnd(f(1.0), r1).to_float()
    b = F.rnd(f(1.0), r2).to_float()
    assert a == b
    assert 0.0 <= a < 1.0
    assert F.rnd(f(0.0), F.Rnd(1.0)).to_float() >= 0.0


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
