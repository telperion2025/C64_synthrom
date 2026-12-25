"""Tests for the BASIC expression evaluator oracle."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from basic_expr import evaluate
from basic_line import tokenize
from cbm_float import CbmFloat


def ev(src, variables=None):
    return evaluate(tokenize(src), variables).to_float()


def near(a, b):
    assert abs(a - b) < 1e-6, "%r != %r" % (a, b)


def test_precedence():
    near(ev("1+2*3"), 7.0)
    near(ev("(1+2)*3"), 9.0)
    near(ev("10/4"), 2.5)
    near(ev("2^3"), 8.0)
    near(ev("2^3^2"), 512.0)


def test_unary_and_signs():
    near(ev("-3+1"), -2.0)
    near(ev("-(2+3)"), -5.0)
    near(ev("5-8"), -3.0)
    near(ev("--4"), 4.0)


def test_variables():
    near(ev("A*2", {"A": CbmFloat.from_float(21.0)}), 42.0)
    near(ev("B", {}), 0.0)


def test_strings_rejected():
    try:
        ev('"HI"')
        assert False, "should raise"
    except Exception:
        pass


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
