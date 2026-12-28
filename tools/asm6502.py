"""Minimal 6502 assembler (house assembler, spec §4.2 purist route).

Supports the subset used by src/: labels, .org, .byte, .word, .text, .include,
.zp, .pin, all standard addressing modes. Usage: asm6502.py input.asm -o out.bin

Layout is not strictly in source order: routines may be moved to make room
around the addresses .pin fixes (see _layout).

.import "other.asm" PFX makes every label of another image available here as
PFX<label> (the BASIC and KERNAL images call into each other). The images
that import one another are assembled together until their labels agree;
only the named input is written. Imported labels are never zero page.
"""

import os
import random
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
            if text.lower() == ".table":        # (any constant ends the table before)
                label, text = None, "table_starts = 0"
            if text.lower() == ".timing":
                TIMING.add(os.path.normpath(os.path.abspath(path)))
                continue
            if text.lower().startswith(".above"):
                ABOVE[os.path.normpath(os.path.abspath(path))] = _org_addr(text)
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
TIMING = set()          # files marked .timing (cycle-counted code)
PACKED = {}             # results of _repack
RAISED = {}             # results of _raise
ABOVE = {}              # file -> address its blocks go above if they can (.above)
UNRESOLVED = 0xFFFF     # stand-in for an imported label in the first round


def early_value(tok, consts, fallback):
    """Value of an operand from literals and the constants given; None when
    it names a label (not known before layout)."""
    tok = tok.strip()
    try:
        if tok.startswith("<"):
            v = early_value(tok[1:], consts, fallback)
            return None if v is None else v & 0xFF
        if tok.startswith(">"):
            v = early_value(tok[1:], consts, fallback)
            return None if v is None else (v >> 8) & 0xFF
        if "+" in tok:
            a, b = tok.split("+", 1)
            va, vb = early_value(a, consts, fallback), early_value(b, consts, fallback)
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


def item_mode(op, arg, zp_on, consts, fallback):
    """Addressing mode of an instruction as laid out (zero page where .zp on
    and the operand is known to be below $100)."""
    mode = classify(op, arg)
    if zp_on and op in GRID and mode in ("abs", "abx", "aby"):
        base_arg = arg.strip()
        if base_arg.endswith(",x") or base_arg.endswith(",y"):
            base_arg = base_arg[:-2].strip()
        v = early_value(base_arg, consts, fallback)
        four = re.match(r"^\$[0-9A-Fa-f]{4}$", base_arg)
        zmode = {"abs": "zp", "abx": "zpx", "aby": "zpy"}[mode]
        if v is not None and v < 0x100 and not four and zmode in GRID[op]:
            mode = zmode
    if op in GRID and mode not in GRID[op]:
        mode = {"abx": "zpx", "aby": "zpy", "abs": "zp"}.get(mode, mode)
    return mode


def line_info(seq, fallback):
    """Per line: (kind, size, zp state before it, addressing mode). kind: None (a label
    alone), "meta" (.zp or a constant), "pin", "org", "data", "bitskip",
    "flow" (code that falls through) or "end" (rts, rti, jmp)."""
    consts, zp_on, out = {}, False, []
    for label, text, _ in seq:
        zp_before = zp_on
        if not text:
            out.append((None, 0, zp_before, None))
            continue
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+)$", text)
        low = text.lower()
        if m:
            v = early_value(m.group(2), consts, fallback)
            if v is not None:
                consts[m.group(1)] = v
            out.append(("meta", 0, zp_before, None))
        elif low.startswith(".zp"):
            zp_on = text.split()[1].lower() == "on"
            out.append(("meta", 0, zp_before, None))
        elif low.startswith(".pin"):
            out.append(("pin", 0, zp_before, None))
        elif low.startswith(".org"):
            out.append(("org", 0, zp_before, None))
        else:
            parts = text.split(None, 1)
            op = parts[0].lower()
            arg = parts[1] if len(parts) > 1 else None
            if op == ".byte":
                vals = [v.strip() for v in arg.split(",")]
                out.append(("bitskip" if vals in (["$2C"], ["$24"]) else "data", len(vals), zp_before, None))
            elif op == ".word":
                out.append(("data", 2 * len(arg.split(",")), zp_before, None))
            elif op == ".text":
                out.append(("data", len(re.search(r'"([^"]*)"', arg).group(1)), zp_before, None))
            else:
                mode = item_mode(op, arg, zp_on, consts, fallback)
                out.append(("end" if op in ("rts", "rti", "jmp") else "flow",
                            1 + operand_size(mode), zp_before, mode))
    return out


