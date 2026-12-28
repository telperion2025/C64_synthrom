"""Tests for the direct-mode runner oracle (LET + PRINT)."""

import os
import sys

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from basic_run import Runner


# LET with and without the word.
def test_let_print():
    r = Runner()
    assert r.run_direct("LET A=5") == ""
    assert r.run_direct("PRINT A*2") == "10"
    assert r.run_direct("B=7") == ""
    assert r.run_direct("PRINT A+B") == "12"


# PRINT works out an expression.
def test_print_expr():
    r = Runner()
    assert r.run_direct("PRINT 1+2*3") == "7"


# Strings, string variables, LEN, and comparing two strings.
def test_strings():
    r = Runner()
    assert r.run_direct('PRINT "HI"') == "HI"
    assert r.run_direct('A$="AB"') == ""
    assert r.run_direct("PRINT A$") == "AB"
    assert r.run_direct('PRINT LEN("ABC")') == "3"
    assert r.run_direct("PRINT LEN(A$)") == "2"
    assert r.run_direct('PRINT "A"=A$') == "0"


# Nothing has to be set before it is used.
def test_undefined_var_is_zero():
    r = Runner()
    assert r.run_direct("PRINT Z") == "0"


# INPUT takes a number; text gives the message to try again.
def test_input():
    r = Runner()
    r.inputs = ["42"]
    assert r.run_direct("INPUT A") == ""
    assert r.run_direct("PRINT A*2") == "84"
    r.inputs = ["abc"]
    assert r.run_direct("INPUT B") == "?REDO FROM START"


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
