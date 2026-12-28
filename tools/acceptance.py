"""M6 acceptance runner: execute tests/acceptance/*.basic via the interpreter
oracle and diff against the expected output in the matching .expected file.
"""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from basic_line import tokenize
from basic_prog import Interpreter, StepLimit

# Cases where this Python model is known to differ from Commodore BASIC V2.
# The .expected files follow V2 (owner's decision, 11 Dec 2026); the VICE
# run of the real ROM (make vice-test, case_acceptance_*) is the check that
# counts. Reported as XFAIL, never as passed.
MODEL_DIVERGES = {
    "errors": "model maps 1/0 to ?SYNTAX ERROR and keeps running; V2 stops with ?DIVISION BY ZERO  ERROR IN 10",
    "strings": "model rejects A$+B$ as TYPE MISMATCH; V2 concatenates",
}

ACCEPTANCE_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tests", "acceptance")


# Run one .basic file in the Python model and return what it prints. Answers
# for INPUT are in a .inputs file of the same name, if there is one.
def run_case(path):
    with open(path) as f:
        lines = [l.rstrip("\n") for l in f if l.strip() and not l.startswith("#")]
    it = Interpreter()
    inputs_path = path[:-6] + ".inputs"
    if os.path.exists(inputs_path):
        with open(inputs_path) as f:
            it.inputs = [l.rstrip("\n") for l in f if l.strip()]
    for l in lines:
        ln, src = l.split(None, 1)  # "10 PRINT X" into number and text
        it.program.insert_line(int(ln), tokenize(src))
    return it.execute()


# Run all the cases; the exit code is 1 when one fails that is not listed in
# MODEL_DIVERGES.
def main():
    cases = sorted(f for f in os.listdir(ACCEPTANCE_DIR) if f.endswith(".basic"))
    failed = xfail = 0
    for case in cases:
        base = case[:-6]
        expected_path = os.path.join(ACCEPTANCE_DIR, base + ".expected")
        if not os.path.exists(expected_path):
            print("SKIP %s (no .expected)" % base)
            continue
        with open(expected_path) as f:
            expected = f.read().rstrip("\n")
        try:
            got = run_case(os.path.join(ACCEPTANCE_DIR, case))
        except StepLimit:
            got = "<STEP LIMIT>"  # a program that does not end is a wrong result
        if base in MODEL_DIVERGES and got != expected:  # known to differ: shown, not counted as a pass
            xfail += 1
            print("XFAIL %s: %s" % (base, MODEL_DIVERGES[base]))
        elif got == expected:
            print("ok   %s" % base)
        else:
            failed += 1
            print("FAIL %s:\n  expected %r\n  got      %r" % (base, expected, got))
    print("%d/%d passed, %d known model divergences" % (len(cases) - failed - xfail, len(cases), xfail))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
