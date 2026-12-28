"""The ROM's float package (src/basic/fp.asm) run in the 6502 simulator
against the reference model (tools/cbm_float.py), which matches the stock
ROM bit for bit (measured in VICE, see tools/vice_test.py case_fp_*)."""

import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
# The modules under test are in tools/.
sys.path.insert(0, os.path.join(ROOT, "tools"))

from cbm_float import CbmFloat, fout, fin
from sim6502 import CPU

BASIC = os.path.join(ROOT, "build", "synth-basic.bin")
LABELS = os.path.join(ROOT, "build", "synth-basic.lbl")

# Fixed places in RAM: the two operands, the result, the code of a test, and
# the loop that marks its end.
A_AT, B_AT, R_AT = 0xC200, 0xC210, 0xC220
DRIVER, STOP = 0xC000, 0xC0F0


def labels():
    out = {}
    for ln in open(LABELS):
        parts = ln.split()
        if len(parts) >= 2:
            out[parts[1]] = int(parts[0], 16)
    return out


# The BASIC ROM alone, with no KERNAL and no start-up: just enough to call the
# float routines.
class Rom:
    def __init__(self):
        self.lbl = labels()
        self.mem = bytearray(65536)
        b = open(BASIC, "rb").read()
        self.mem[0xA000:0xA000 + len(b)] = b
        self.cpu = CPU(self.mem)

    # Run a piece of machine code to its end. Reaching BASIC's error routine
    # becomes a Python exception with the error number.
    def run(self, code, max_steps=200000):
        code = bytes(code) + bytes([0x4C, STOP & 0xFF, STOP >> 8])  # at the end: jump to STOP
        self.mem[DRIVER:DRIVER + len(code)] = code
        self.mem[STOP:STOP + 3] = bytes([0x4C, STOP & 0xFF, STOP >> 8])  # STOP jumps to itself
        cpu = self.cpu
        cpu.pc = DRIVER
        cpu.sp = 0xFF
        for _ in range(max_steps):
            if cpu.pc == STOP:
                return cpu
            if cpu.pc == self.lbl["basic_error"]:
                raise ArithmeticError("BASIC error %d" % cpu.x)
            cpu.step()
        raise RuntimeError("did not return; PC $%04X" % cpu.pc)

    # The bytes of LDA # / LDX # / LDY # (those that are given) and JSR name.
    def jsr(self, name, a=None, x=None, y=None):
        code = []
        if a is not None:
            code += [0xA9, a]
        if x is not None:
            code += [0xA2, x]
        if y is not None:
            code += [0xA0, y]
        addr = self.lbl[name]
        return code + [0x20, addr & 0xFF, addr >> 8]

    def binop(self, op, a, b):
        """FAC = b; FAC = a <op> FAC; store. Returns the 5 stored bytes."""
        self.mem[A_AT:A_AT + 5] = a
        self.mem[B_AT:B_AT + 5] = b
        code = (self.jsr("fp_ldfac", B_AT & 0xFF, None, B_AT >> 8) +
                self.jsr(op, A_AT & 0xFF, None, A_AT >> 8) +
                self.jsr("fp_stfac", None, R_AT & 0xFF, R_AT >> 8))
        self.run(code)
        return bytes(self.mem[R_AT:R_AT + 5])


# A random packed number: now and then zero, exponents near 1, whole numbers
# or a wide range, and often a last byte that is on the edge of rounding.
def rnd_float(r):
    if r.random() < 0.08:
        return bytes(5)
    e = r.choice([r.randint(0x70, 0x90), r.randint(0x81, 0x98), r.randint(0x50, 0xB0)])
    m = [r.randint(0, 255) for _ in range(4)]
    if r.random() < 0.3:
        m[3] = r.choice([0x7F, 0x80, 0xFF, 0x00, 0x01])
    return bytes([e] + m)


# n pairs of such numbers. In about a third the two are nearly the same size,
# or shifted by the amounts where the ROM's code changes over (whole bytes, 32
# bits), so that additions cancel or drop bits.
def pairs(n, seed):
    r = random.Random(seed)
    out = []
    for _ in range(n):
        a, b = rnd_float(r), rnd_float(r)
        if r.random() < 0.3 and a[0] > 40:   # close magnitudes
            b = bytes([a[0] - r.choice([0, 0, 1, 2, 8, 31, 32, 33]), a[1] ^ r.choice([0, 0x80])]) \
                + a[2:4] + bytes([a[4] ^ r.randint(0, 3)])
        out.append((a, b))
    return out


