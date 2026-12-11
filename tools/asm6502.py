"""Minimal two-pass 6502 assembler (house assembler, spec §4.2 purist route).

Supports the subset used by src/: labels, .org, .byte, .word, .text, .include,
all standard addressing modes. Usage: asm6502.py input.asm -o out.bin
"""

import os
import re
import sys

OPS = {
    "lda": 0xA9, "ldx": 0xA2, "ldy": 0xA0, "sta": 0x8D, "stx": 0x8E, "sty": 0x8C,
    "tax": 0xAA, "tay": 0xA8, "txa": 0x8A, "tya": 0x98, "tsx": 0xBA, "txs": 0x9A,
    "pha": 0x48, "pla": 0x68, "php": 0x08, "plp": 0x28,
    "and": 0x29, "ora": 0x09, "eor": 0x49, "bit": 0x24,
    "adc": 0x69, "sbc": 0xE9, "cmp": 0xC9, "cpx": 0xE0, "cpy": 0xC0,
    "inc": 0xE6, "dec": 0xC6, "inx": 0xE8, "iny": 0xC8, "dex": 0xCA, "dey": 0x88,
    "asl": 0x0A, "lsr": 0x4A, "rol": 0x2A, "ror": 0x6A,
    "jmp": 0x4C, "jsr": 0x20, "rts": 0x60, "rti": 0x40,
    "bcc": 0x90, "bcs": 0xB0, "beq": 0xF0, "bne": 0xD0, "bmi": 0x30, "bpl": 0x10,
    "bvc": 0x50, "bvs": 0x70, "clc": 0x18, "sec": 0x38, "cli": 0x58, "sei": 0x78,
    "clv": 0xB8, "cld": 0xD8, "sed": 0xF8, "nop": 0xEA,
}
ZP_OPS = {"lda", "ldx", "ldy", "sta", "stx", "sty", "and", "ora", "eor", "bit",
          "adc", "sbc", "cmp", "cpx", "cpy", "inc", "dec", "asl", "lsr", "rol", "ror"}
ACC_OPS = {"asl", "lsr", "rol", "ror"}
BRANCHES = {"bcc", "bcs", "beq", "bne", "bmi", "bpl", "bvc", "bvs"}


def tokenize_line(line):
    line = line.split(";")[0].strip()
    if not line:
        return None
    label = None
    m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(.*)$", line)
    if m:
        label, line = m.group(1), m.group(2).strip()
    return label, line


def parse(path, base=None):
    base = base or os.path.dirname(os.path.abspath(path))
    lines = []
    with open(path) as f:
        for raw in f:
            t = tokenize_line(raw)
            if t is None:
                continue
            label, text = t
            if text.lower().startswith(".include"):
                inc = re.search(r'"([^"]+)"', text).group(1)
                lines.extend(parse(os.path.join(base, inc), base))
                continue
            lines.append((label, text, path))
    return lines


def operand_size(mode):
    return {"impl": 0, "acc": 0, "imm": 1, "zp": 1, "zpx": 1, "zpy": 1,
            "abs": 2, "abx": 2, "aby": 2, "ind": 2, "izx": 1, "izy": 1, "rel": 1}[mode]


def classify(op, arg):
    if arg is None:
        if op in ACC_OPS:
            return "acc"
        return "impl"
    arg = arg.strip()
    if op in BRANCHES:
        return "rel"
    if op in ACC_OPS and arg.lower() == "a":
        return "acc"
    if arg.startswith("#"):
        return "imm"
    if arg.startswith("("):
        if arg.endswith(",x)"):
            return "izx"
        if arg.endswith("),y"):
            return "izy"
        return "ind"
    if arg.endswith(",x"):
        return "abx" if op == "jmp" else "zpx"
    if arg.endswith(",y"):
        return "aby" if op == "jmp" else "zpy"
    return "abs"


