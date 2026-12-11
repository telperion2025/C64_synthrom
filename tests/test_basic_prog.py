"""Tests for the program interpreter oracle (RUN/GOTO/END)."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from basic_line import tokenize
from basic_prog import Interpreter, StepLimit


def make(lines):
    it = Interpreter()
    for ln, src in lines:
        it.program.insert_line(ln, tokenize(src))
    return it


def test_sequential_run():
    it = make([(10, "PRINT 1"), (20, "PRINT 2")])
    assert it.execute() == "1\n2"


def test_goto_forward():
    it = make([(10, "GOTO 30"), (20, "PRINT 99"), (30, "PRINT 7")])
    assert it.execute() == "7"


def test_let_across_lines():
    it = make([(10, "A=5"), (20, "PRINT A*2")])
    assert it.execute() == "10"


def test_end_stops():
    it = make([(10, "PRINT 1"), (20, "END"), (30, "PRINT 2")])
    assert it.execute() == "1"


def test_step_limit():
    it = make([(10, "GOTO 10")])
    try:
        it.execute(max_steps=100)
        assert False, "should raise StepLimit"
    except StepLimit:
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
