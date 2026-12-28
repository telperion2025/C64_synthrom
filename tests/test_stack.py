"""Stack depth guards for programs that load over the stack page.

TinyBubbles (M0 corpus) loads at $0120 and starts by overwriting the return
address of the KERNAL LOAD that BASIC called: its bytes $01F8/$01F9 replace
it, and game code sits just below, from $01E2. That works on the stock ROMs
because (measured there in VICE) BASIC's main loop runs at SP = $FB after a
cold start, the LOAD statement calls LOAD with SP = $F9 (so $01F8-$01F9 hold
the return address and LOAD itself runs at $F7), and nothing LOAD does while
the file streams in, interrupts included, writes below $01EE. Ours may use
one byte more ($01ED) and no more; these tests hold it there."""

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
# The modules under test are in tools/.
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, HERE)

import asm6502  # noqa: E402
from test_basic_rom import BUILD, Machine  # noqa: E402

LOAD_SP = 0xF7          # SP inside LOAD when BASIC's LOAD statement calls it
DEEPEST = 0x01ED        # the lowest stack byte LOAD may write (stock: $01EE)


# {label: address} of the KERNAL.
def kernal_labels():
    out = {}
    for ln in open(os.path.join(BUILD, "synth-kernal.lbl")):
        a, name = ln.split()
        out[name] = int(a, 16)
    return out


def opcode_table():
    """opcode -> (mnemonic, length) from the assembler's own tables."""
    t = {}
    for op, modes in asm6502.GRID.items():  # instructions with several modes
        for mode, code in modes.items():
            t[code] = (op, 1 + asm6502.operand_size(mode))
    for op, code in asm6502.OPS.items():  # the others: 3 bytes, 2 or 1
        if code not in t:
            t[code] = (op, 3 if op in ("jmp", "jsr") else 2 if op in asm6502.BRANCHES else 1)
    t[0x6C] = ("jmpi", 3)  # JMP ($nnnn), told apart from JMP
    return t


# What instructions do to the flags: C_OUT leave a carry that is not known,
# NZ_KEEP leave Z and N alone. TESTS: for each branch, which flag it looks at
# (0 C, 1 Z, 2 N) and the value for which it is taken.
C_OUT = {"adc", "sbc", "cmp", "cpx", "cpy", "asl", "lsr", "rol", "ror", "plp"}
NZ_KEEP = {"sta", "stx", "sty", "pha", "php", "txs", "nop", "sei", "cli", "clc", "sec",
           "cld", "sed", "clv", "jmp", "jmpi"} | asm6502.BRANCHES
TESTS = {"bcc": (0, 0), "bcs": (0, 1), "bne": (1, 0), "beq": (1, 1), "bpl": (2, 0), "bmi": (2, 1)}


