"""Minimal two-pass 6502 assembler (house assembler, spec §4.2 purist route).

Supports the subset used by src/: labels, .org, .byte, .word, .text, .include,
all standard addressing modes. Usage: asm6502.py input.asm -o out.bin

.import "other.asm" PFX makes every label of another image available here as
PFX<label> (the BASIC and KERNAL images call into each other). The images
that import one another are assembled together until their labels agree;
only the named input is written. Imported labels are never zero page.
"""

import os
import re
import sys

IMP = {"impl": 0, "acc": 0}
GRID = {
    "lda": {"imm": 0xA9, "zp": 0xA5, "zpx": 0xB5, "abs": 0xAD, "abx": 0xBD, "aby": 0xB9, "izx": 0xA1, "izy": 0xB1},
    "ldx": {"imm": 0xA2, "zp": 0xA6, "zpy": 0xB6, "abs": 0xAE, "aby": 0xBE},
    "ldy": {"imm": 0xA0, "zp": 0xA4, "zpx": 0xB4, "abs": 0xAC, "abx": 0xBC},
    "sta": {"zp": 0x85, "zpx": 0x95, "abs": 0x8D, "abx": 0x9D, "aby": 0x99, "izx": 0x81, "izy": 0x91},
    "stx": {"zp": 0x86, "zpy": 0x96, "abs": 0x8E},
    "sty": {"zp": 0x84, "zpx": 0x94, "abs": 0x8C},
    "and": {"imm": 0x29, "zp": 0x25, "zpx": 0x35, "abs": 0x2D, "abx": 0x3D, "aby": 0x39, "izx": 0x21, "izy": 0x31},
    "ora": {"imm": 0x09, "zp": 0x05, "zpx": 0x15, "abs": 0x0D, "abx": 0x1D, "aby": 0x19, "izx": 0x01, "izy": 0x11},
    "eor": {"imm": 0x49, "zp": 0x45, "zpx": 0x55, "abs": 0x4D, "abx": 0x5D, "aby": 0x59, "izx": 0x41, "izy": 0x51},
    "adc": {"imm": 0x69, "zp": 0x65, "zpx": 0x75, "abs": 0x6D, "abx": 0x7D, "aby": 0x79, "izx": 0x61, "izy": 0x71},
    "sbc": {"imm": 0xE9, "zp": 0xE5, "zpx": 0xF5, "abs": 0xED, "abx": 0xFD, "aby": 0xF9, "izx": 0xE1, "izy": 0xF1},
    "cmp": {"imm": 0xC9, "zp": 0xC5, "zpx": 0xD5, "abs": 0xCD, "abx": 0xDD, "aby": 0xD9, "izx": 0xC1, "izy": 0xD1},
    "bit": {"zp": 0x24, "abs": 0x2C},
    "cpx": {"imm": 0xE0, "zp": 0xE4, "abs": 0xEC},
    "cpy": {"imm": 0xC0, "zp": 0xC4, "abs": 0xCC},
    "inc": {"zp": 0xE6, "zpx": 0xF6, "abs": 0xEE, "abx": 0xFE},
    "dec": {"zp": 0xC6, "zpx": 0xD6, "abs": 0xCE, "abx": 0xDE},
    "asl": {"acc": 0x0A, "zp": 0x06, "zpx": 0x16, "abs": 0x0E, "abx": 0x1E},
    "lsr": {"acc": 0x4A, "zp": 0x46, "zpx": 0x56, "abs": 0x4E, "abx": 0x5E},
    "rol": {"acc": 0x2A, "zp": 0x26, "zpx": 0x36, "abs": 0x2E, "abx": 0x3E},
    "ror": {"acc": 0x6A, "zp": 0x66, "zpx": 0x76, "abs": 0x6E, "abx": 0x7E},
}
OPS = {
    "tax": 0xAA, "tay": 0xA8, "txa": 0x8A, "tya": 0x98, "tsx": 0xBA, "txs": 0x9A,
    "pha": 0x48, "pla": 0x68, "php": 0x08, "plp": 0x28,
    "inx": 0xE8, "iny": 0xC8, "dex": 0xCA, "dey": 0x88,
    "jmp": 0x4C, "jsr": 0x20, "rts": 0x60, "rti": 0x40,
    "bcc": 0x90, "bcs": 0xB0, "beq": 0xF0, "bne": 0xD0, "bmi": 0x30, "bpl": 0x10,
    "bvc": 0x50, "bvs": 0x70, "clc": 0x18, "sec": 0x38, "cli": 0x58, "sei": 0x78,
    "clv": 0xB8, "cld": 0xD8, "sed": 0xF8, "nop": 0xEA,
}
OPS.update({op: modes["imm"] for op, modes in GRID.items() if "imm" in modes})
OPS.update({op: modes["abs"] for op, modes in GRID.items() if "abs" in modes and "imm" not in modes})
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