def find_blocks(seq, info):
    """Routines and tables that can be laid out anywhere: a block starts
    after rts/rti/jmp, after an .org, or where code follows a table that
    nothing falls into. Returns (blocks, start of each line's block); a
    block is a dict(start, end, size, movable, first)."""
    n = len(seq)
    nxt = [None] * n            # the kind of the next item from each line
    k_next = None
    for p in range(n - 1, -1, -1):
        k = info[p][0]
        if k in ("data", "bitskip", "flow", "end"):
            k_next = k
        elif k == "org":
            k_next = None
        nxt[p] = k_next
    blocks, bstart = [], [None] * n
    cur, need_new, after_org = None, True, True
    for p in range(n):
        k = info[p][0]
        if k == "org":
            cur, need_new, after_org = None, True, True
            continue
        if k == "pin":
            if cur is not None and cur["data"]:
                need_new = True         # (a table ends at a pin: the next may be pinned)
            if cur is not None:
                bstart[p] = cur["start"]
            continue
        if k == "meta":
            if cur is not None and cur["data"]:
                need_new = True         # (a table ends at a directive)
            elif cur is not None and not need_new:
                cur["movable"] = False  # a directive inside a routine
                bstart[p] = cur["start"]
            continue
        ek = k if k is not None else nxt[p]
        if ek is None:
            continue
        if need_new or (cur["data"] and ek != "data" and k is not None and cur["items"]) \
                or (cur["data"] and ek != "data" and k is None and cur["items"]):
            cur = dict(start=p, end=p, size=0, movable=not after_org, first=after_org,
                       data=(ek == "data"), items=0, last=None)
            blocks.append(cur)
            need_new, after_org = False, False
        bstart[p] = cur["start"]
        cur["end"] = p
        if k is not None:
            cur["size"] += info[p][1]
            cur["items"] += 1
            cur["last"] = k
            if k == "end":
                need_new = True
    for b in blocks:
        if not (b["last"] == "end" or (b["data"] and b["last"] == "data")):
            b["movable"] = False
    # a run of single JMPs right after an .org is a jump table: it stays
    for i, b in enumerate(blocks):
        if i and blocks[i - 1]["first"] and b["items"] == 1 and b["size"] == 3 \
                and seq[b["end"]][1].split()[0].lower() == "jmp":
            b["first"], b["movable"] = True, False
    # branches must stay in reach: blocks a branch joins move together, as
    # one group spanning both (the code between keeps its distance)
    where = {}
    for i, b in enumerate(blocks):
        for p in range(b["start"], b["end"] + 1):
            if seq[p][0]:
                where[seq[p][0]] = i
    span = list(range(len(blocks)))     # span[i]: the last block i's group reaches
    for i, b in enumerate(blocks):
        for p in range(b["start"], b["end"] + 1):
            text = seq[p][1]
            if not text:
                continue
            parts = text.split(None, 1)
            if parts[0].lower() in BRANCHES:
                tgt = parts[1].strip() if len(parts) > 1 else ""
                j = where.get(tgt)
                if j is None:
                    b["movable"] = False
                elif j != i:
                    lo_, hi_ = min(i, j), max(i, j)
                    span[lo_] = max(span[lo_], hi_)
    groups, i = [], 0
    while i < len(blocks):
        hi_ = span[i]
        k = i
        while k <= hi_:
            hi_ = max(hi_, span[k])
            k += 1
        part = blocks[i:hi_ + 1]
        # a group may not cross an .org (the blocks either side are far apart)
        g = dict(start=part[0]["start"], end=part[-1]["end"],
                 size=sum(b["size"] for b in part),
                 movable=all(b["movable"] for b in part) and not part[0]["first"],
                 first=part[0]["first"], data=part[0]["data"], items=sum(b["items"] for b in part),
                 last=part[-1]["last"])
        if any(b["first"] for b in part[1:]):
            g["movable"] = False
        groups.append(g)
        i = hi_ + 1
    for g in groups:
        for p in range(g["start"], g["end"] + 1):
            if bstart[p] is not None:
                bstart[p] = g["start"]
    return groups, bstart