class Depth:
    """Worst-case stack use of the KERNAL code from an address, following
    every branch: bytes pushed below the SP it starts with, and the same with
    an interrupt arriving wherever the I flag is clear. JMP (vector) follows
    the vector's default, given in vectors. Flags are tracked as far as
    branches, CLC/SEC and immediate loads tell them, so a branch the code
    takes always (a table after it) is followed only one way."""

    def __init__(self, mem, vectors, never=()):
        self.mem, self.vectors, self.ops = mem, vectors, opcode_table()
        self.never = set(never)         # code the case at hand cannot reach
        self.memo = {}  # results by (entry, I flag)
        self.irq = None

    # Two bytes, low byte first.
    def word(self, a):
        return self.mem[a] | self.mem[a + 1] << 8

    def routine(self, entry, iflag):
        """(deepest, deepest with an interrupt, I flags on return)."""
        key = (entry, iflag)
        if key in self.memo:
            if self.memo[key] is None:
                raise AssertionError("recursion at $%04X" % entry)
            return self.memo[key]
        # None marks a routine that is being worked on: finding it again means
        # it calls itself.
        self.memo[key] = None
        deep = deep_irq = 0
        outs = set()
        seen = set()
        # The paths still to follow. Each state is: address, bytes pushed so
        # far, I flag, the I flags pushed by PHP, and the known values of C,
        # Z, N.
        todo = [(entry, 0, iflag, (), (None, None, None))]
        while todo:
            st = todo.pop()
            if st in seen:  # been here in the same state
                continue
            seen.add(st)
            pc, d, i, pushed, czn = st
            if pc in self.never:
                continue
            deep = max(deep, d)
            if not i:  # an interrupt could come right here
                deep_irq = max(deep_irq, d + self.irq_depth())
            code = self.mem[pc]
            if code not in self.ops:
                raise AssertionError("unknown opcode $%02X at $%04X (from $%04X)" % (code, pc, entry))
            op, n = self.ops[code]
            nxt = pc + n
            f = self.flags(op, czn, pc)

            def go(at, d=d, i=i, pushed=pushed, f=f):
                todo.append((at, d, i, pushed, f))
            if op == "jsr":
                cd, ci, couts = self.routine(self.word(pc + 1), i)
                deep = max(deep, d + 2 + cd)  # 2: the return address
                deep_irq = max(deep_irq, d + 2 + ci)
                for o in couts:
                    go(nxt, i=o, f=(None, None, None))  # go on with every I flag it can return with
            elif op in ("pha", "php"):
                go(nxt, d=d + 1, pushed=pushed + ((i if op == "php" else None),))
            elif op in ("pla", "plp"):
                if not pushed:             # drops its caller's return: an error exit
                    continue
                go(nxt, d=d - 1, pushed=pushed[:-1],
                   # PLP brings back the I flag that PHP saved
                   i=pushed[-1] if op == "plp" and pushed[-1] is not None else i)
            elif op == "sei":
                go(nxt, i=1)
            elif op == "cli":
                go(nxt, i=0)
            elif op == "rts":
                if d == 0:  # with bytes still on the stack it is not a return
                    outs.add(i)
            elif op in ("rti", "brk"):
                continue
            elif op == "jmp":
                go(self.word(pc + 1))
            elif op == "jmpi":
                v = self.word(pc + 1)
                if v not in self.vectors:
                    raise AssertionError("JMP ($%04X) at $%04X: no default given" % (v, pc))
                go(self.vectors[v])
            elif op in asm6502.BRANCHES:
                off = self.mem[pc + 1]
                to = nxt + off - (256 if off & 0x80 else 0)
                if op not in TESTS:                 # bvc/bvs: V is not tracked
                    go(to)
                    go(nxt)
                    continue
                k, val = TESTS[op]
                # Follow the branch only the ways the flag allows; afterwards
                # the flag is known on both.
                if czn[k] is None or czn[k] == val:
                    go(to, f=czn[:k] + (val,) + czn[k + 1:])
                if czn[k] is None or czn[k] != val:
                    go(nxt, f=czn[:k] + (1 - val,) + czn[k + 1:])
            else:
                go(nxt)
        self.memo[key] = (deep, deep_irq, outs)
        return self.memo[key]

    def flags(self, op, czn, pc):
        """What C, Z and N are known to be after op (None: not known)."""
        c, z, n = czn
        if op == "clc":
            c = 0
        elif op == "sec":
            c = 1
        elif op in C_OUT:
            c = None
        if op in NZ_KEEP:
            return (c, z, n)
        code = self.mem[pc]  # the opcode itself
        imm = self.mem[pc + 1]  # and the byte after it
        if code in (0xA9, 0xA2, 0xA0):         # lda/ldx/ldy #
            return (c, int(imm == 0), imm >> 7)
        if code == 0x29 and not imm & 0x80:    # and # with bit 7 clear
            return (c, None, 0)
        if code == 0x09 and imm & 0x80:        # ora # with bit 7 set
            return (c, 0, 1)
        return (c, None, None)

    def irq_depth(self):
        """An interrupt: the CPU pushes PC and P, then the handler runs
        with I set."""
        if self.irq is None:
            self.irq = 0                    # (no interrupt inside the handler)
            d, _, _ = self.routine(self.word(0xFFFE), 1)
            self.irq = 3 + d
        return self.irq


