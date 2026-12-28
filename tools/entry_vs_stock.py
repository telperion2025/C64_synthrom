#!/usr/bin/env python3
"""BASIC ROM entry points that compiled programs call directly, our ROM
against the stock ROM (a local black-box oracle, never committed).

Each probe sets up registers and memory, JSRs the entry at its stock
address and records A, X, Y, the flags, zero page and the screen. The
same probe runs on both ROMs in VICE; the bytes the probe names must agree.

    python3 tools/entry_vs_stock.py check        (needs SYNTH_ORACLE_ROMS)
    python3 tools/entry_vs_stock.py show NAME..  (print stock and ours)

tools/vice_test.py runs the check as case_entry_vs_stock."""

import os
import struct
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import asm6502  # noqa: E402
from cbm_float import CbmFloat  # noqa: E402

# Where the probes leave their results in the C64's memory. Each has a slot of
# $160 bytes: 0-3 A X Y P, 4-$103 zero page, $104 the top screen row, $12C
# $0100-$010F, $13C $0340-$0347, $144 $0200-$020F.
RES = 0x6000        # per probe: A X Y P, then zero page, then 40 screen bytes
SLOT = 0x160
BASE = 0x5000       # zero page as the ROM left it before the probes


# A number as the operand of a .byte line (packed, 5 bytes).
def fbytes(x):
    return ",".join("$%02X" % b for b in CbmFloat.from_float(x).to_bytes())


# A probe: (name, setup, entry, compare). setup runs before the JSR (after
# zero page is put back to the baseline); compare lists what must agree:
# "A" "X" "Y" "C" "Z" "N", zero page ranges (lo, hi), "screen".
FAC = "FAC"         # $61-$65 and the sign bit of $66 (its other bits are scratch)
ARG = "ARG"
NEAR = "FAC~"       # FAC's value to within 1e-7 (the math functions are our own
                    # series: they need not round the last bits as stock does)


# A FAC value that counts as equal when it is close enough.
class Near:
    def __init__(self, v):
        self.v = v

    def __eq__(self, other):
        return abs(self.v - other.v) <= 1e-7 * max(abs(self.v), abs(other.v), 1e-30)

    def __ne__(self, other):
        return not self == other

    def __str__(self):
        return "FAC~%.9g" % self.v

    __repr__ = __str__


# Code that loads the float at label `at` into FAC ($BBA2 is MOVFM, itself one
# of the entries tested).
def num(x, at="n1"):
    return "    lda #<%s\n    ldy #>%s\n    jsr $BBA2\n" % (at, at)


# All probes, made below. In the text of a probe n1, n2, msg and tis are
# labels of its own data; build() gives them a prefix, so that hundreds of
# probes fit in one program.
PROBES = []


def probe(name, setup, entry, compare, data=""):
    PROBES.append((name, setup, entry, compare, data))