PIN_RE = re.compile(r"^\.pin\s+\$([0-9A-Fa-f]{4})\s*,\s*(.+)$")
CONST_RE = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.+)$")


def _org_addr(text):
    arg = text.split(None, 1)[1].strip()
    return int(arg[1:], 16) if arg.startswith("$") else int(arg)


def _fill(sizes, gap):
    """Indexes of sizes adding up to the most that fits in gap."""
    reach = {0: None}               # total -> (total before, index added)
    for i, s in enumerate(sizes):
        if s > gap:
            continue
        for t in list(reach):
            u = t + s
            if u <= gap and u not in reach:
                reach[u] = (t, i)
        if gap in reach:
            break
    t, picks = max(reach), []
    while t:
        t, i = reach[t]
        picks.append(i)
    return sorted(picks)


def _cover(sizes, need):
    """Indexes of sizes adding up to at least need, as little over as can be."""
    if need <= 0:
        return []
    best = {0: []}
    for i, size in enumerate(sizes):
        for tot, picks in list(best.items()):
            t = tot + size
            if t not in best or len(best[t]) > len(picks) + 1:
                best[t] = picks + [i]
    ok = [t for t in best if t >= need]
    return best[min(ok)] if ok else None


def _repack(rooms, groups):
    """Pack all the groups anew into rooms of the given sizes, for an image
    so full that filling the rooms in order leaves something over: the big
    groups go where they fit best, then each room is filled as exactly as
    it can be. Tries fixed pseudo-random orders until one works; returns
    the groups of each room, or None."""
    if sum(rooms) < sum(g["size"] for g in groups):
        return None
    best = None
    for seed in range(400):
        rng = random.Random(seed)
        gap = list(rooms)
        out = [[] for _ in rooms]
        rest = sorted(groups, key=lambda g: (-g["size"], g["id"]))
        big = rng.choice((25, 40, 60, 90))
        ok = True
        while rest and rest[0]["size"] > big:
            g = rest.pop(0)
            fit = sorted((gap[i], i) for i in range(len(gap)) if gap[i] >= g["size"])
            if not fit:
                ok = False
                break
            i = fit[0 if rng.random() < .7 else rng.randrange(len(fit))][1]
            out[i].append(g)
            gap[i] -= g["size"]
        if not ok:
            continue
        for i in sorted(range(len(gap)), key=lambda i: gap[i] * rng.uniform(.5, 1)):
            rng.shuffle(rest)
            for j in reversed(_fill([g["size"] for g in rest], gap[i])):
                g = rest.pop(j)
                out[i].append(g)
                gap[i] -= g["size"]
        if not rest:
            return out
        left = sum(g["size"] for g in rest)
        if best is None or left < best[0]:
            best = (left, out, rest)
    for seed in range(1, 13) if best else ():
        found = _improve(rooms, [list(gs) for gs in best[1]], best[2], seed)
        if found:
            return found
    return None


