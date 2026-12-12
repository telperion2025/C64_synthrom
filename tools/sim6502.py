"""Minimal 6502 simulator for smoke-booting the synthetic ROMs in make test.

Loads synth-kernal.bin at $E000 and synth-basic.bin at $A000 into a 64K RAM
machine, runs from the reset vector, and exposes the screen. Not cycle-exact;
catches control-flow/encoding bugs the Python models can't. Subset of opcodes
used by src/.
"""


OP_MODES = {
    0xA9: "imm", 0xA5: "zp", 0xB5: "zpx", 0xAD: "abs", 0xBD: "abx", 0xB9: "aby", 0xA1: "izx", 0xB1: "izy",
    0xA2: "imm", 0xA6: "zp", 0xB6: "zpy", 0xAE: "abs", 0xBE: "aby",
    0xA0: "imm", 0xA4: "zp", 0xB4: "zpx", 0xAC: "abs", 0xBC: "abx",
    0x85: "zp", 0x95: "zpx", 0x8D: "abs", 0x9D: "abx", 0x99: "aby", 0x81: "izx", 0x91: "izy",
    0x86: "zp", 0x96: "zpy", 0x8E: "abs",
    0x84: "zp", 0x94: "zpx", 0x8C: "abs",
    0x29: "imm", 0x25: "zp", 0x35: "zpx", 0x2D: "abs", 0x3D: "abx", 0x39: "aby", 0x21: "izx", 0x31: "izy",
    0x09: "imm", 0x05: "zp", 0x15: "zpx", 0x0D: "abs", 0x1D: "abx", 0x19: "aby", 0x01: "izx", 0x11: "izy",
    0x49: "imm", 0x45: "zp", 0x55: "zpx", 0x4D: "abs", 0x5D: "abx", 0x59: "aby", 0x41: "izx", 0x51: "izy",
    0x24: "zp", 0x2C: "abs",
    0x69: "imm", 0x65: "zp", 0x75: "zpx", 0x6D: "abs", 0x7D: "abx", 0x79: "aby", 0x61: "izx", 0x71: "izy",
    0xE9: "imm", 0xE5: "zp", 0xF5: "zpx", 0xED: "abs", 0xFD: "abx", 0xF9: "aby", 0xE1: "izx", 0xF1: "izy",
    0xC9: "imm", 0xC5: "zp", 0xD5: "zpx", 0xCD: "abs", 0xDD: "abx", 0xD9: "aby", 0xC1: "izx", 0xD1: "izy",
    0xE0: "imm", 0xE4: "zp", 0xEC: "abs",
    0xC0: "imm", 0xC4: "zp", 0xCC: "abs",
    0xE6: "zp", 0xF6: "zpx", 0xEE: "abs", 0xFE: "abx",
    0xC6: "zp", 0xD6: "zpx", 0xCE: "abs", 0xDE: "abx",
    0x0A: "acc", 0x06: "zp", 0x16: "zpx", 0x0E: "abs", 0x1E: "abx",
    0x4A: "acc", 0x46: "zp", 0x56: "zpx", 0x4E: "abs", 0x5E: "abx",
    0x2A: "acc", 0x26: "zp", 0x36: "zpx", 0x2E: "abs", 0x3E: "abx",
    0x6A: "acc", 0x66: "zp", 0x76: "zpx", 0x6E: "abs", 0x7E: "abx",
}


