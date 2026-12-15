#!/usr/bin/env python3
"""BASIC lines and short programs typed into VICE, our ROM against what the
stock ROM printed for the same lines (tests/basic_stock.json, recorded with
the stock images as a black-box oracle; only the screen output is kept).

    python3 tools/basic_vs_stock.py record     (SYNTH_STOCK_ROMS=<dir>)
    python3 tools/basic_vs_stock.py check      (our build/ images)

tools/vice_test.py runs the check as case_basic_vs_stock."""

import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
EXPECTED = os.path.join(HERE, "..", "tests", "basic_stock.json")

# One VICE session per script. A line starting with a digit is stored, not
# run; every other line's output (the rows between it and READY.) is kept.
SCRIPTS = [
 ["PRINT 1/3;2/3;-1/3", "PRINT 1E9;1E-9;123456789;1234567890", "PRINT .1+.2;100*1.1;3.14159*2", "PRINT 1;2;3:PRINT -1;-2:PRINT \"A\";\"B\"",
  "PRINT 1,2,3,4,5", "PRINT 1<2;2<1;1=1;\"A\"<\"B\"", "PRINT 2>=2;1<>1;3=<2;\"B\">\"A\"",
  "A%=3.7:B%=-3.7:PRINT A%;B%;A%/2", "PRINT 5 AND 3;5 OR 3;NOT 5;-1 AND 255",
  "PRINT INT(-3.5);INT(3.5);ABS(-7);SGN(-2);SGN(0);SGN(9)",
  "A$=\"AB\":B$=A$+\"CD\"+A$:PRINT B$;LEN(B$)", "PRINT \"X\"<\"XY\";\"ABC\"=\"ABC\"",
  "A=1:B=2:C=A+B:PRINT C:PRINT C*C", "FOR I=1 TO 2 STEP .5:PRINT I;:NEXT", "FOR I=10 TO 1 STEP -3:PRINT I;:NEXT I",
  "PRINT 1E38*10", "PRINT 1E-38/1E10;-1E-39", "X=1E40", "PRINT 1/0", "PRINT \"A\"+1", "FOO", "NEXT", "RETURN", "GOTO 999",
  "A%=40000", "POKE -1,0", "PRINT LEN(5)", "CONT", "PRINT ST", "PRINT TAB(5);\"X\";TAB(2);\"Y\"", "PRINT SPC(3);\"Z\"",
  "AB=1:ABC=2:PRINT AB:A1=5:PRINT A1", "PRINT -0;0*-1;-(0)", "IF 1=1 THEN PRINT \"T\":PRINT \"T2\"", "IF 1=2 THEN PRINT \"F\":PRINT \"F2\"",
  "?\"HI\"", "P\xcf49152,7:?PEEK(49152)", "PRINT 255/7*7;2/3*3=2", "PRINT 1E10*1E10*1E10", "PRINT 99999999.5;999999999.5;.01;.001",
  "PRINT (2+3)*(4-1)/5", "PRINT -2*-2;--2;+-2", "PRINT 7-2-1;8/2/2", "PRINT 1+2*3>6 AND 2<3",
  "PRINT \"A\"\"B\"", "PRINT 1 2", "PRINT \"Z\";:PRINT 5", "PRINT \"Q\",", "LET Q=4:PRINT Q", "GO TO 999",
 ],
 ["10 FOR I=1 TO 3:FOR J=1 TO 2:PRINT I*J;:NEXT J,I", "20 PRINT", "30 GOSUB 100:PRINT \"BACK\":END", "100 PRINT \"SUB\":RETURN", "RUN",
  "15 IF I>2 THEN PRINT \"BIG\"", "LIST", "LIST 15", "LIST 20-", "LIST -15", "RUN 20",
  "40 PRINT \"NO\"", "30", "LIST",
  "50 STOP", "45 PRINT \"S\"", "RUN", "CONT", "CONT", "PRINT I", "NEW", "LIST", "PRINT FRE(0)",
  "10 REM \"Q:X", "20 DATA 1,\"A:B\",C:PRINT \"D\"", "30 PRINT\"X\";:IFX=0THEN50", "40 PRINT \"NOT\"", "50 END", "LIST", "RUN",
  "10 FOR I=1 TO 2:GOSUB 20:NEXT:END", "20 FOR K=1 TO 2:PRINT I;K;:NEXT:RETURN", "30", "40", "50", "RUN",
  "10 X=X+1:IF X<4 THEN 10", "20 PRINT X", "RUN",
  "10 A$=\"\":FOR I=1 TO 600:A$=A$+\"XYZ\":IF LEN(A$)>240 THEN A$=\"\"", "20 NEXT:PRINT LEN(A$)", "RUN",
  "10 FOR I=1 TO 3", "20 NEXT I", "30 PRINT I", "RUN", "NEXT",
 ],
]


def run_scripts(kernal=None, basic=None):
    import vice_test as vt
    kw = {}
    if kernal:
        kw = dict(kernal=kernal, basic=basic)
    res = []
    for sc in SCRIPTS:
        with vt.Vice(**kw) as v:
            for ln in sc:
                v.type_keys(ln + "\r", run_s=0.8)
                if ln[:1].isdigit():
                    continue
                key = ln[:20]
                for _ in range(20):
                    s = v.screen()
                    at = [i for i, r in enumerate(s) if r.startswith(key)]
                    if at and any(r.strip() == "READY." for r in s[at[-1] + 1:]):
                        break
                    v.resume(0.5)
                s = v.screen()
                at = [i for i, r in enumerate(s) if r.startswith(key)]
                out = []
                for r in (s[at[-1] + 1:] if at else s):
                    if r.strip() == "READY.":
                        break
                    out.append(r.rstrip())
                res.append([ln, out])
    return res


def check():
    """List of (line, want, got) that differ."""
    want = json.load(open(EXPECTED))
    got = run_scripts()
    return [(w[0], w[1], g[1]) for w, g in zip(want, got) if w != g]


def main(argv):
    if argv[1:] == ["record"]:
        stock = os.environ["SYNTH_STOCK_ROMS"]
        res = run_scripts(os.path.join(stock, "kernal-901227-03.bin"),
                          os.path.join(stock, "basic-901226-01.bin"))
        with open(EXPECTED, "w") as f:
            json.dump(res, f, indent=1)
        print("%d lines recorded" % len(res))
        return 0
    bad = check()
    for ln, w, g in bad:
        print("DIFF %r\n  stock %r\n  ours  %r" % (ln, w, g))
    print("%d differences" % len(bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
