"""Guards the address-for-address jump-table/vector contract in src/kernal/kernal.asm."""

import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

JUMP_TABLE = [
    ("SCINIT", 0xFF81), ("IOINIT", 0xFF84), ("RAMTAS", 0xFF87), ("RESTOR", 0xFF8A),
    ("VECTOR", 0xFF8D), ("SETMSG", 0xFF90), ("SECOND", 0xFF93), ("TKSA", 0xFF96),
    ("MEMTOP", 0xFF99), ("MEMBOT", 0xFF9C), ("KEY", 0xFF9F), ("SETNAM", 0xFFA2),
    ("SETLFS", 0xFFA5), ("OPEN", 0xFFA8), ("CLOSE", 0xFFAB), ("CHKIN", 0xFFAE),
    ("CHKOUT", 0xFFB1), ("CLRCHN", 0xFFB4), ("BASIN", 0xFFB7), ("BSOUT", 0xFFBA),
    ("LOAD", 0xFFBD), ("SAVE", 0xFFC0), ("SETTIM", 0xFFC3), ("RDTIM", 0xFFC6),
    ("STOP", 0xFFC9), ("GETIN", 0xFFCC), ("CLALL", 0xFFCF), ("UDTIM", 0xFFD2),
    ("SCREEN", 0xFFD5), ("PLOT", 0xFFD8), ("IOBASE", 0xFFDB), ("SLOT_FFDE", 0xFFDE),
    ("CINT", 0xFFE1),
]

_ORG_RE = re.compile(r"^\s*\.org\s+\$([0-9A-Fa-f]+)")
_ENTRY_RE = re.compile(r"^([A-Z0-9_]+):\s+(?:jmp\s+\w+|rts)\s*$")
_WORD_RE = re.compile(r"^\s*\.word\s+(\w+)")


def _sections(path):
    addr = None
    section = None
    entries = []
    words = []
    with open(path) as f:
        for line in f:
            line = line.split(";")[0]
            m = _ORG_RE.match(line)
            if m:
                addr = int(m.group(1), 16)
                section = addr
                continue
            if section == 0xFF81:
                e = _ENTRY_RE.match(line)
                if e:
                    entries.append((e.group(1), addr))
                    addr += 3
            if section == 0xFFFA:
                w = _WORD_RE.match(line)
                if w:
                    words.append(w.group(1))
    return entries, words


def test_jump_table_addresses():
    entries, _ = _sections(os.path.join(ROOT, "src/kernal/kernal.asm"))
    got = dict(entries)
    for name, addr in JUMP_TABLE:
        assert name in got, "missing jump-table entry %s" % name
        assert got[name] == addr, "%s at $%04X, expected $%04X" % (name, got[name], addr)
    assert len(entries) == len(JUMP_TABLE), "unexpected extra table entries"


def test_vectors():
    _, words = _sections(os.path.join(ROOT, "src/kernal/kernal.asm"))
    assert words == ["nmi_handler", "reset", "irq_handler"], words


def test_basic_entry():
    with open(os.path.join(ROOT, "src/basic/basic.asm")) as f:
        text = f.read()
    assert re.search(r"\.org\s+\$A000", text)
    assert re.search(r"^\s*jmp\s+basic_cold", text, re.MULTILINE)


def test_fp_package_labels():
    with open(os.path.join(ROOT, "src/basic/fp.asm")) as f:
        src = f.read()
    for label in ["fac_norm", "fac_add", "fac_sub", "fac_mul", "fac_div", "fac_cmp", "fac_neg"]:
        assert re.search(r"^%s:" % label, src, re.MULTILINE), "missing %s" % label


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
