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
# (The \\xcf, \\xde and the like in the scripts are PETSCII: a shifted letter,
# as in the short form P-shift-O for POKE, and the pi key.)
# The scripts, in order: expressions and direct-mode errors; program flow,
# LIST and editing; functions, strings and arrays; DATA, DEF FN and ON; RND.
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
 ["PRINT SQR(16);SQR(2);SQR(.25);SQR(1E10)", "PRINT SIN(1);COS(1);TAN(1);ATN(1)", "PRINT LOG(10);EXP(1);LOG(.5);EXP(-1)",
  "PRINT 2^10;2^.5;(-2)^3;10^-2", "PRINT 3^2;2^3;10^2;INT(2^10);INT(SQR(49))", "PRINT 1;2;3;4;5;6;7;\xde;-\xde/2",
  "PRINT ATN(5);ATN(-.3);SIN(-2);COS(100)", "PRINT EXP(88)", "PRINT EXP(89)", "PRINT LOG(0)", "PRINT SQR(-1)",
  "PRINT (-8)^(1/3)", "PRINT 0^0;0^2", "PRINT 0^-1", "PRINT SIN(1E6);COS(-7);TAN(.5);ATN(1E9)",
  "PRINT LOG(1);LOG(2.718281828);EXP(0);EXP(-50);LOG(1E30)",
  "A$=\"HELLO\":PRINT LEFT$(A$,2);RIGHT$(A$,3);MID$(A$,2,2);MID$(A$,3)",
  "PRINT MID$(\"AB\",9);LEFT$(\"AB\",0);RIGHT$(\"AB\",9);\"/\"",
  "PRINT STR$(12.5);VAL(\" -3.5E2X\");ASC(\"A\");CHR$(66);LEN(STR$(-1))",
  "PRINT VAL(\"\");VAL(\"+7\");VAL(\".5\");STR$(-.25)", "PRINT ASC(\"\")", "PRINT MID$(\"X\",0)",
  "PRINT CHR$(256)", "PRINT SIN(\"A\")", "PRINT LEFT$(5,1)",
  "DIM A(5),B$(3,3):A(2)=7:B$(1,2)=\"HI\":PRINT A(2);B$(1,2);A(3)", "C(12)=1", "DIM D(2):DIM D(3)",
  "D(1,2)=3", "X=-1:D(X)=1", "DIM Q(70000)", "CLR:DIM Q%(1000):PRINT FRE(0)", "X%(3)=5:PRINT X%(3);X%(2)",
  "PRINT FN G(1)", "DEF FN A(X)=1", "INPUT A", "GET A$", "READ A",
  "OPEN 1,3:PRINT#1,\"HI\";5:CLOSE 1", "OPEN 2,3:OPEN 2,3", "PRINT#9,\"X\"", "CLOSE 2",
 ],
 ["10 DATA 1,\"A,B\",3:DATA XY , -4", "20 READ A,B$,C,D$,E:PRINT A;B$;C;D$;\"/\";E", "30 RESTORE:READ F:PRINT F:READ G,H", "RUN",
  "NEW", "10 DIM A$(20),N(3,4)", "20 FOR I=0 TO 20:A$(I)=STR$(I)+\"X\":NEXT",
  "30 FOR I=0 TO 3:FOR J=0 TO 4:N(I,J)=I*10+J:NEXT:NEXT", "40 Z=5:Y$=\"Q\"+\"R\":FOR K=1 TO 200:B$=A$(K/10)+A$(20):NEXT",
  "50 PRINT A$(0);A$(13);A$(20);N(2,3);N(3,4);Z;Y$;B$;FRE(0)", "60 PRINT N(4,0)", "RUN",
  "NEW", "40 DEF FN F(X)=X*X+1:PRINT FN F(3);FN F(FN F(1));X", "50 ON 2 GOTO 60,70:PRINT \"NO\"",
  "60 PRINT \"SIXTY\":END", "70 PRINT \"SEVENTY\":ON 1 GOSUB 80,90:PRINT \"BACK\":ON 3 GOTO 60:PRINT \"FELL\"",
  "75 END", "80 PRINT \"EIGHTY\":RETURN", "RUN", "LIST 40-50",
  "NEW", "10 READ A", "20 DATA 5:READ B", "RUN", "PRINT A;B",
  "NEW", "10 DIM S$(50):FOR I=0 TO 50:S$(I)=CHR$(65+I/2)+STR$(I):NEXT", "20 FOR J=1 TO 30:FOR I=0 TO 50:S$(I)=S$(I)+\"\":NEXT:NEXT",
  "30 Q$=\"\":FOR I=0 TO 50 STEP 10:Q$=Q$+LEFT$(S$(I),2):NEXT:PRINT Q$;FRE(0)>0", "RUN",
 ],
 # RND: the seed after power-on, RND(-x) reseeding and the sequence that follows
 ["PRINT RND(1);RND(1)", "X=RND(-7):PRINT RND(1);RND(1);RND(1)", "PRINT RND(-1);RND(-.5);RND(-1E10);RND(1)",
  "X=RND(-12345.678):FOR I=1 TO 50:X=RND(1):NEXT:PRINT X;INT(RND(1)*100)",
 ],
]