# Numbers that try zero, both signs, fractions, the integer limits, and very
# large and small ones.
VALUES = [0, 1, -1, 0.5, 3.75, -3.75, 255, 256, 32767, -32768, 65535, 1e9, -1e-3, 1e38, 123.456]
for i, x in enumerate(VALUES):
    d = "n1: .byte %s\n" % fbytes(x)
    probe("MOVFM %g" % x, "    lda #<n1\n    ldy #>n1\n", 0xBBA2, ["A", "Z", "N", FAC], d)
    for y in (-x / 2, x / 3 + 1):       # $6F: ARG's sign xor FAC's (compiled adds read it)
        probe("CONUPK %g, %g" % (x, y), num(x) + "    lda #<n2\n    ldy #>n2\n", 0xBA8C,
              ["A", "Z", "N", ARG, FAC, (0x6F, 0x6F)], d + "n2: .byte %s\n" % fbytes(y))
    # $0340 is the target of the store
    probe("MOVMF $BBD4 %g" % x, num(x) + "    ldx #$40\n    ldy #$03\n", 0xBBD4,
          ["m340", FAC], d)
    probe("FACMEM $BBD7 %g" % x, num(x) + "    ldx #$40\n    ldy #$03\n", 0xBBD7, ["m340", FAC], d)
    probe("MOVFA %g" % x, num(1) + "    lda #<n1\n    ldy #>n1\n    jsr $BA8C\n", 0xBBFC, ["A", "Z", FAC, ARG],
          d.replace("n1:", "n1:") + "")
    probe("SIGN %g" % x, num(x) + "    clc\n", 0xBC2B, ["A", "Z", "N", "C"], d)
    # the carry going in must not change the answer
    probe("SIGN sec %g" % x, num(x) + "    sec\n", 0xBC2B, ["A", "C"], d)
    probe("ABS %g" % x, num(x), 0xBC58, [FAC], d)
    probe("FACMUL %g" % x, num(x) + "    lda #<n2\n    ldy #>n2\n    jsr $BA8C\n", 0xBA30, [FAC],
          # left out where the product would overflow
          d + "n2: .byte %s\n" % fbytes(-2.5)) if x and abs(x) < 1e30 else None
    probe("MEMDIV %g" % x, num(x) + "    lda #<n2\n    ldy #>n2\n", 0xBB0F, [FAC],
          # left out where the quotient would
          d + "n2: .byte %s\n" % fbytes(-2.5)) if x and abs(x) > 1e-30 else None
    probe("ARGDIV %g" % x, num(x) + "    lda #<n2\n    ldy #>n2\n    jsr $BA8C\n", 0xBB14, [FAC],
          d + "n2: .byte %s\n" % fbytes(-2.5)) if x else None
    probe("FCOMP %g" % x, num(x) + "    lda #<n2\n    ldy #>n2\n", 0xBC5B, ["A", "Z", "N", "C", FAC],
          d + "n2: .byte %s\n" % fbytes(3.75))
    probe("INT %g" % x, num(x), 0xBCCC, [FAC], d)
    # $C0 in $70: the rounding byte with its top bit set
    probe("ROUND %g" % x, num(x) + "    lda #$C0\n    sta $70\n", 0xBC1B, [FAC], d)
    probe("FADD %g" % x, num(x) + "    lda #<n2\n    ldy #>n2\n", 0xB867, [FAC], d + "n2: .byte %s\n" % fbytes(1.5))
    if -32768 <= x <= 32767:  # only what fits a signed 16-bit integer
        probe("FACINT %g" % x, num(x), 0xB1AA, ["A", "Y", "C", "Z", "N", (0x64, 0x65)], d)
    if 0 <= x <= 65535:  # only what is a valid address
        probe("GETADR %g" % x, num(x), 0xB7F7, ["A", "Y", "C", "Z", "N", (0x14, 0x15)], d)
    if abs(x) < 2 ** 31:
        probe("QINT %g" % x, num(x), 0xBC9B, [(0x61, 0x65)], d)
    # Y: where in the buffer at $00FF the text starts
    probe("FOUT $BDDF Y=1 %g" % x, num(x) + "    ldy #1\n", 0xBDDF, ["A", "Y", "buf"], d)
    probe("FOUT $BDDF Y=0 %g" % x, num(x) + "    ldy #0\n", 0xBDDF, ["A", "Y", "buf"], d)

# Integer to float: A is the high byte and Y the low one.
for a, y in ((0, 0), (0, 5), (0, 255), (1, 0), (0x7F, 0xFF), (0x80, 0), (0xFF, 0xFF)):
    probe("GIVAYF %02X%02X" % (a, y), "    lda #$%02X\n    ldy #$%02X\n" % (a, y), 0xB391, [FAC, (0x0D, 0x0D)])
    probe("GIVAYF+4 %02X%02X" % (a, y), "    lda #$%02X\n    ldy #$%02X\n" % (a, y), 0xB395, [FAC])
for y in (0, 1, 127, 128, 255):
    probe("SNGFLT %d" % y, "    ldy #%d\n" % y, 0xB3A2, [FAC, (0x0D, 0x0D)])