def _improve(rooms, out, rest, seed):
    """From a packing that leaves the groups in rest over: empty a few rooms
    at a time (one to three, often some with space left) and fill them anew
    with their groups and those left over, often with the big ones first,
    until all fit. Keeps what leaves less over, or fewer and larger gaps, and
    now and then something worse. None if it does not get there."""
    rng = random.Random(seed)
    size = lambda gs: sum(g["size"] for g in gs)
    gap = [r - size(gs) for r, gs in zip(rooms, out)]
    for _ in range(200000):
        loose = [i for i in range(len(rooms)) if gap[i]]
        some = []
        for _ in range(rng.choice((1, 2, 2, 3))):
            i = rng.choice(loose) if loose and rng.random() < .6 else rng.randrange(len(rooms))
            if i not in some:
                some.append(i)
        pool = rest + [g for i in some for g in out[i]]
        if len(pool) > 40:
            continue                    # (big rooms take long and seldom help)
        new = []
        for i in some:
            rng.shuffle(pool)
            if rng.random() < .5:
                pool.sort(key=lambda g: rng.random() * 8 - g["size"])
            picks = set(_fill([g["size"] for g in pool], rooms[i]))
            gs = [g for k, g in enumerate(pool) if k in picks]
            pool = [g for k, g in enumerate(pool) if k not in picks]
            new.append((i, gs, rooms[i] - size(gs)))
        worse = size(pool) - size(rest) + sum(g ** .5 - gap[i] ** .5 for i, _, g in new) * .3
        if worse <= 0 or rng.random() < 2.718 ** -worse:
            rest = pool
            for i, gs, g in new:
                out[i], gap[i] = gs, g
            if not rest:
                return out
    return None


def _raise(rooms, starts, out, floor):
    """The best of a few tries of _raise_once, from different random orders."""
    best = None
    for seed in (1, 3, 4, 5):
        new = [list(gs) for gs in out]
        cost = _raise_once(rooms, starts, new, floor, seed)
        if best is None or cost < best[0]:
            best = (cost, new)
        if not cost:
            break
    out[:] = best[1]


def _raise_once(rooms, starts, out, floor, seed):
    """Move blocks that are to go above an address (floor(group), or None)
    out of the rooms below it: such a room and one to three others are
    emptied and filled anew, as long as everything still fits. A block more
    than a page too low counts four times: it goes first."""
    rng = random.Random(seed)
    size = lambda gs: sum(g["size"] for g in gs)

    above = {g["id"]: floor(g) or 0 for gs in out for g in gs}

    def low(i, gs):
        return sum(g["size"] * (4 if starts[i] < above[g["id"]] - 256 else 1)
                   for g in gs if starts[i] < above[g["id"]])

    now = [low(i, gs) for i, gs in enumerate(out)]
    for _ in range(250000):
        bad = [i for i, n in enumerate(now) if n]
        if not bad:
            break
        i = rng.choice(bad)
        some = [i] + rng.sample([j for j in range(len(rooms)) if j != i],
                                min(rng.choice((1, 2, 3)), len(rooms) - 1))
        pool = [g for j in some for g in out[j]]
        if len(pool) > 60 and rng.random() < .8:
            continue                    # (big rooms take long and seldom help)
        was, new = sum(now[j] for j in some), {}
        for j in some:
            rng.shuffle(pool)
            if rng.random() < .6:
                pool.sort(key=lambda g: rng.random() * 8 - g["size"])
            pool.sort(key=lambda g: low(j, [g]) > 0)    # those that may stay first
            mine = [g for g in pool if not low(j, [g])]
            if rng.random() < .5:
                mine = pool
            new[j] = [mine[k] for k in _fill([g["size"] for g in mine], rooms[j])]
            pool = [g for g in pool if not any(g is h for h in new[j])]
        if not pool and sum(low(j, new[j]) for j in some) <= was:
            for j in some:
                out[j], now[j] = new[j], low(j, new[j])
    return sum(now)