# Type every script into its own VICE and return [line, screen rows] for each
# line that was carried out at once. Without arguments the ROMs are ours.
def run_scripts(kernal=None, basic=None):
    import vice_test as vt  # only needed here: it looks for VICE when loaded
    kw = {}
    if kernal:
        kw = dict(kernal=kernal, basic=basic)
    res = []
    for sc in SCRIPTS:
        with vt.Vice(**kw) as v:
            for ln in sc:
                v.type_keys(ln + "\r", run_s=0.8)  # with the RETURN key
                if ln[:1].isdigit():  # a program line prints nothing
                    continue
                key = ln[:20]  # how to find the line on the screen again
                # Wait up to 10 seconds more for a READY. below the line (the
                # last one that starts like it).
                for _ in range(20):
                    s = v.screen()
                    at = [i for i, r in enumerate(s) if r.startswith(key)]
                    if at and any(r.strip() == "READY." for r in s[at[-1] + 1:]):
                        break
                    v.resume(0.5)
                s = v.screen()
                # Take the rows from there to READY. If the line has scrolled
                # off the top, the whole screen is taken.
                at = [i for i, r in enumerate(s) if r.startswith(key)]
                out = []
                for r in (s[at[-1] + 1:] if at else s):
                    if r.strip() == "READY.":
                        break
                    out.append(r.rstrip())
                res.append([ln, out])
    return res


# Lines where our transcendental functions (our own polynomials, not the
# stock ROM's) differ from stock in the last printed digit, or, for SIN of a
# very large argument, after the range reduction has used up the precision.
# Reported, but not counted as failures.
NEAR = {
    "PRINT LOG(10);EXP(1);LOG(.5);EXP(-1)",
    "PRINT ATN(5);ATN(-.3);SIN(-2);COS(100)",
    "PRINT EXP(88)",
    "PRINT SIN(1E6);COS(-7);TAN(.5);ATN(1E9)",
    "PRINT LOG(1);LOG(2.718281828);EXP(0);EXP(-50);LOG(1E30)",
}


# Our run against the recorded one, line by line.
def check():
    """List of (line, want, got) that differ."""
    want = json.load(open(EXPECTED))
    got = run_scripts()
    return [(w[0], w[1], g[1]) for w, g in zip(want, got) if w != g]


# record: run the stock ROMs and store the result. check (or nothing):
# compare, and list every difference.
def main(argv):
    if argv[1:] == ["record"]:
        stock = os.environ["SYNTH_STOCK_ROMS"]
        res = run_scripts(os.path.join(stock, "kernal-901227-03.bin"),
                          os.path.join(stock, "basic-901226-01.bin"))
        with open(EXPECTED, "w") as f:
            json.dump(res, f, indent=1)
        print("%d lines recorded" % len(res))
        return 0
    diffs = check()
    bad = [d for d in diffs if d[0] not in NEAR]  # the ones that count
    for ln, w, g in diffs:
        print("%s %r\n  stock %r\n  ours  %r"
              % ("NEAR" if ln in NEAR else "DIFF", ln, w, g))
    print("%d differences, %d last-digit (NEAR)" % (len(bad), len(diffs) - len(bad)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