# The logical operators work on 16-bit integers taken from FAC and ARG.
for a, b in ((5, 3), (-1, 255), (12, -4), (0, 0), (-1, -1), (32767, -32768)):
    d = "n1: .byte %s\nn2: .byte %s\n" % (fbytes(a), fbytes(b))
    probe("AND %d %d" % (a, b), num(a) + "    lda #<n2\n    ldy #>n2\n    jsr $BA8C\n", 0xAFE9, [FAC], d)
    probe("OR %d %d" % (a, b), num(a) + "    lda #<n2\n    ldy #>n2\n    jsr $BA8C\n", 0xAFE6, [FAC], d)


# printing: the screen's top row after a clear screen
TXT = 'msg: .text "HELLO"\n'
for x in (0, 3, 5):
    probe("PRINTSTRS X=%d" % x, "    jsr $E544\n    lda #<msg\n    sta $22\n    lda #>msg\n    sta $23\n"
          "    ldx #%d\n" % x, 0xAB25, ["screen", "Y"], TXT)
probe("CRSRRIGHT screen", "    jsr $E544\n    lda #0\n    sta $13\n", 0xAB3B, ["screen", (0xD3, 0xD3)])
# $13 not 0: output goes to a file, so a space is printed and no cursor right
probe("CRSRRIGHT file", "    jsr $E544\n    lda #1\n    sta $13\n", 0xAB3B, ["screen", (0xD3, 0xD3)])
# TI: set the clock with interrupts off, read it through the entry
for ent in (0xAF87,):
    probe("TI $%04X" % ent, "    sei\n    lda #$56\n    ldx #$34\n    ldy #$12\n    jsr $FFDB\n    lda #$9A\n    sta $70\n",
          ent, ["A", "X", "Y", (0x62, 0x65)])
probe("TI copy+get", "    sei\n    lda #$56\n    ldx #$34\n    ldy #$12\n    jsr $FFDB\n    jsr $FFDE\n"
      "    sec\n    jsr $AF87\n", 0xAF7E, [FAC])
probe("TI$ write", "    sei\n    lda #<tis\n    sta $22\n    lda #>tis\n    sta $23\n", "n2", ["X", "Y"],
      'tis: .text "012345"\nn2: jsr $A9E7\n    jmp $FFDE\n')

# the entries pinned for MOSpeed's runtime: arithmetic with ARG or memory,
# the math functions (FAC = f(FAC)), VAL of a string, ?EXTRA IGNORED, TI
for x in (0, 1, -1, 0.5, 3.75, -3.75, 255, 1e9, -1e-3, 123.456):
    d = "n1: .byte %s\nn2: .byte %s\n" % (fbytes(x), fbytes(-2.5))
    ld2 = "    lda #<n2\n    ldy #>n2\n"
    probe("MEMMUL %g" % x, num(x) + ld2, 0xBA28, [FAC], d) if abs(x) < 1e30 else None
    probe("MEMSUB %g" % x, num(x) + ld2, 0xB850, [FAC], d)
    probe("FACSUB %g" % x, num(x) + ld2 + "    jsr $BA8C\n", 0xB853, [FAC], d)
    probe("ARGADD %g" % x, num(x) + ld2 + "    jsr $BA8C\n", 0xB86A, [FAC], d)
    probe("FACARG %g" % x, num(x) + "    lda #$C0\n    sta $70\n", 0xBC0C, [FAC, ARG], d)
    probe("SGN %g" % x, num(x), 0xBC39, [FAC], d)
    if abs(x) < 32768:
        probe("NOT %g" % x, num(x), 0xAED4, [FAC], d)
    if x > 0:
        probe("LOG %g" % x, num(x), 0xB9EA, [NEAR], d)
    if x >= 0:
        probe("SQR %g" % x, num(x), 0xBF71, [NEAR], d)
    if x < 80:
        probe("EXP %g" % x, num(x), 0xBFED, [NEAR], d)
    for ent, nm in ((0xE264, "COS"), (0xE26B, "SIN"), (0xE2B4, "TAN"), (0xE30E, "ATN")):
        if abs(x) < 1000 or nm == "ATN":        # (no digits left after reduction)
            probe("%s %g" % (nm, x), num(x), ent, [NEAR], d)