def parse(path, base=None, top=None):
    base = base or os.path.dirname(os.path.abspath(path))
    top = top or os.path.normpath(os.path.abspath(path))
    lines = []
    with open(path) as f:
        for raw in f:
            t = tokenize_line(raw)
            if t is None:
                continue
            label, text = t
            if text.lower().startswith(".include"):
                inc = re.search(r'"([^"]+)"', text).group(1)
                lines.extend(parse(os.path.join(base, inc), base, top))
                continue
            if text.lower().startswith(".import"):
                inc = re.search(r'"([^"]+)"', text).group(1)
                words = text[text.rindex('"') + 1:].split()
                pfx = words[0]
                IMPORTS.setdefault(top, [])
                IMPORTS[top].append(
                    (os.path.normpath(os.path.join(base, inc)), pfx,
                     words[1:] == ["*"]))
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
        return "abx"
    if arg.endswith(",y"):
        return "aby"
    return "abs"


LAST_LABELS = {}
LAST_CONSTS = {}        # constants (name = value) of the last assemble()
IMPORTS = {}            # file -> [(imported top-level file, prefix)]
UNRESOLVED = 0xFFFF     # stand-in for an imported label in the first round


class _PinRetry(Exception):
    """A pin fell inside a data run or after a BIT skip: lay out again with
    the pin placed before the line that started the run."""
    def __init__(self, line, at):
        Exception.__init__(self)
        self.line, self.at = line, at


def assemble(path, externs=None, lenient=False, fallback=None, _forced=None):
    """fallback: names (labels and constants) of images imported with "*";
    a name this image does not define resolves to them."""
    forced = dict(_forced or {})
    for _ in range(64):
        try:
            return _assemble(path, externs, lenient, fallback, forced)
        except _PinRetry as e:
            if forced.get(e.line, -1) >= e.at:
                raise SyntaxError("pin $%04X cannot be placed" % e.at)
            forced[e.line] = e.at
            if os.environ.get("ASM_PINLOG"):
                print("pin $%04X goes before line %d: %s" % (e.at, e.line, parse(path)[e.line][1:]),
                      file=sys.stderr)
    raise SyntaxError("pins do not settle")