class CPU:
    def __init__(self, mem):
        self.mem = mem
        self.a = self.x = self.y = 0
        self.sp = 0xFF
        self.pc = 0
        self.c = self.z = self.n = self.v = 0
        self.halted = False
        self.steps = 0

    # A minimal VIC-II raster counter so code that waits on $D011/$D012
    # (the KERNAL's PAL/NTSC check) terminates: PAL, 312 lines, about 20
    # instructions a line. Everything else is plain RAM.
    RASTER_LINES = 312
    STEPS_PER_LINE = 20

    def raster(self):
        return (self.steps // self.STEPS_PER_LINE) % self.RASTER_LINES

    def rd(self, a):
        a &= 0xFFFF
        if a == 0xD012:
            return self.raster() & 0xFF
        if a == 0xD011:
            return (self.mem[a] & 0x7F) | ((self.raster() >> 8) << 7)
        return self.mem[a]

    def wr(self, a, v):
        self.mem[a & 0xFFFF] = v & 0xFF

    def push(self, v):
        self.wr(0x100 + self.sp, v)
        self.sp = (self.sp - 1) & 0xFF

    def pop(self):
        self.sp = (self.sp + 1) & 0xFF
        return self.rd(0x100 + self.sp)

    def setzn(self, v):
        self.z = 1 if (v & 0xFF) == 0 else 0
        self.n = (v >> 7) & 1

    def addr(self, mode):
        pc = self.pc
        if mode == "imm":
            self.pc += 1
            return pc
        if mode == "zp":
            self.pc += 1
            return self.rd(pc)
        if mode == "zpx":
            self.pc += 1
            return (self.rd(pc) + self.x) & 0xFF
        if mode == "zpy":
            self.pc += 1
            return (self.rd(pc) + self.y) & 0xFF
        if mode in ("abs", "abx", "aby"):
            base = self.rd(pc) | (self.rd(pc + 1) << 8)
            self.pc += 2
            if mode == "abx":
                return (base + self.x) & 0xFFFF
            if mode == "aby":
                return (base + self.y) & 0xFFFF
            return base
        if mode == "izx":
            z = (self.rd(pc) + self.x) & 0xFF
            self.pc += 1
            return self.rd(z) | (self.rd((z + 1) & 0xFF) << 8)
        if mode == "izy":
            z = self.rd(pc)
            self.pc += 1
            return ((self.rd(z) | (self.rd((z + 1) & 0xFF) << 8)) + self.y) & 0xFFFF
        raise ValueError(mode)

    def fetch(self):
        op = self.rd(self.pc)
        self.pc += 1
        return op

    def branch(self, cond):
        off = self.rd(self.pc)
        self.pc += 1
        if off >= 0x80:
            off -= 256
        if cond:
            self.pc = (self.pc + off) & 0xFFFF

    def adc(self, v):
        r = self.a + v + self.c
        self.v = 1 if (~(self.a ^ v) & (self.a ^ r) & 0x80) else 0
        self.c = 1 if r > 0xFF else 0
        self.a = r & 0xFF
        self.setzn(self.a)

    def sbc(self, v):
        self.adc(v ^ 0xFF)

    def cmpv(self, reg, v):
        r = (reg - v) & 0x1FF
        self.c = 1 if reg >= v else 0
        self.setzn(r & 0xFF)

    def step(self):
        op = self.fetch()
        hi = op >> 5
        lo = op & 0x1F
        if op == 0xEA:
            return
        if op in (0x4C,):
            self.pc = self.rd(self.pc) | (self.rd(self.pc + 1) << 8)
            return
        if op == 0x6C:
            a = self.rd(self.pc) | (self.rd(self.pc + 1) << 8)
            self.pc = self.rd(a) | (self.rd((a & 0xFF00) | ((a + 1) & 0xFF)) << 8)
            return
        if op == 0x20:
            lo = self.rd(self.pc)
            hi = self.rd(self.pc + 1)
            ret = (self.pc + 1) & 0xFFFF
            self.push(ret >> 8)
            self.push(ret & 0xFF)
            self.pc = lo | (hi << 8)
            return
        if op == 0x60:
            self.pc = (self.pop() | (self.pop() << 8)) + 1 & 0xFFFF
            return
        if op == 0x40:
            self.pc = self.pop() | (self.pop() << 8)
            return
        if op == 0x48:
            self.push(self.a)
            return
        if op == 0x68:
            self.a = self.pop()
            self.setzn(self.a)
            return
        if op == 0x08:
            self.push(self.flags())
            return
        if op == 0x28:
            self.set_flags(self.pop())
            return
        if op in (0xAA, 0xA8, 0x8A, 0x98, 0xBA, 0x9A):
            dst, src = {0xAA: ("x", "a"), 0xA8: ("y", "a"), 0x8A: ("a", "x"),
                        0x98: ("a", "y"), 0xBA: ("x", "sp"), 0x9A: ("sp", "x")}[op]
            v = {"a": self.a, "x": self.x, "y": self.y, "sp": self.sp}[src]
            setattr(self, dst, v)
            self.setzn(v)
            return
        if op in (0x90, 0xB0, 0xF0, 0xD0, 0x30, 0x10, 0x50, 0x70):
            cond = {0x90: not self.c, 0xB0: self.c, 0xF0: self.z, 0xD0: not self.z,
                    0x30: self.n, 0x10: not self.n, 0x50: not self.v, 0x70: self.v}[op]
            self.branch(cond)
            return
        if op in (0x18, 0x38, 0x58, 0x78, 0xB8, 0xD8, 0xF8):
            {0x18: "c", 0x38: "c", 0x58: None, 0x78: None, 0xB8: "v", 0xD8: None, 0xF8: None}
            if op in (0x18, 0x58, 0xB8, 0xD8, 0xF8, 0x78, 0x38):
                pass
            if op == 0x18:
                self.c = 0
            elif op == 0x38:
                self.c = 1
            elif op == 0xB8:
                self.v = 0
            return
        if op in (0xE8, 0xC8, 0xCA, 0x88):
            r = {"x": "x", "y": "y"}.get("x")
            if op == 0xE8:
                self.x = (self.x + 1) & 0xFF
                self.setzn(self.x)
            elif op == 0xC8:
                self.y = (self.y + 1) & 0xFF
                self.setzn(self.y)
            elif op == 0xCA:
                self.x = (self.x - 1) & 0xFF
                self.setzn(self.x)
            else:
                self.y = (self.y - 1) & 0xFF
                self.setzn(self.y)
            return
        mode = OP_MODES.get(op)
        if mode is None:
            raise ValueError("unimplemented opcode $%02X at $%04X" % (op, self.pc - 1))
        a = None if mode in ("impl", "acc") else self.addr(mode)
        if op in (0xA9, 0xA5, 0xB5, 0xAD, 0xBD, 0xB9, 0xA1, 0xB1):
            self.a = self.rd(a)
            self.setzn(self.a)
            return
        if op in (0xA2, 0xA6, 0xB6, 0xAE, 0xBE):
            self.x = self.rd(a)
            self.setzn(self.x)
            return
        if op in (0xA0, 0xA4, 0xB4, 0xAC, 0xBC):
            self.y = self.rd(a)
            self.setzn(self.y)
            return
        if op in (0x85, 0x95, 0x8D, 0x9D, 0x99, 0x81, 0x91):
            self.wr(a, self.a)
            return
        if op in (0x86, 0x96, 0x8E):
            self.wr(a, self.x)
            return
        if op in (0x84, 0x94, 0x8C):
            self.wr(a, self.y)
            return
        if op in (0x29, 0x25, 0x35, 0x2D, 0x3D, 0x39, 0x21, 0x31,
                  0x09, 0x05, 0x15, 0x0D, 0x1D, 0x19, 0x01, 0x11,
                  0x49, 0x45, 0x55, 0x4D, 0x5D, 0x59, 0x41, 0x51):
            v = self.rd(a)
            if (op & 0xE0) == 0x20:
                self.a &= v
            elif (op & 0xE0) == 0x00:
                self.a |= v
            else:
                self.a ^= v
            self.setzn(self.a)
            return
        if op in (0x24, 0x2C):
            v = self.rd(a)
            self.z = 1 if (self.a & v) == 0 else 0
            self.n = (v >> 7) & 1
            self.v = (v >> 6) & 1
            return
        if op in (0x69, 0x65, 0x75, 0x6D, 0x7D, 0x79, 0x61, 0x71):
            self.adc(self.rd(a))
            return
        if op in (0xE9, 0xE5, 0xF5, 0xED, 0xFD, 0xF9, 0xE1, 0xF1):
            self.sbc(self.rd(a))
            return
        if op in (0xC9, 0xC5, 0xD5, 0xCD, 0xDD, 0xD9, 0xC1, 0xD1):
            self.cmpv(self.a, self.rd(a))
            return
        if op in (0xE0, 0xE4, 0xEC):
            self.cmpv(self.x, self.rd(a))
            return
        if op in (0xC0, 0xC4, 0xCC):
            self.cmpv(self.y, self.rd(a))
            return
        if op in (0xE6, 0xF6, 0xEE, 0xFE):
            v = (self.rd(a) + 1) & 0xFF
            self.wr(a, v)
            self.setzn(v)
            return
        if op in (0xC6, 0xD6, 0xCE, 0xDE):
            v = (self.rd(a) - 1) & 0xFF
            self.wr(a, v)
            self.setzn(v)
            return
        if op in (0x0A, 0x06, 0x16, 0x0E, 0x1E):
            if op == 0x0A:
                self.c = (self.a >> 7) & 1
                self.a = (self.a << 1) & 0xFF
                self.setzn(self.a)
            else:
                v = self.rd(a)
                self.c = (v >> 7) & 1
                self.wr(a, (v << 1) & 0xFF)
                self.setzn((v << 1) & 0xFF)
            return
        if op in (0x4A, 0x46, 0x56, 0x4E, 0x5E):
            if op == 0x4A:
                self.c = self.a & 1
                self.a >>= 1
                self.setzn(self.a)
            else:
                v = self.rd(a)
                self.c = v & 1
                self.wr(a, v >> 1)
                self.setzn(v >> 1)
            return
        if op in (0x2A, 0x26, 0x36, 0x2E, 0x3E):
            if op == 0x2A:
                c = self.c
                self.c = (self.a >> 7) & 1
                self.a = ((self.a << 1) | c) & 0xFF
                self.setzn(self.a)
            else:
                v = self.rd(a)
                c = self.c
                self.c = (v >> 7) & 1
                self.wr(a, ((v << 1) | c) & 0xFF)
                self.setzn((v << 1) | c)
            return
        if op in (0x6A, 0x66, 0x76, 0x6E, 0x7E):
            if op == 0x6A:
                c = self.c
                self.c = self.a & 1
                self.a = (self.a >> 1) | (c << 7)
                self.setzn(self.a)
            else:
                v = self.rd(a)
                c = self.c
                self.c = v & 1
                self.wr(a, (v >> 1) | (c << 7))
                self.setzn((v >> 1) | (c << 7))
            return
        raise ValueError("unimplemented opcode $%02X at $%04X" % (op, self.pc - 1))

    def flags(self):
        return (self.n << 7) | (self.v << 6) | 0x20 | 0x10 | 0x08 | (self.c) | (self.z << 1)

    def set_flags(self, f):
        self.n = (f >> 7) & 1
        self.v = (f >> 6) & 1
        self.c = f & 1
        self.z = (f >> 1) & 1

    def run(self, max_steps):
        for _ in range(max_steps):
            self.step()
            self.steps += 1


def boot(kernal_path, basic_path, max_steps=200000):
    mem = bytearray(65536)
    k = open(kernal_path, "rb").read()
    b = open(basic_path, "rb").read()
    mem[0xE000:0x10000] = k
    mem[0xA000:0xA000 + len(b)] = b
    cpu = CPU(mem)
    cpu.pc = mem[0xFFFC] | (mem[0xFFFD] << 8)
    cpu.run(max_steps)
    return cpu, mem


def screen_text(mem):
    from petscii import screen_grid
    return screen_grid(bytes(mem[0x0400:0x0400 + 1000]))