for b, e in ((2, 10), (2, 0.5), (10, -2), (3.75, 3), (0, 2), (5, 0), (-2, 3)):
    probe("POW %g^%g" % (b, e), num(e, "n2") + "    lda #<n1\n    ldy #>n1\n    jsr $BA8C\n",
          0xBF7B, [NEAR], "n1: .byte %s\nn2: .byte %s\n" % (fbytes(b), fbytes(e)))
for t in ("123", "-4.5E3", " 12 ", "1E", "ABC", "3.25X"):
    probe("VALS %s" % t, "    lda #<msg\n    sta $22\n    lda #>msg\n    sta $23\n    lda #%d\n" % len(t),
          0xB7B5, [FAC], 'msg: .text "%s"\n' % t)
probe("ERREI", "    jsr $E544\n", 0xACF4, ["screen"])
# INLIN from the keyboard: the keys are in the keyboard buffer
for keys in ("HI", "A,B 7", "123456789"):
    setup = "    jsr $E544\n    lda #$FF\n" + "".join("    sta $%04X\n" % (0x200 + j) for j in range(16))
    # One store for each key, then the count.
    for j, ch in enumerate(keys + "\r"):
        setup += "    lda #$%02X\n    sta $%04X\n" % (ord(ch), 0x277 + j)
    setup += "    lda #%d\n    sta $C6\n" % (len(keys) + 1)
    probe("INLIN %r" % keys, setup, 0xA560, ["X", "Y", "inbuf", "screen", (0xD3, 0xD3), (0xD6, 0xD6)])
probe("GETTI", "    sei\n    lda #$56\n    ldx #$34\n    ldy #$12\n    jsr $FFDB\n    jsr $AF84\n"
      "    ldy #0\n    sty $5E\n    dey\n    sty $71\n    ldy #6\n    sty $5D\n    ldy #$24\n",
      0xBE68, [(0xFF, 0xFF), "p1"])
probe("TI2FAC", "    sei\n    lda #$56\n    ldx #$34\n    ldy #$12\n    jsr $FFDB\n    lda #$9A\n    sta $70\n",
      0xAF84, ["A", "X", "Y", (0x62, 0x65)])