# Which operation of the model belongs to which routine.
MODEL = {
    "fp_addmem": lambda a, b: a.add(b),
    "fp_submem": lambda a, b: a.sub(b),
    "fp_mulmem": lambda a, b: a.mul(b),
    "fp_divmem": lambda a, b: a.div(b),
}


# One operation on many pairs: the 5 stored bytes have to be the model's.
def check_op(rom, op, n=150, seed=7):
    bad = []
    for a, b in pairs(n, seed):
        if op == "fp_divmem" and b[0] == 0:
            continue  # its own test: test_divide_by_zero_and_overflow
        if op in ("fp_mulmem", "fp_divmem") and a[0] == 0:
            continue       # stock leaves the mantissa bytes; covered below
        want = MODEL[op](CbmFloat.from_bytes(a), CbmFloat.from_bytes(b)).to_bytes()
        got = rom.binop(op, a, b)
        if got != want:
            bad.append("%s %s %s: want %s got %s" % (op, a.hex(), b.hex(), want.hex(), got.hex()))
    assert not bad, "\n".join(bad[:8])


# Load into FAC and store again: nothing changes (for zero only the exponent
# counts).
def test_load_store_round_trip():
    rom = Rom()
    for a, b in pairs(60, 3):
        lbl = rom.lbl
        rom.mem[B_AT:B_AT + 5] = b
        rom.run(rom.jsr("fp_ldfac", B_AT & 0xFF, None, B_AT >> 8) +
                rom.jsr("fp_stfac", None, R_AT & 0xFF, R_AT >> 8))
        want = b if b[0] else bytes([0]) + b[1:]
        assert bytes(rom.mem[R_AT:R_AT + 5]) == CbmFloat.from_bytes(b).to_bytes() or b[0] == 0


def test_add():
    check_op(Rom(), "fp_addmem")


def test_sub():
    check_op(Rom(), "fp_submem")


def test_mul():
    check_op(Rom(), "fp_mulmem")


def test_div():
    check_op(Rom(), "fp_divmem", n=100)


# Results that can be checked by hand: 1+1, 1/3, 3-3.
def test_known_values():
    rom = Rom()
    one = CbmFloat.from_int(1).to_bytes()
    three = CbmFloat.from_int(3).to_bytes()
    assert one == bytes([0x81, 0, 0, 0, 0])
    assert rom.binop("fp_addmem", one, one) == bytes([0x82, 0, 0, 0, 0])
    assert rom.binop("fp_divmem", one, three) == bytes([0x7F, 0x2A, 0xAA, 0xAA, 0xAB])
    assert rom.binop("fp_submem", three, three) == bytes(5)


def test_zero_operand_keeps_mantissa():
    """mem 0 times / over FAC: exponent 0 and sign cleared, the FAC's
    mantissa bytes left (what the stock ROM stores)."""
    rom = Rom()
    b = bytes([0x99, 0xAD, 0x74, 0xC7, 0x80])
    assert rom.binop("fp_mulmem", bytes(5), b) == bytes([0x00, 0x2D, 0x74, 0xC7, 0x80])
    assert rom.binop("fp_divmem", bytes(5), b) == bytes([0x00, 0x2D, 0x74, 0xC7, 0x80])


def test_divide_by_zero_and_overflow():
    rom = Rom()
    one = CbmFloat.from_int(1).to_bytes()
    # 20 is ?DIVISION BY ZERO, 15 is ?OVERFLOW.
    for op, a, b, err in (("fp_divmem", one, bytes(5), 20),
                          ("fp_mulmem", bytes([0xF0, 0, 0, 0, 0]), bytes([0xF0, 0, 0, 0, 0]), 15),
                          ("fp_addmem", bytes([0xFF, 0x7F, 0xFF, 0xFF, 0xFF]), bytes([0xFF, 0x7F, 0xFF, 0xFF, 0xFF]), 15)):
        try:
            rom.binop(op, a, b)
        except ArithmeticError as e:
            assert str(e) == "BASIC error %d" % err, (op, e)
        else:
            raise AssertionError("%s: no error" % op)