def assemble(path):
    lines = parse(path)
    labels = {}
    pc = 0
    parsed = []
    for label, text, _ in lines:
        if label:
            labels[label] = pc
        if not text:
            parsed.append((label, None, None, pc))
            continue
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+)$", text)
        if m:
            parsed.append((label, ("const", m.group(1), m.group(2)), None, pc))
            continue
        parts = text.split(None, 1)
        op = parts[0].lower()
        arg = parts[1] if len(parts) > 1 else None
        if op == ".org":
            pc = int(arg.replace("$", "0x"), 16) if arg.startswith("$") else int(arg)
            parsed.append((label, ("org", pc), None, pc))
            continue
        if op == ".byte":
            vals = [v.strip() for v in arg.split(",")]
            parsed.append((label, ("byte", vals), None, pc))
            pc += len(vals)
            continue
        if op == ".word":
            vals = [v.strip() for v in arg.split(",")]
            parsed.append((label, ("word", vals), None, pc))
            pc += 2 * len(vals)
            continue
        if op == ".text":
            s = re.search(r'"([^"]*)"', arg).group(1)
            parsed.append((label, ("text", s), None, pc))
            pc += len(s)
            continue
        if op not in OPS:
            raise SyntaxError("unknown op %r" % op)
        mode = classify(op, arg)
        parsed.append((label, (op, arg, mode), None, pc))
        pc += 1 + operand_size(mode)

    def value(tok):
        tok = tok.strip()
        if tok.startswith("'") and tok.endswith("'"):
            return ord(tok[1:-1])
        if tok.startswith("~"):
            return ~value(tok[1:]) & 0xFFFFFFFF
        if "&" in tok:
            a, b = tok.split("&", 1)
            return value(a) & value(b)
        if "+" in tok:
            a, b = tok.split("+", 1)
            return value(a) + value(b)
        if tok.startswith("<"):
            return value(tok[1:]) & 0xFF
        if tok.startswith(">"):
            return (value(tok[1:]) >> 8) & 0xFF
        if tok.startswith("$"):
            return int(tok[1:], 16)
        if re.match(r"^-?\d+$", tok):
            return int(tok)
        return labels[tok]

    out = bytearray()
    base = None
    for label, item, _, addr in parsed:
        if item is None:
            continue
        kind = item[0]
        if kind == "const":
            labels[item[1]] = value(item[2])
            continue
        if kind == "org":
            if base is None:
                base = item[1]
            if len(out) < item[1] - (base or 0):
                out.extend(b"\x00" * (item[1] - (base or 0) - len(out)))
            continue
        if len(out) < addr - base:
            out.extend(b"\x00" * (addr - base - len(out)))
        if kind == "byte":
            for v in item[1]:
                out.append(value(v) & 0xFF)
        elif kind == "word":
            for v in item[1]:
                w = value(v)
                out += bytes([w & 0xFF, (w >> 8) & 0xFF])
        elif kind == "text":
            out += item[1].encode("ascii")
        else:
            op, arg, mode = item
            out.append(0x6C if (op == "jmp" and mode == "ind") else OPS[op])
            if mode in ("impl", "acc"):
                pass
            elif mode == "imm":
                out.append(value(arg[1:]) & 0xFF)
            elif mode in ("zp", "zpx", "zpy", "izx", "izy"):
                if mode == "izx":
                    inner = arg[1:arg.index(")")]
                elif mode == "izy":
                    inner = arg[1:arg.index(")")]
                else:
                    inner = arg[:-2] if arg.endswith(",x") or arg.endswith(",y") else arg
                out.append(value(inner) & 0xFF)
            elif mode == "rel":
                if arg.strip().startswith("*"):
                    off = value(arg.strip()[1:]) - 1
                else:
                    off = value(arg) - (addr + 2)
                if not -128 <= off <= 127:
                    raise SyntaxError("branch out of range at $%04X" % addr)
                out.append(off & 0xFF)
            else:
                w = value(arg[1:arg.index(")")]) if mode == "ind" else value(arg)
                out += bytes([w & 0xFF, (w >> 8) & 0xFF])
    if base is not None and len(out) < 8192:
        out.extend(b"\x00" * (8192 - len(out)))
    return bytes(out)


def main():
    ap_args = sys.argv[1:]
    inp = ap_args[0]
    outp = ap_args[ap_args.index("-o") + 1]
    data = assemble(inp)
    with open(outp, "wb") as f:
        f.write(data)
    print("%s -> %s (%d bytes)" % (inp, outp, len(data)))


if __name__ == "__main__":
    main()