# Turn a list of probes into one program at $2000 and assemble it with the
# house assembler. It saves zero page once, then for each probe: put zero page
# back, fill ARG with a known pattern, run the set-up, JSR the entry, and copy
# registers, flags and memory to the slot. At the end it writes $AA to $C100,
# which is what wait_stub() waits for.
def build(probes):
    src = [".zp on", ".org $2000",  # $00 and $01 (the processor port) are left alone
           "    ldx #2", "base: lda $00,x", "    sta $%04X,x" % BASE, "    inx", "    bne base"]
    data = []
    for i, (name, setup, entry, compare, d) in enumerate(probes):
        p = "p%d_" % i
        src.append("    jsr restore")
        src.append("    ldx #5")              # ARG (compiled code keeps its own
        src.append(p + "ag: txa")             # values there) to a known pattern
        src.append("    eor #$A5")
        src.append("    sta $69,x")
        src.append("    dex")
        src.append("    bpl %sag" % p)
        # The probe's own labels get its number in front.
        src.append(setup.replace("n1", p + "n1").replace("n2", p + "n2").replace("tis", p + "tis")
                   .replace("msg", p + "msg"))
        src.append("    jsr %s" % (p + entry if isinstance(entry, str) else "$%04X" % entry))
        src.append("    php")  # the flags first: the stores below would change them
        src.append("    sta $%04X" % (RES + i * SLOT))
        src.append("    stx $%04X" % (RES + i * SLOT + 1))
        src.append("    sty $%04X" % (RES + i * SLOT + 2))
        src.append("    pla")  # pulled again as a byte
        src.append("    sta $%04X" % (RES + i * SLOT + 3))
        src.append("    ldx #0")
        src.append(p + "zp: lda $00,x")
        src.append("    sta $%04X,x" % (RES + i * SLOT + 4))
        src.append("    inx")
        src.append("    bne %szp" % p)
        src.append("    ldx #39")
        src.append(p + "sc: lda $0400,x")
        src.append("    sta $%04X,x" % (RES + i * SLOT + 0x104))
        src.append("    dex")
        src.append("    bpl %ssc" % p)
        src.append("    ldx #15")
        src.append(p + "bf: lda $0100,x")
        src.append("    sta $%04X,x" % (RES + i * SLOT + 0x12C))
        src.append("    dex")
        src.append("    bpl %sbf" % p)
        src.append("    ldx #7")
        src.append(p + "m3: lda $0340,x")
        src.append("    sta $%04X,x" % (RES + i * SLOT + 0x13C))
        src.append("    dex")
        src.append("    bpl %sm3" % p)
        src.append("    ldx #15")
        src.append(p + "ib: lda $0200,x")
        src.append("    sta $%04X,x" % (RES + i * SLOT + 0x144))
        src.append("    dex")
        src.append("    bpl %sib" % p)
        for ln in d.splitlines():  # the probe's data goes behind the code
            data.append(ln.replace("n1:", p + "n1:").replace("n2:", p + "n2:").replace("tis", p + "tis")
                        .replace("msg", p + "msg"))
        data.append(p + "out: .byte 0,0,0,0,0")  # (room for a result)
    src += ["    lda #$AA", "    sta $C100", "done: jmp done",  # the finished mark
            # Zero page back to what it was, with interrupts on again (some
            # probes turn them off).
            "restore: cli", "    ldx #2", "rs: lda $%04X,x" % BASE, "    sta $00,x", "    inx", "    bne rs",
            "    rts"]
    src += data
    with tempfile.NamedTemporaryFile("w", suffix=".asm", delete=False) as f:
        f.write("\n".join(src) + "\n")
        path = f.name
    img = asm6502.assemble(path)
    os.unlink(path)
    return img


# Run the probes on the machine `vice` and return {name: result slot}. Forty
# at a time fit between $2000 and the results.
def run(vice, probes):
    import vice_test as vt
    out = {}
    for k in range(0, len(probes), 40):
        chunk = probes[k:k + 40]
        img = build(chunk)
        code = bytes(img)
        path = os.path.join(vt.BUILD, "evs-%d.bin" % vice.port)
        with open(path, "wb") as f:
            f.write(code)
        vice.cmd('bload "%s" 0 2000' % path, quiet_s=0.5)  # load it without the KERNAL's help
        vice.poke(0xC100, [0])
        vice.cmd("g 2000", quiet_s=0.2)
        vt.wait_stub(vice, 90)
        raw = vice.mem(RES, RES + len(chunk) * SLOT - 1)
        for i, pr in enumerate(chunk):
            out[pr[0]] = raw[i * SLOT:(i + 1) * SLOT]
    return out


# (Stock results are only kept in build/, which git ignores.)
def run_cached(stock, probes):
    """The stock results depend only on the probe; keep them in build/."""
    import hashlib
    import json
    import vice_test as vt
    cache = os.path.join(vt.BUILD, "evs-stock.json")
    try:
        got = json.load(open(cache))
    except (OSError, ValueError):
        got = {}
    # the whole probe is the key: a changed one runs again
    key = lambda p: hashlib.sha1(repr(p).encode()).hexdigest()
    todo = [p for p in probes if key(p) not in got]
    if todo:
        with vt.Vice(kernal=os.path.join(stock, "kernal-901227-03.bin"),
                     basic=os.path.join(stock, "basic-901226-01.bin")) as v:
            for name, raw in run(v, todo).items():
                got[key(next(p for p in todo if p[0] == name))] = raw.hex()
        json.dump(got, open(cache, "w"))
    return {p[0]: bytes.fromhex(got[key(p)]) for p in probes}