def test_main_loop_runs_at_stock_depth():
    m = Machine()
    lbl = m.lbl
    m.cpu.pc = m.mem[0xFFFC] | m.mem[0xFFFD] << 8       # cold start again
    for _ in range(400000):
        if m.cpu.pc == lbl["main_def"]:
            break
        m.cpu.step()
        m.cpu.steps += 1
    assert m.cpu.pc == lbl["main_def"], "never reached the main loop"
    assert m.cpu.sp == 0xFB, "main loop at SP=$%02X, stock $FB" % m.cpu.sp


# Type a LOAD and stop where the statement calls $FFD5.
def test_load_statement_calls_load_at_stock_depth():
    m = Machine()
    keys = list('LOAD"X",8\r')
    m.mem[0x0277:0x0277 + len(keys)] = bytes(ord(c) for c in keys)
    m.mem[0xC6] = len(keys)
    for _ in range(400000):
        if m.cpu.pc == 0xFFD5:
            break
        m.cpu.step()
        m.cpu.steps += 1
    assert m.cpu.pc == 0xFFD5, "LOAD never called"
    assert m.cpu.sp == LOAD_SP, "LOAD entered at SP=$%02X, stock $%02X" % (m.cpu.sp, LOAD_SP)


def test_serial_load_loop_stays_above_stock_depth():
    """From the first data byte to LOAD's return, interrupts included."""
    mem = bytearray(65536)
    mem[0xE000:] = open(os.path.join(BUILD, "synth-kernal.bin"), "rb").read()
    k = kernal_labels()
    # LOAD only talks, so no byte is ever held back for a listener: the
    # serial bus commands never flush one (the PHA / JSR iec_flush in
    # iec_atn_cmd, 5 bytes before ac_go, is not reached)
    # (a BRK is not an interrupt that can happen here: it just returns)
    # The vectors a serial LOAD can go through, with their defaults.
    dep = Depth(mem, {0x0314: 0xEA31, 0x0316: 0xFEC1, 0x028F: 0xEB48, 0x0328: 0xF6ED},
                # (with STOP pressed nothing is started any more: $F6F3 is the
                # JSR to CLRCHN)
                never={k["ac_go"] - 5, k["load_stop"], 0xF6F3})
    deep, deep_irq, _ = dep.routine(k["load_byte"], 0)
    worst = max(deep, deep_irq)
    lowest = 0x0100 + LOAD_SP - worst + 1  # the first byte is pushed at SP itself
    assert lowest >= DEEPEST, ("the serial LOAD loop reaches $%04X (%d bytes, %d with an "
                               "interrupt of %d); a program loaded over page 1 needs $%04X or above"
                               % (lowest, deep, deep_irq, dep.irq_depth(), DEEPEST))


def test_serial_commands_stay_above_stock_depth():
    """LISTEN, TALK, SECOND and TKSA called by a loader on the stack (Shamus
    Case II, with SP = $F9): nothing below $01ED is written, as on stock."""
    mem = bytearray(65536)
    mem[0xE000:] = open(os.path.join(BUILD, "synth-kernal.bin"), "rb").read()
    k = kernal_labels()
    dep = Depth(mem, {0x0314: 0xEA31, 0x0316: 0xFEC1, 0x028F: 0xEB48},
                never={k["ac_go"] - 5})         # (no byte held back)
    for entry in (0xFFB1, 0xFFB4, 0xFF93, 0xFF96):  # LISTEN, TALK, SECOND, TKSA
        deep, deep_irq, _ = dep.routine(entry, 0)
        lowest = 0x01F9 - 2 - max(deep, deep_irq) + 1  # 2: the JSR from the loader
        assert lowest >= DEEPEST, "$%04X reaches $%04X (%d bytes, %d with an interrupt)" % (
            entry, lowest, deep, deep_irq)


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