def _assemble(path, externs, lenient, fallback, forced):
    lines = parse(path)
    local = {lb for lb, _, _ in lines if lb}
    local |= {m.group(1) for _, t, _ in lines
              for m in [re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*=", t or "")] if m}
    fallback = {k: v for k, v in (fallback or {}).items() if k not in local}
    labels = {}
    pc = 0
    parsed = []
    consts = {}
    zp_on = False

    def early(tok):
        """Value of an operand from literals and constants defined so far;
        None when it names a label (not known in this pass)."""
        tok = tok.strip()
        try:
            if tok.startswith("<"):
                v = early(tok[1:])
                return None if v is None else v & 0xFF
            if tok.startswith(">"):
                v = early(tok[1:])
                return None if v is None else (v >> 8) & 0xFF
            if "+" in tok:
                a, b = tok.split("+", 1)
                va, vb = early(a), early(b)
                return None if va is None or vb is None else va + vb
            if tok.startswith("$"):
                return int(tok[1:], 16)
            if re.match(r"^\d+$", tok):
                return int(tok)
            if tok in consts:
                return consts[tok]
            return fallback.get(tok)
        except ValueError:
            return None

    # .pin $ADDR, target: a JMP target placed at a fixed address in the
    # middle of the code (an entry point programs call at the stock ROM's
    # address). Code flows around it: an instruction that would reach into
    # the pin is moved past it, after a JMP over the pin when the code
    # before falls through. Labels waiting for that item move with it.
    pins = sorted((int(m.group(1), 16), m.group(2).strip(), src)
                  for _, t, src in lines
                  for m in [re.match(r"^\.pin\s+\$([0-9A-Fa-f]{4})\s*,\s*(.+)$", t or "")] if m)
    pending = []            # labels at pc that no item has claimed yet
    last = [None]           # previous item: "flow" (falls through), "end", "data"
    run_start = [None]      # line that began the current data run / BIT skip

    def force_pins(upto):
        """Place every pin up to this address now (before a data run)."""
        nonlocal pc
        while pins and pins[0][0] <= upto:
            make_room(pins[0][0] - pc + 1, "data")

    def make_room(n, kind):
        """Before an item of n bytes at pc: put any pin it would overlap.
        kind: "code", "end" (code that does not fall through) or "data"."""
        nonlocal pc
        over = None         # the jump over the pins: it lands where the item goes
        while pins and pins[0][0] < pc + n + (3 if kind == "code" else 0):
            at, target, src = pins[0]
            if pc > at:
                raise SyntaxError("pin $%04X: code already reaches $%04X (%s)" % (at, pc, src))
            if last[0] == "bitskip" or (last[0] == "datarun" and kind == "data"):
                raise _PinRetry(run_start[0], at)   # it would split a table
            if last[0] == "flow":
                if pc + 3 > at:
                    raise SyntaxError("pin $%04X: no room for the jump over it at $%04X (%s)"
                                      % (at, pc, src))
                over = (len(parsed), pc)
                parsed.append(None)
                pc += 3
            parsed.append((None, ("jmp", target, "abs"), None, at))
            if os.environ.get("ASM_PINLOG"):
                print("pin $%04X: pad %d after %s%s" % (at, at - pc, last[0],
                      " (+jmp)" if last[0] == "flow" else ""), file=sys.stderr)
            pins.pop(0)
            pc = at + 3
            last[0] = "end"
            for lb in pending:
                labels[lb] = pc
        if over is not None:
            parsed[over[0]] = (None, ("jmp", "$%04X" % pc, "abs"), None, over[1])
    for li, (label, text, src) in enumerate(lines):
        if li in forced and text:
            force_pins(forced[li])
        if text and last[0] not in ("bitskip", "datarun"):
            run_start[0] = li
        if label:
            if label in labels:
                raise SyntaxError("label %s defined twice (%s)" % (label, src))
            labels[label] = pc
            pending.append(label)
        if text and text.lower().startswith(".pin"):
            continue
        if not text:
            parsed.append((label, None, None, pc))
            continue
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+)$", text)
        if m:
            parsed.append((label, ("const", m.group(1), m.group(2)), None, pc))
            v = early(m.group(2))
            if v is not None:
                consts[m.group(1)] = v
            continue
        if text.lower().startswith(".zp"):
            # .zp on: operands below $100 known at this point (literals,
            # constants) use zero-page addressing; "$0000"-style four-digit
            # literals stay absolute. .zp off: always absolute (the default).
            zp_on = text.split()[1].lower() == "on"
            continue
        parts = text.split(None, 1)
        op = parts[0].lower()
        arg = parts[1] if len(parts) > 1 else None
        if op == ".org":
            pc = int(arg.replace("$", "0x"), 16) if arg.startswith("$") else int(arg)
            parsed.append((label, ("org", pc), None, pc))
            last[0] = None
            pending.clear()
            continue
        if op == ".byte":
            vals = [v.strip() for v in arg.split(",")]
            make_room(len(vals), "data")
            parsed.append((label, ("byte", vals), None, pc))
            pc += len(vals)
            last[0] = "bitskip" if vals in (["$2C"], ["$24"]) else "datarun"
            pending.clear()
            continue
        if op == ".word":
            vals = [v.strip() for v in arg.split(",")]
            make_room(2 * len(vals), "data")
            parsed.append((label, ("word", vals), None, pc))
            pc += 2 * len(vals)
            last[0] = "datarun"
            pending.clear()
            continue
        if op == ".text":
            s = re.search(r'"([^"]*)"', arg).group(1)
            make_room(len(s), "data")
            parsed.append((label, ("text", s), None, pc))
            pc += len(s)
            last[0] = "datarun"
            pending.clear()
            continue
        if op not in OPS:
            raise SyntaxError("unknown op %r" % op)
        mode = classify(op, arg)
        if zp_on and op in GRID and mode in ("abs", "abx", "aby"):
            base_arg = arg.strip()
            if base_arg.endswith(",x") or base_arg.endswith(",y"):
                base_arg = base_arg[:-2].strip()
            v = early(base_arg)
            four = re.match(r"^\$[0-9A-Fa-f]{4}$", base_arg)
            zmode = {"abs": "zp", "abx": "zpx", "aby": "zpy"}[mode]
            if v is not None and v < 0x100 and not four and zmode in GRID[op]:
                mode = zmode
        if op in GRID and mode not in GRID[op]:
            # an indexed form that exists only for zero page (sty $nn,x;
            # stx $nn,y): use it; the operand must then be below $100
            mode = {"abx": "zpx", "aby": "zpy", "abs": "zp"}.get(mode, mode)
        end = op in ("rts", "rti", "jmp")
        make_room(1 + operand_size(mode), "end" if end else "code")
        parsed.append((label, (op, arg, mode), None, pc))
        pc += 1 + operand_size(mode)
        last[0] = "end" if end else "flow"
        pending.clear()

    def value(tok):
        tok = tok.strip()
        if tok.startswith("'") and tok.endswith("'"):
            return ord(tok[1:-1])
        if tok.startswith("<"):         # < and > bind loosest: <label+$FFFF
            return value(tok[1:]) & 0xFF  # is the low byte of label - 1
        if tok.startswith(">"):
            return (value(tok[1:]) >> 8) & 0xFF
        if tok.startswith("~"):
            return ~value(tok[1:]) & 0xFFFFFFFF
        if "&" in tok:
            a, b = tok.split("&", 1)
            return value(a) & value(b)
        if "+" in tok:
            a, b = tok.split("+", 1)
            return value(a) + value(b)
        if tok.startswith("$"):
            return int(tok[1:], 16)
        if re.match(r"^-?\d+$", tok):
            return int(tok)
        if tok in labels:
            return labels[tok]
        if externs and tok in externs:
            return externs[tok]
        if tok in fallback:
            return fallback[tok]
        if lenient:
            return UNRESOLVED
        raise KeyError(tok)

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
            if len(out) > item[1] - base and lenient:
                del out[item[1] - base:]    # first round: sizes not final
            elif len(out) > item[1] - base:
                raise SyntaxError(".org $%04X: code already reaches $%04X (overlap)"
                                  % (item[1], base + len(out)))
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
            if op == "jmp" and mode == "ind":
                out.append(0x6C)
            elif op in GRID:
                out.append(GRID[op][mode])
            else:
                out.append(OPS[op])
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
                if not -128 <= off <= 127 and not lenient:
                    raise SyntaxError("branch out of range at $%04X (%s %s)" % (addr, op, arg))
                out.append(off & 0xFF)
            else:
                a2 = arg[1:arg.index(")")] if mode == "ind" else arg
                if a2.endswith(",x") or a2.endswith(",y"):
                    a2 = a2[:-2]
                w = value(a2)
                out += bytes([w & 0xFF, (w >> 8) & 0xFF])
    if base is not None and len(out) < 8192:
        out.extend(b"\x00" * (8192 - len(out)))
    LAST_LABELS.clear()
    LAST_LABELS.update({k: v for k, v in labels.items()
                        if any(k == lb for lb, _, _, _ in parsed)})
    LAST_CONSTS.clear()
    LAST_CONSTS.update({k: v for k, v in labels.items()
                        if k not in LAST_LABELS})
    return bytes(out)


def imports_of(path):
    path = os.path.normpath(os.path.abspath(path))
    IMPORTS.pop(path, None)
    parse(path)
    return IMPORTS.get(path, [])


def link(path):
    """Assemble path and every image it imports (transitively), repeating
    until the labels settle; return path's image (LAST_LABELS = its labels)."""
    path = os.path.normpath(os.path.abspath(path))
    files, todo = [], [path]
    while todo:
        f = todo.pop()
        if f in files:
            continue
        files.append(f)
        todo += [g for g, _, _ in imports_of(f)]
    if len(files) == 1:
        return assemble(path)
    deps = {f: imports_of(f) for f in files}
    labs = {f: None for f in files}
    consts = {f: {} for f in files}

    def env(f):
        ext, fb = {}, {}
        for g, pfx, star in deps[f]:
            for k, v in (labs[g] or {}).items():
                ext[pfx + k] = v
            if star:
                fb.update(consts[g])
                fb.update(labs[g] or {})
        return ext, fb

    for rnd in range(8):
        new = {}
        for f in files:
            ext, fb = env(f)
            data = assemble(f, ext, lenient=rnd == 0, fallback=fb)
            new[f] = dict(LAST_LABELS)
            consts[f] = dict(LAST_CONSTS)
            if f == path:
                out = data
        if new == labs:
            ext, fb = env(path)
            assemble(path, ext, fallback=fb)
            return out
        labs = new
    raise SyntaxError("cross-image labels do not settle")


def main():
    ap_args = sys.argv[1:]
    inp = ap_args[0]
    outp = ap_args[ap_args.index("-o") + 1]
    data = link(inp)
    with open(outp, "wb") as f:
        f.write(data)
    if "--labels" in ap_args:
        with open(ap_args[ap_args.index("--labels") + 1], "w") as f:
            for name, addr in sorted(LAST_LABELS.items(), key=lambda kv: kv[1]):
                f.write("%04X %s\n" % (addr, name))
    print("%s -> %s (%d bytes)" % (inp, outp, len(data)))


if __name__ == "__main__":
    main()