def _layout(seq, info, lenient):
    """Lay the image out. Each .org starts a region that runs up to the next
    .org above it (or the end of the 8K image). The routine (or table) right
    after an .org stays there, and so does a run of single JMPs after it (a
    jump table). Every other routine is a block that can go anywhere: it
    ends in rts, rti or jmp, or is a table nothing falls into, and the
    blocks a branch joins move as one.

    A .pin $ADDR, label puts that label at ADDR: the routine that starts
    with it is placed there when it fits (with every other pin it covers
    at its own label), and otherwise a JMP to it sits at ADDR.

    The space between those fixed points is filled with the remaining
    blocks in source order, each region with its own; where the next block
    does not fit before a fixed point, later blocks that fit fill the
    space, and blocks left over at the end of a region go wherever room is
    left. Returns ([(addr, group)], [(addr, jmp target)])."""
    groups, _ = find_blocks(seq, info)
    n = len(seq)
    orgs = [(p, _org_addr(seq[p][1])) for p in range(n) if info[p][0] == "org"]
    if not orgs:
        raise SyntaxError("no .org")
    base = orgs[0][1]
    top = base + 8192
    starts = sorted(a for _, a in orgs)
    regions = []
    for p, a in orgs:
        regions.append(dict(line=p, addr=a, end=min([x for x in starts if x > a] + [top]),
                            heads=[], queue=[]))
    for gi, g in enumerate(groups):
        offs, off = {}, 0
        for p in range(g["start"], g["end"] + 1):
            if seq[p][0]:
                offs.setdefault(seq[p][0], off)
            off += info[p][1]
        g["offs"], g["id"] = offs, gi
        r = [r for r in regions if r["line"] < g["start"]][-1]
        g["region"], g["region_end"] = r["addr"], r["end"]
        if g["first"]:
            r["heads"].append(g)
        elif g["movable"]:
            r["queue"].append(g)
        else:
            raise SyntaxError("cannot lay out the code at %s (it runs on into what follows)"
                              % (seq[g["start"]][0] or seq[g["start"]][1]))
    fixed = []          # (addr, size, group or None, jmp target or None)

    def covering(at):
        for f in fixed:
            if f[0] <= at < f[0] + f[1]:
                return f
        return None

    def region_at(at):
        for r in regions:
            if r["addr"] <= at < r["end"]:
                return r
        return None

    for r in regions:
        a = r["addr"]
        for g in r["heads"]:
            fixed.append((a, g["size"], g, None))
            a += g["size"]
    pins = sorted((int(m.group(1), 16), m.group(2).strip())
                  for _, t, _ in seq for m in [PIN_RE.match(t or "")] if m)
    pinned = set()
    for at, target in pins:
        f = covering(at)
        if f is not None:
            if f[2] is not None and f[2]["offs"].get(target) == at - f[0]:
                continue
            raise SyntaxError("pin $%04X (%s) falls inside other code at $%04X" % (at, target, f[0]))
        r = region_at(at)
        if r is None:
            raise SyntaxError("pin $%04X is outside the image" % at)
        done = False
        for g in groups:
            if g["id"] in pinned or not g["movable"] or g["offs"].get(target) != 0:
                continue
            end = at + g["size"]
            if end > r["end"] or any(f[0] < end and at < f[0] + f[1] for f in fixed):
                break
            if any(at <= a2 < end and g["offs"].get(t2) != a2 - at for a2, t2 in pins):
                break
            fixed.append((at, g["size"], g, None))
            g["moved"] = "pin"
            pinned.add(g["id"])
            done = True
            break
        if not done:
            at_label = [p for p in range(n) if seq[p][0] == target]
            if at_label and next((info[p][0] for p in range(at_label[0], n)
                                  if info[p][0] is not None), None) == "data":
                raise SyntaxError("no room for the table %s at its pin $%04X" % (target, at))
            if at + 3 > r["end"] or any(f[0] < at + 3 and at < f[0] + f[1] for f in fixed):
                raise SyntaxError("no room for the JMP of pin $%04X (%s)" % (at, target))
            fixed.append((at, 3, None, target))
    # the free space between fixed points
    for r in regions:
        r["queue"] = [g for g in r["queue"] if g["id"] not in pinned]
        pts = sorted((f[0], f[0] + f[1]) for f in fixed if r["addr"] <= f[0] < r["end"])
        bins, a = [], r["addr"]
        for lo, hi in pts:
            if lo > a:
                bins.append([a, lo])
            a = max(a, hi)
        if a < r["end"]:
            bins.append([a, r["end"]])
        r["bins"] = bins
    for r in regions:
        r["bins"] = [dict(start=lo, end=hi, groups=[]) for lo, hi in r["bins"]]

    def free(b):
        return b["end"] - b["start"] - sum(g["size"] for g in b["groups"])

    pool = []
    for r in regions:
        q = r["queue"]
        for b in r["bins"]:
            while q and q[0]["size"] <= free(b):
                q[0]["moved"] = False
                b["groups"].append(q.pop(0))
            if free(b) > 0 and (q or pool):
                cands = q + pool
                for i in _fill([g["size"] for g in cands], free(b)):
                    g = cands[i]
                    g["moved"] = True
                    b["groups"].append(g)
                    (q if g in q else pool).remove(g)
        pool += q
    # what is left over goes where room is left, biggest first; a block
    # that fits nowhere takes the place of smaller ones, which go elsewhere
    allbins = [b for r in regions for b in r["bins"]]
    left = []
    for _ in range(10000):
        if not pool:
            break
        pool.sort(key=lambda g: (-g["size"], g["id"]))
        g = pool.pop(0)
        g["moved"] = True
        fit = [b for b in allbins if free(b) >= g["size"]]
        if fit:
            min(fit, key=free)["groups"].append(g)
            continue
        best = None
        for b in allbins:
            small = [x for x in b["groups"] if x["size"] < g["size"]]
            pick = _cover([x["size"] for x in small], g["size"] - free(b))
            if pick is not None:
                out_ = [small[i] for i in pick]
                tot = sum(x["size"] for x in out_)
                if best is None or tot < best[0]:
                    best = (tot, b, out_)
        if best is None:
            left.append(g)
            continue
        _, b, out_ = best
        for x in out_:
            b["groups"].remove(x)
        b["groups"].append(g)
        pool += out_
    left += pool
    if left:
        rooms = [b["end"] - b["start"] for b in allbins]
        every = [g for b in allbins for g in b["groups"]] + left
        key = (tuple(rooms), tuple((g["id"], g["size"]) for g in every))
        if key not in PACKED:       # (each pass of an image asks the same again)
            found = _repack(rooms, every)
            PACKED[key] = found and [[g["id"] for g in gs] for gs in found]
        packed = PACKED[key] and [[groups[i] for i in ids] for ids in PACKED[key]]
        if packed:
            for b, gs in zip(allbins, packed):
                b["groups"], left = gs, []
                for g in gs:
                    g["moved"] = True
    if left and not lenient:
        raise SyntaxError("out of room: %d bytes of code left over, %d bytes free "
                          "in pieces too small (largest block %d bytes)"
                          % (sum(x["size"] for x in left), sum(free(b) for b in allbins),
                             max(x["size"] for x in left)))
    floor = lambda g: ABOVE.get(os.path.normpath(os.path.abspath(seq[g["start"]][2])))
    if ABOVE and not left:
        out = [b["groups"] for b in allbins]
        was = {id(g): i for i, gs in enumerate(out) for g in gs}
        rooms, starts = [b["end"] - b["start"] for b in allbins], [b["start"] for b in allbins]
        key = (tuple(rooms), tuple(tuple((g["id"], g["size"]) for g in gs) for gs in out))
        if key not in RAISED:       # (each pass of an image asks the same again)
            _raise(rooms, starts, out, floor)
            RAISED[key] = [[g["id"] for g in gs] for gs in out]
        out = [[groups[i] for i in ids] for ids in RAISED[key]]
        for i, (b, gs) in enumerate(zip(allbins, out)):
            b["groups"] = gs
            for g in gs:
                g["moved"] = g["moved"] or was[id(g)] != i
    placed = []
    for b in allbins:
        a = b["start"]
        for g in sorted(b["groups"], key=lambda g: g["id"]):
            placed.append((a, g))
            a += g["size"]
    for g in left:
        placed.append((top, g))
        top += g["size"]
    if os.environ.get("ASM_LAYOUT"):
        for b in allbins:
            if free(b):
                print("free: $%04X-$%04X (%d)" % (b["end"] - free(b), b["end"] - 1, free(b)),
                      file=sys.stderr)
    groups_at = [(f[0], f[2]) for f in fixed if f[2] is not None] + placed
    jmps = [(f[0], f[3]) for f in fixed if f[2] is None]
    return groups_at, jmps


