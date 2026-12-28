"""Tests for the BASIC expression evaluator oracle."""

import os
import sys

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from basic_expr import evaluate
from basic_line import tokenize
from cbm_float import CbmFloat


# The value of an expression written as BASIC text.
def ev(src, variables=None):
    return evaluate(tokenize(src), variables).to_float()


# Equal but for rounding.
def near(a, b):
    assert abs(a - b) < 1e-6, "%r != %r" % (a, b)


# * and / before + and -, brackets first, ^ before all of them.
def test_precedence():
    near(ev("1+2*3"), 7.0)
    near(ev("(1+2)*3"), 9.0)
    near(ev("10/4"), 2.5)
    near(ev("2^3"), 8.0)
    near(ev("2^3^2"), 512.0)  # the model works from the right here: 2^(3^2)


# A minus sign in front of a number, a bracket or another minus.
def test_unary_and_signs():
    near(ev("-3+1"), -2.0)
    near(ev("-(2+3)"), -5.0)
    near(ev("5-8"), -3.0)
    near(ev("--4"), 4.0)


def test_variables():
    near(ev("A*2", {"A": CbmFloat.from_float(21.0)}), 42.0)
    near(ev("B", {}), 0.0)  # a variable never set is 0


# A string has no numeric value: to_float() on it has to fail in some way.
def test_strings_rejected():
    try:
        ev('"HI"')
        assert False, "should raise"
    except Exception:
        pass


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
