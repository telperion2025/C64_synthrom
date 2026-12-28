"""The BASIC ROM run in the 6502 simulator with our KERNAL: lines are typed
through the keyboard buffer ($0277/$C6, the documented interface) and the
screen is read back. Expected outputs are what the stock ROM prints for the
same lines in VICE (tools/vice_test.py case_basic_vs_stock checks the real
thing); blank rows are ignored here."""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
# The modules under test are in tools/.
sys.path.insert(0, os.path.join(ROOT, "tools"))

from sim6502 import CPU
from petscii import screen_grid

# SYNTH_BUILD: test images from another folder
BUILD = os.environ.get("SYNTH_BUILD", os.path.join(ROOT, "build"))


# {label: address} from the label file.
def labels():
    out = {}
    for ln in open(os.path.join(BUILD, "synth-basic.lbl")):
        parts = ln.split()
        if len(parts) >= 2:
            out[parts[1]] = int(parts[0], 16)
    return out


# A whole computer with both ROMs, booted to READY. and run by the simulator.
class Machine:
    def __init__(self):
        self.lbl = labels()
        mem = bytearray(65536)
        mem[0xE000:] = open(os.path.join(BUILD, "synth-kernal.bin"), "rb").read()
        mem[0xA000:0xC000] = open(os.path.join(BUILD, "synth-basic.bin"), "rb").read()
        self.mem = mem
        self.cpu = CPU(mem)
        self.cpu.pc = mem[0xFFFC] | mem[0xFFFD] << 8  # start at the reset vector
        assert self.feed(""), "no READY. at boot"

    def feed(self, keys, max_steps=4000000):
        """Type keys; run until BASIC waits for a key with none left."""
        keys = list(keys)
        wait = self.lbl["read_line"]
        cpu, mem = self.cpu, self.mem
        # Whenever the keyboard buffer is empty, put in the next (up to ten)
        # keys.
        for _ in range(max_steps):
            if mem[0xC6] == 0 and keys:
                chunk, keys = keys[:10], keys[10:]
                mem[0x0277:0x0277 + len(chunk)] = bytes(ord(c) for c in chunk)
                mem[0xC6] = len(chunk)
            # read_line with nothing left to read: BASIC has done all that was
            # typed.
            if cpu.pc == wait and mem[0xC6] == 0 and not keys:
                return True
            cpu.step()
            cpu.steps += 1  # the raster counter runs on it
        return False

    # The screen as 25 lines.
    def rows(self):
        return [r.rstrip() for r in screen_grid(bytes(self.mem[0x0400:0x07E8])).split("\n")]

    def line(self, text):
        """Type a line; the non-blank rows it printed (READY. dropped)."""
        self.mem[0x0400:0x07E8] = b"\x20" * 1000     # a clean page to read
        assert self.feed(text + "\r"), "no READY. after %r" % text
        out = [r.strip() for r in self.rows() if r.strip()]
        shown = text.replace("^", "\u2191")      # up-arrow on the screen
        # A long line takes up more than one row: take each row of it away.
        for chunk in (shown[i:i + 40].strip() for i in range(0, len(shown), 40)):
            if chunk in out:
                out.remove(chunk)          # the echo of the typed line
        return [r for r in out if r != "READY."]