def _report_moves(path, seq, info, groups_at, value, out=sys.stderr):
    """Say how many routines the layout took out of source order and how
    many page crossings they pay: a branch to another page (one more cycle
    when taken) or a table that spans a page (one more cycle for an indexed
    read past the boundary). Each one in a file marked .timing (cycle-
    counted code) is a warning; ASM_LAYOUT=1 lists them all."""
    moved = sorted((at, g) for at, g in groups_at if g.get("moved"))
    full = bool(os.environ.get("ASM_LAYOUT"))
    lines, crossings, warned = [], 0, 0
    for at, g in moved:
        name = next((seq[p][0] for p in range(g["start"], g["end"] + 1) if seq[p][0]), "?")
        how = "at its pin" if g["moved"] == "pin" else (
            "out of order" if g["region"] <= at < g["region_end"]
            else "from the $%04X region" % g["region"])
        timed = os.path.normpath(os.path.abspath(seq[g["start"]][2])) in TIMING
        pages = []
        a = at
        for p in range(g["start"], g["end"] + 1):
            if info[p][0] in ("flow", "end") and seq[p][1].split()[0].lower() in BRANCHES:
                arg = seq[p][1].split(None, 1)[1].strip()
                if not arg.startswith("*"):
                    t = value(arg)
                    if (a + 2) >> 8 != t >> 8:
                        pages.append("page crossing: %s at $%04X to $%04X (+1 cycle taken)"
                                     % (seq[p][1].split()[0].lower(), a, t))
            a += info[p][1]
        if g["data"] and at >> 8 != (at + g["size"] - 1) >> 8:
            pages.append("page crossing: the table spans $%04X" % ((at + g["size"]) & 0xFF00))
        crossings += len(pages)
        if full or (timed and pages):
            warned += timed and bool(pages)
            lines.append("  %s$%04X %-14s %3d bytes, %s (%s)" % (
                "WARNING " if timed and pages else "", at, name, g["size"], how,
                os.path.basename(seq[g["start"]][2])))
            lines += ["        " + x for x in pages]
    if moved:
        print("%s: %d routines out of source order, %d page crossings in them%s"
              % (os.path.basename(path), len(moved), crossings,
                 "" if full else " (ASM_LAYOUT=1 lists them)"), file=out)
    for ln in lines:
        print(ln, file=out)