# Compare gives 1, 0 or $FF (-1) in A.
def test_compare():
    rom = Rom()
    r = random.Random(11)
    vals = [rnd_float(r) for _ in range(40)] + [bytes(5), CbmFloat.from_int(-1).to_bytes()]
    for a in vals:
        for b in vals[:12]:
            rom.mem[A_AT:A_AT + 5] = a
            rom.mem[B_AT:B_AT + 5] = b
            cpu = rom.run(rom.jsr("fp_ldfac", B_AT & 0xFF, None, B_AT >> 8) +
                          rom.jsr("fp_cmpmem", A_AT & 0xFF, None, A_AT >> 8))
            want = CbmFloat.from_bytes(b).cmp(CbmFloat.from_bytes(a)) & 0xFF
            assert cpu.a == want, "cmp FAC %s mem %s: want %02x got %02x" % (b.hex(), a.hex(), want, cpu.a)


# A 16-bit integer with its sign, high byte in A and low byte in Y.
def test_from_int16():
    rom = Rom()
    for n in (0, 1, -1, 2, 255, 256, 1000, -1000, 32767, -32768, 12345):
        u = n & 0xFFFF  # two's complement
        rom.run(rom.jsr("fp_from_ay", u >> 8, None, u & 0xFF) +
                rom.jsr("fp_stfac", None, R_AT & 0xFF, R_AT >> 8))
        assert bytes(rom.mem[R_AT:R_AT + 5]) == CbmFloat.from_int(n).to_bytes(), n


# FIN reads its text through CHRGET, which lives in zero page; copy it there
# from the ROM, as the start-up code does.
def install_chrget(rom):
    with open(os.path.join(ROOT, "build/synth-kernal.bin"), "rb") as f:
        rom.mem[0x73:0x73 + 24] = f.read()[0x3A2:0x3A2 + 24]    # ($E3A2)


# (Entry 0 is the call before the first byte, when X holds nothing yet.)
def fac_from(rom, b):
    rom.mem[B_AT:B_AT + 5] = b
    return rom.jsr("fp_ldfac", B_AT & 0xFF, None, B_AT >> 8)


# The text FOUT makes at $0100, up to the 0 byte.
def fout_rom(rom, b):
    rom.run(fac_from(rom, b) + rom.jsr("fp_fout"))
    out = bytes(rom.mem[0x0100:0x0120])
    return out[:out.index(0)].decode("latin1")


def test_fout():
    rom = Rom()
    r = random.Random(5)
    vals = [rnd_float(r) for _ in range(60)]
    # The limits where the way of printing changes, each with the numbers one
    # unit of the last place to either side.
    for x in (1e8, 99999999.9, 999999999.5, 1e9, 0.01, 0.001, 0.1, 1.0, 10.0, 100.0, 1 / 3.0,
              2 / 3.0, 123456789.0, 1e-6, 1.7e38, -32768.0, 0.5):
        b = CbmFloat.from_float(x).to_bytes()
        m = int.from_bytes(b[1:], "big")
        for d in (-1, 0, 1):
            vals.append(bytes([b[0]]) + ((m + d) & 0xFFFFFFFF).to_bytes(4, "big"))
    for b in vals:
        want = fout(CbmFloat.from_bytes(b))
        got = fout_rom(rom, b)
        assert got == want, "%s: want %r got %r" % (b.hex(), want, got)
    assert fout_rom(rom, CbmFloat.from_int(1).to_bytes()) == " 1"
    assert fout_rom(rom, CbmFloat.from_float(0.001).to_bytes()) == " 1E-03"
    assert fout_rom(rom, CbmFloat.from_int(10 ** 9).to_bytes()) == " 1E+09"
    assert fout_rom(rom, CbmFloat.from_float(-0.25).to_bytes()) == "-.25"


def test_fin():
    rom = Rom()
    install_chrget(rom)
    # Numbers in every form: long, small, with spaces, with a sign, with two
    # points or an E and no exponent.
    texts = ["0", "1", ".5", "123", "1E3", "1.5E-3", "99999999", "999999999", "9999999999",
             "3.14159265358979", ".1", ".3", "1E38", "1.7E38", "1E-38", "2.9E-39", "1E-40",
             "65535", "1 2 3", "-5", "-.5E-2", "1.2.3", "12E-2", "0001", "1E", "49322.308209"]
    r = random.Random(9)
    for _ in range(30):
        texts.append("%d.%dE%s%d" % (r.randint(0, 999), r.randint(0, 9999), r.choice(["", "-", "+"]), r.randint(0, 30)))
    for t in texts:
        # the text, as in the input buffer
        rom.mem[0x0200:0x0200 + len(t) + 1] = t.encode("latin1") + b"\0"
        rom.mem[0x7A] = 0x00  # TXTPTR at $0200
        rom.mem[0x7B] = 0x02
        rom.run(rom.jsr("fp_fin") + rom.jsr("fp_stfac", None, R_AT & 0xFF, R_AT >> 8))
        val, used = fin(t)
        got = bytes(rom.mem[R_AT:R_AT + 5])
        assert got == val.to_bytes(), "%r: want %s got %s" % (t, val.to_bytes().hex(), got.hex())
        # and it stops at the same character
        assert rom.mem[0x7A] == used, "%r: TXTPTR at %d, want %d" % (t, rom.mem[0x7A], used)