# (what is typed, the rows it prints). A number has a space or a minus in
# front and a space behind, which is why the gaps look uneven.
CASES = [
    ("PRINT 1/3;2/3;-1/3", [".333333333  .666666667 -.333333333"]),
    ("PRINT 1E9;1E-9;123456789;1234567890", ["1E+09  1E-09  123456789  1.23456789E+09"]),
    ("PRINT 1;2;3:PRINT -1;-2", ["1  2  3", "-1 -2"]),
    ("A%=3.7:B%=-3.7:PRINT A%;B%;A%/2", ["3 -4  1.5"]),
    ("PRINT 5 AND 3;5 OR 3;NOT 5;-1 AND 255", ["1  7 -6  255"]),
    ("PRINT INT(-3.5);ABS(-7);SGN(-2);SGN(0)", ["-4  7 -1  0"]),
    ('A$="AB":B$=A$+"CD"+A$:PRINT B$;LEN(B$)', ["ABCDAB 6"]),
    ('PRINT 1<2;2<1;"A"<"B";"X"<"XY";2>=2;1<>1', ["-1  0 -1 -1 -1  0"]),
    ("FOR I=1 TO 2 STEP .5:PRINT I;:NEXT", ["1  1.5  2"]),
    ("PRINT 1E38*10", ["?OVERFLOW  ERROR"]),
    ("PRINT 1/0", ["?DIVISION BY ZERO  ERROR"]),
    ('PRINT "A"+1', ["?TYPE MISMATCH  ERROR"]),
    ("A%=40000", ["?ILLEGAL QUANTITY  ERROR"]),
    ("NEXT", ["?NEXT WITHOUT FOR  ERROR"]),
    ("GOTO 999", ["?UNDEF'D STATEMENT  ERROR"]),
    ("AB=1:ABC=2:PRINT AB", ["2"]),
    ("PRINT 7-2-1;8/2/2;(2+3)*(4-1)/5;-2*-2", ["4  2  3  4"]),
    # M2 step 3: math functions (values as the stock ROM prints them)
    ("PRINT LOG(1);EXP(0);2^.5;2^-.5;0^-1", ["0  1  1.41421356  .707106781  0"]),
    ("PRINT SQR(2);SIN(0);COS(0);ATN(0);INT(RND(-1)*0)", ["1.41421356  0  1  0  0"]),
    # a rounding carry into the exponent: .99999999999 is 1
    ("PRINT .99999999999;1.9999999999", ["1  2"]),
    ('DIM A(3),B$(2):A(3)=7:B$(2)="Z":PRINT A(3);B$(2);A(1)', ["7 Z 0"]),
    ('PRINT LEFT$("HELLO",2);MID$("HELLO",2,3);RIGHT$("HELLO",1);ASC("A");CHR$(66)', ["HEELLO 65 B"]),
    ("PRINT VAL(\"12.5\");STR$(-3);LEN(STR$(7))", ["12.5 -3 2"]),
]


# All of the cases above, one after another on the same machine.
def test_direct_mode_lines():
    m = Machine()
    for text, want in CASES:
        got = m.line(text)
        assert got == want, "%s: want %r got %r" % (text, want, got)


# Nested loops closed by one NEXT, a subroutine, END, and LIST with a range.
def test_program_with_loops_and_subroutines():
    m = Machine()
    for ln in ("10 FOR I=1 TO 3:FOR J=1 TO 2:PRINT I*J;:NEXT J,I",
               "20 PRINT", '30 GOSUB 100:PRINT "BACK":END', '100 PRINT "SUB":RETURN'):
        assert m.line(ln) == []
    assert m.line("RUN") == ["1  2  2  4  3  6", "SUB", "BACK"]
    assert m.line("LIST 20-30") == ["20 PRINT", '30 GOSUB 100:PRINT "BACK":END']


def test_strings_are_collected():
    """600 concatenations need far more than 38K without a garbage
    collector."""
    m = Machine()
    m.line('10 A$="":FOR I=1 TO 600:A$=A$+"XYZ":IF LEN(A$)>240 THEN A$=""')
    m.line("20 NEXT:PRINT LEN(A$)")
    assert m.line("RUN") == ["99"]


def test_shift_run_stop_loads_and_runs():
    """SHIFT + RUN/STOP (code $83) types LOAD and RUN."""
    m = Machine()
    assert m.line('10 PRINT "RUNNING"') == []
    # The program's end address: LOAD returns it in X and Y.
    end = m.mem[0x2D] | m.mem[0x2E] << 8
    # a LOAD that leaves the program as it is: LDX #end / LDY #>end / CLC / RTS
    # Change the LOAD vector to that code in the tape buffer.
    m.mem[0x033C:0x0342] = bytes([0xA2, end & 0xFF, 0xA0, end >> 8, 0x18, 0x60])
    m.mem[0x0330:0x0332] = bytes([0x3C, 0x03])
    m.mem[0x0400:0x07E8] = b"\x20" * 1000
    assert m.feed("\x83")
    shown = [r for r in m.rows() if r]
    assert [r for r in shown if r != "READY."] == ["LOAD", "RUN", "RUNNING"], shown