def assemble(path, externs=None, lenient=False, fallback=None, report=False):
    """fallback: names (labels and constants) of images imported with "*";
    a name this image does not define resolves to them. report: list the
    routines the layout moved (see _report_moves)."""
    seq = parse(path)
    local = {lb for lb, _, _ in seq if lb}
    local |= {m.group(1) for _, t, _ in seq for m in [CONST_RE.match(t or "")] if m}
    fallback = {k: v for k, v in (fallback or {}).items() if k not in local}
    info = line_info(seq, fallback)
    groups_at, jmps = _layout(seq, info, lenient)
    labels, items = {}, []
    grouped = set()
    for at, g in groups_at:
        a = at
        for p in range(g["start"], g["end"] + 1):
            grouped.add(p)
            if seq[p][0]:
                if seq[p][0] in labels:
                    raise SyntaxError("label %s defined twice (%s)" % (seq[p][0], seq[p][2]))
                labels[seq[p][0]] = a
            if info[p][0] in ("data", "bitskip", "flow", "end"):
                items.append((a, p))
                a += info[p][1]
    stray = [seq[p][0] for p in range(len(seq)) if seq[p][0] and p not in grouped]
    if stray:
        raise SyntaxError("labels with no code after them: %s" % ", ".join(stray))
    exprs = {m.group(1): m.group(2) for _, t, _ in seq for m in [CONST_RE.match(t or "")] if m}
    busy = set()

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
        if tok in exprs and tok not in busy:
            busy.add(tok)
            try:
                labels[tok] = value(exprs[tok])
            finally:
                busy.discard(tok)
            return labels[tok]
        if externs and tok in externs:
            return externs[tok]
        if tok in fallback:
            return fallback[tok]
        if lenient:
            return UNRESOLVED
        raise KeyError(tok)

    for name in exprs:
        value(name)
    base = min(_org_addr(t) for _, t, _ in seq if t and t.lower().startswith(".org"))
    out = bytearray(8192)
    used = bytearray(8192)

    def put(addr, bs):
        for i, b in enumerate(bs):
            o = addr + i - base
            if not 0 <= o < 8192:
                if lenient:
                    continue
                raise SyntaxError("code runs past the image at $%04X" % (addr + i))
            if used[o] and not lenient:
                raise SyntaxError("code overlaps at $%04X" % (addr + i))
            out[o], used[o] = b, 1

    for at, target in jmps:
        put(at, [0x4C, value(target) & 0xFF, (value(target) >> 8) & 0xFF])
    for addr, p in sorted(items):
        text = seq[p][1]
        parts = text.split(None, 1)
        op = parts[0].lower()
        arg = parts[1] if len(parts) > 1 else None
        if op == ".byte":
            put(addr, [value(v) & 0xFF for v in arg.split(",")])
            continue
        if op == ".word":
            bs = []
            for v in arg.split(","):
                w = value(v)
                bs += [w & 0xFF, (w >> 8) & 0xFF]
            put(addr, bs)
            continue
        if op == ".text":
            put(addr, re.search(r'"([^"]*)"', arg).group(1).encode("ascii"))
            continue
        mode = info[p][3]
        if op not in OPS:
            raise SyntaxError("unknown op %r" % op)
        if op == "jmp" and mode == "ind":
            bs = [0x6C]
        elif op in GRID:
            bs = [GRID[op][mode]]
        else:
            bs = [OPS[op]]
        if mode in ("impl", "acc"):
            pass
        elif mode == "imm":
            bs.append(value(arg.strip()[1:]) & 0xFF)
        elif mode in ("zp", "zpx", "zpy", "izx", "izy"):
            arg = arg.strip()
            if mode in ("izx", "izy"):
                inner = arg[1:arg.index(")")]
            else:
                inner = arg[:-2] if arg.endswith(",x") or arg.endswith(",y") else arg
            bs.append(value(inner) & 0xFF)
        elif mode == "rel":
            if arg.strip().startswith("*"):
                off = value(arg.strip()[1:]) - 1
            else:
                off = value(arg) - (addr + 2)
            if not -128 <= off <= 127 and not lenient:
                raise SyntaxError("branch out of range at $%04X (%s %s)" % (addr, op, arg))
            bs.append(off & 0xFF)
        else:
            arg = arg.strip()
            a2 = arg[1:arg.index(")")] if mode == "ind" else arg
            if a2.endswith(",x") or a2.endswith(",y"):
                a2 = a2[:-2]
            w = value(a2)
            bs += [w & 0xFF, (w >> 8) & 0xFF]
        put(addr, bs)
    if report and not lenient:
        _report_moves(path, seq, info, groups_at, value)
    LAST_LABELS.clear()
    LAST_LABELS.update({k: v for k, v in labels.items() if k in local and k not in exprs})
    LAST_CONSTS.clear()
    LAST_CONSTS.update({k: v for k, v in labels.items() if k in exprs})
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
        return assemble(path, report=True)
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
            assemble(path, ext, fallback=fb, report=True)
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
