"""Tests for the program interpreter oracle (RUN/GOTO/END)."""

import os
import sys

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from basic_line import tokenize
from basic_prog import Interpreter, StepLimit


# An interpreter with these (number, text) lines stored.
def make(lines):
    it = Interpreter()
    for ln, src in lines:
        it.program.insert_line(ln, tokenize(src))
    return it


# Lines run in order.
def test_sequential_run():
    it = make([(10, "PRINT 1"), (20, "PRINT 2")])
    assert it.execute() == "1\n2"


# GOTO passes over line 20.
def test_goto_forward():
    it = make([(10, "GOTO 30"), (20, "PRINT 99"), (30, "PRINT 7")])
    assert it.execute() == "7"


# A variable keeps its value from one line to the next.
def test_let_across_lines():
    it = make([(10, "A=5"), (20, "PRINT A*2")])
    assert it.execute() == "10"


# END: line 30 is never reached.
def test_end_stops():
    it = make([(10, "PRINT 1"), (20, "END"), (30, "PRINT 2")])
    assert it.execute() == "1"


# An endless loop is stopped by the limit instead of hanging the tests.
def test_step_limit():
    it = make([(10, "GOTO 10")])
    try:
        it.execute(max_steps=100)
        assert False, "should raise StepLimit"
    except StepLimit:
        pass


# THEN with a line number is a jump.
def test_if_then_goto():
    it = make([(10, "A=1"), (20, "IF A=1 THEN 40"), (30, "GOTO 50"), (40, "PRINT 1"), (50, "PRINT 0")])
    assert it.execute() == "1\n0"


# With a false condition the program goes on at the next line.
def test_if_false_skips():
    it = make([(10, "A=2"), (20, "IF A=1 THEN 40"), (30, "GOTO 50"), (40, "PRINT 1"), (50, "PRINT 0")])
    assert it.execute() == "0"


# A true comparison is -1, a false one 0.
def test_comparisons():
    from basic_expr import evaluate as ev
    from basic_line import tokenize as tk
    assert ev(tk("3>2")).to_float() == -1
    assert ev(tk("2>3")).to_float() == 0
    assert ev(tk("2=2")).to_float() == -1
    assert ev(tk("2<3")).to_float() == -1


# THEN with a statement runs it and then goes on.
def test_if_then_inline():
    it = make([(10, "A=5"), (20, "IF A>3 THEN PRINT 9"), (30, "PRINT 0")])
    assert it.execute() == "9\n0"


# The end value itself is still used.
def test_for_next():
    it = make([(10, "FOR I=1 TO 3"), (20, "PRINT I"), (30, "NEXT I")])
    assert it.execute() == "1\n2\n3"


# Counting down.
def test_for_step_negative():
    it = make([(10, "FOR I=10 TO 2 STEP -2"), (20, "PRINT I"), (30, "NEXT I")])
    assert it.execute() == "10\n8\n6\n4\n2"


# As in BASIC V2, the test comes at NEXT: the body always runs once.
def test_for_runs_body_once_when_start_gt_end():
    it = make([(10, "FOR I=5 TO 1"), (20, "PRINT I"), (30, "NEXT I"), (40, "PRINT 0")])
    assert it.execute() == "5\n0"


# RETURN goes on after the GOSUB.
def test_gosub_return():
    it = make([(10, "GOSUB 100"), (20, "PRINT 2"), (30, "END"),
               (100, "PRINT 1"), (110, "RETURN")])
    assert it.execute() == "1\n2"


# A GOSUB inside a subroutine: each RETURN finds its own caller.
def test_gosub_nested():
    it = make([(10, "GOSUB 100"), (20, "PRINT 3"), (30, "END"),
               (100, "PRINT 1"), (110, "GOSUB 200"), (120, "PRINT 2"), (130, "RETURN"),
               (200, "PRINT 9"), (210, "RETURN")])
    assert it.execute() == "1\n9\n2\n3"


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