KEEP = ["ARGZ", (0x22, 0x23)]     # what compiled code expects an entry to keep


# Take one thing out of a result slot, as text that can be compared and
# printed. `what` is one of the names in a probe's compare list, or a zero
# page range.
def pick(r, what):
    a, x, y, p = r[0], r[1], r[2], r[3]
    zp = r[4:0x104]
    if what == "A":
        return "A=%02X" % a
    if what == "X":
        return "X=%02X" % x
    if what == "Y":
        return "Y=%02X" % y
    if what in ("C", "Z", "N"):
        bit = {"C": 1, "Z": 2, "N": 0x80}[what]  # bits of the status byte
        return "%s=%d" % (what, 1 if p & bit else 0)
    if what == "screen":
        return "scr=" + r[0x104:0x12C].hex()
    if what == "ARGZ":
        return "ARG=" + zp[0x69:0x6F].hex()
    if what == NEAR:
        # Pack FAC again: the sign from $66 goes over the leading 1.
        b = bytes([zp[0x61], (zp[0x62] & 0x7F) | (zp[0x66] & 0x80)]) + zp[0x63:0x66]
        return Near(CbmFloat.from_bytes(b).to_float())
    if what in ("FAC", "ARG"):
        at = 0x61 if what == "FAC" else 0x69
        return "%s=%s/%d" % (what, zp[at:at + 5].hex(), zp[at + 5] >> 7)
    if what == "buf":
        # only the sign bit of the sixth byte counts
        return "buf=" + r[0x12C:0x13C].split(b"\0")[0].decode("latin1")
    if what == "p1":                    # (TI$ digits end at $0105)
        return "p1=" + r[0x12C:0x132].hex()       # $0100-$0105
    if what == "inbuf":
        return "inbuf=" + r[0x144:0x154].split(b"\0")[0].hex()
    if what == "m340":
        return "m340=" + r[0x13C:0x144].hex()
    lo, hi = what
    return "$%02X=%s" % (lo, zp[lo:hi + 1].hex())


def check(stock, names=(), show=False, out=print):
    """Run the probes on our ROM (and, uncached, on the stock ROM); return
    the number that disagree."""
    import vice_test as vt
    probes = [p for p in PROBES if not names or any(p[0].startswith(n) for n in names)]
    s = run_cached(stock, probes)
    with vt.Vice() as v:
        o = run(v, probes)
    bad = 0
    for p in probes:
        ws = [pick(s[p[0]], w) for w in p[3]]
        wo = [pick(o[p[0]], w) for w in p[3]]
        if os.environ.get("EVS_KEEP"):  # EVS_KEEP=1: also check what entries should leave alone
            ws += [pick(s[p[0]], w) for w in KEEP]
            wo += [pick(o[p[0]], w) for w in KEEP]
        if ws != wo or show:
            bad += ws != wo
            out("%s %-24s stock %s" % ("ok  " if ws == wo else "DIFF", p[0], " ".join(map(str, ws))))
            if ws != wo:
                out("     %-24s ours  %s" % ("", " ".join(map(str, wo))))
    out("%d/%d probes agree" % (len(probes) - bad, len(probes)))
    return bad


# stock NAME.. prints only the stock results; show prints both sides; check
# only the differences.
def main():
    stock = os.environ.get("SYNTH_ORACLE_ROMS")
    names = sys.argv[2:]
    if sys.argv[1] == "stock":
        probes = [p for p in PROBES if not names or any(p[0].startswith(n) for n in names)]
        s = run_cached(stock, probes)
        for p in probes:
            print("%-24s %s" % (p[0], " ".join(pick(s[p[0]], w) for w in p[3])))
        return 0
    return 1 if check(stock, names, show=sys.argv[1] == "show") else 0


if __name__ == "__main__":
    sys.exit(main())