# INT goes to the next lower whole number, also for negative ones. QINT leaves
# it as an integer in $62-$65.
def test_int_and_qint():
    rom = Rom()
    r = random.Random(4)
    vals = [CbmFloat.from_float(x).to_bytes() for x in (0.5, -0.5, 1.0, -1.0, 735.0, -1000.0, -1013.87, 86.435, 1e9, -2.5e-17)]
    vals += [rnd_float(r) for _ in range(40)]
    for b in vals:
        if b[0] >= 0xA0:  # too big for a 32-bit integer
            continue
        x = CbmFloat.from_bytes(b)
        import math
        want = math.floor(x.to_float())
        rom.run(fac_from(rom, b) + rom.jsr("fp_qint"))
        got = int.from_bytes(bytes(rom.mem[0x62:0x66]), "big", signed=True)
        assert got == want, "QINT %s: want %d got %d" % (b.hex(), want, got)
        rom.run(fac_from(rom, b) + rom.jsr("fp_int") + rom.jsr("fp_stfac", None, R_AT & 0xFF, R_AT >> 8))
        assert bytes(rom.mem[R_AT:R_AT + 5]) == CbmFloat.from_int(want).to_bytes(), "INT %s" % b.hex()


def test_chained():
    """Results left in FAC (rounding byte and all) feed the next operation."""
    rom = Rom()
    ops = {"fp_addmem": lambda m, f: m.add(f), "fp_submem": lambda m, f: m.sub(f),
           "fp_mulmem": lambda m, f: m.mul(f), "fp_divmem": lambda m, f: m.div(f)}
    r = random.Random(12)
    C_AT = 0xC230
    for _ in range(60):
        a, b, c = (bytes([r.randint(0x78, 0x88)] + [r.randint(0, 255) for _ in range(4)]) for _ in range(3))
        first, second = r.choice(["fp_mulmem", "fp_divmem"]), r.choice(sorted(ops))
        rom.mem[A_AT:A_AT + 5] = a
        rom.mem[C_AT:C_AT + 5] = c
        rom.run(fac_from(rom, b) + rom.jsr(first, A_AT & 0xFF, None, A_AT >> 8) +
                rom.jsr(second, C_AT & 0xFF, None, C_AT >> 8) +
                rom.jsr("fp_stfac", None, R_AT & 0xFF, R_AT >> 8))
        x = ops[first](CbmFloat.from_bytes(a), CbmFloat.from_bytes(b))
        want = ops[second](CbmFloat.from_bytes(c), x).to_bytes()
        assert bytes(rom.mem[R_AT:R_AT + 5]) == want, (first, second, a.hex(), b.hex(), c.hex())


def test_multiply_zero_bytes():
    """Each further zero byte in a row of the accumulator's mantissa costs
    the product one more place (measured on the stock ROM)."""
    rom = Rom()
    # 1E9 times three numbers with one or more zero bytes in their mantissa.
    e9 = bytes([0x9E, 0x6E, 0x6B, 0x28, 0x00])
    for fac, want in (("8000000003", "9d6e6b2803"), ("8000000300", "9d6e6b2d97"),
                      ("8001000003", "9d7047fe53")):
        assert rom.binop("fp_mulmem", e9, bytes.fromhex(fac)).hex() == want, fac


# Run every function here whose name starts with test_, in the order of the
# names, and count the failures. The exit code is 1 when one failed, which
# stops make.
if __name__ == "__main__":
    tests = [(k, v) for k, v in sorted(globals().items()) if k.startswith("test_")]
    failed = 0
    for name, fn in tests:
        try:
            fn()
            print("ok   %s" % name)
        except Exception as e:
            failed += 1
            print("FAIL %s: %s" % (name, e))
    print("%d/%d passed" % (len(tests) - failed, len(tests)))
    sys.exit(1 if failed else 0)
