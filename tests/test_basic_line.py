"""Round-trip tests for the BASIC line reference model."""

import os
import sys

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from basic_line import Program, detokenize, parse_line_number, tokenize


# Keywords become one byte. "GO TO" with a space is two tokens, GO and TO.
def test_tokenize_keywords():
    assert tokenize("PRINT") == bytes([0x99])
    assert tokenize("?") == bytes([0x99])
    assert tokenize("GOTO") == bytes([0x89])
    assert tokenize("GOSUB") == bytes([0x8D])
    assert tokenize("GO TO") == bytes([0xCB, 0x20, 0xA4])


# Turning a line into tokens and back gives the same text.
def test_tokenize_roundtrip():
    for src in ["PRINT 1+2", 'PRINT "HELLO"', "IF A=1 THEN GOTO 10", "X=PEEK(49152)"]:
        assert detokenize(tokenize(src)) == src, src


# The line number is split off; a line without one is a direct command.
def test_line_number_parse():
    assert parse_line_number("10 PRINT") == (10, " PRINT")
    assert parse_line_number("LIST") == (None, "LIST")


# Lines are kept in order, and a line with a number that is there already
# takes that one's place.
def test_program_store_and_list():
    p = Program()
    p.insert_line(20, tokenize("PRINT 2"))
    p.insert_line(10, tokenize("PRINT 1"))
    p.insert_line(20, tokenize("PRINT 3"))
    assert p.list_text() == "10 PRINT 1\n20 PRINT 3"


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