def test_free_zero_page_is_left_alone():
    """$02 and $FB-$FE belong to programs (interrupt routines count in $02
    while BASIC runs: Rescue 17)."""
    free = [0x02, 0xFB, 0xFC, 0xFD, 0xFE]
    m = Machine()
    for a in free:
        m.mem[a] = 0xA5
    m.line('10 A$="X":DIM B(3,2),C$(4):FOR I=1 TO 3:B(I,1)=RND(1)*7+1:NEXT')
    m.line('20 C$(2)=LEFT$(A$+STR$(SIN(2)^2/3-1),4):DEF FNA(X)=X*2 AND 255:PRINT FNA(4)')
    m.line('30 IF A$<"Y" AND NOT I=2 THEN POKE 1024+I*2,PEEK(1024)OR 1:READ Q:DATA 1.5E3')
    m.line("RUN")
    m.line("LIST")
    m.line("PRINT FRE(0);TI$;VAL(\"12\")")
    for a in free:
        assert m.mem[a] == 0xA5, "$%02X was written" % a


# STOP inside a line, and CONT going on after it.
def test_stop_and_cont():
    m = Machine()
    for ln in ('10 PRINT "A":STOP', '20 PRINT "B"'):
        m.line(ln)
    assert m.line("RUN") == ["A", "BREAK IN 10"]
    assert m.line("CONT") == ["B"]
    assert m.line("CONT") == []                     # at the end: nothing left
    assert m.line("CONT") == []


# RUN 10 starts the DATA over again, like RUN.
def test_run_with_a_line_number_restores():
    m = Machine()
    for ln in ("10 READ A:PRINT A:END", "20 DATA 7"):
        m.line(ln)
    assert m.line("RUN") == ["7"]
    assert m.line("RUN 10") == ["7"]                # not ?OUT OF DATA


# Both codes of the pi key, shifted and not.
def test_pi():
    m = Machine()
    for key in ("\xde", "\xff"):
        assert m.line("PRINT 2*%s" % key)[-1] == "6.28318531"


# After CLR, READ starts at the first DATA item again (and A is 0).
def test_clr_restores_the_data_pointer():
    m = Machine()
    m.line("10 READ A:CLR:READ B:PRINT A;B")
    m.line("20 DATA 7,8")
    assert m.line("RUN") == ["0  7"]


# $9D (157) is $80 in direct mode and 0 while a program runs; what a program
# puts there does not outlive it.
def test_messages_are_off_while_a_program_runs():
    m = Machine()
    assert m.mem[0x9D] == 0x80
    m.line("10 POKE 828,PEEK(157):POKE 157,64")
    m.line("RUN")
    assert m.mem[828] == 0 and m.mem[0x9D] == 0x80


def test_shifted_space_in_a_line():
    m = Machine()                                   # left out, not an error
    assert m.line("PRINT\xa07")[-1] == "7"


def test_screen_editor():
    """RETURN reads the line back from the screen: a listed line edited in
    place becomes a new line; a line typed past column 39 continues on the
    next row; INPUT's prompt is not part of the answer."""
    m = Machine()
    m.line('10 PRINT "HELLO"')
    m.line("LIST")
    assert m.feed("\x91\x9120\r"), "no READY."     # up twice: the listed line
    assert m.line("LIST") == ['10 PRINT "HELLO"', '20 PRINT "HELLO"']
    long = '30 PRINT "' + "A" * 50 + '"'
    m.line(long)
    assert m.line("LIST 30") == [long[:40], long[40:]]
    m.line("NEW")
    m.line('10 INPUT "NAME";N$:PRINT "HI ";N$;"!"')
    m.line("RUN")
    m.feed("BOB\r")
    assert "HI BOB!" in [r.strip() for r in m.rows()]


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
