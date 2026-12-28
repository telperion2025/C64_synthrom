"""Guards the address-for-address jump-table/vector contract in src/kernal/kernal.asm."""

import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

# The jump table as published: name and address. Programs call these
# addresses, so none may ever move.
JUMP_TABLE = [
    ("CINT", 0xFF81), ("IOINIT", 0xFF84), ("RAMTAS", 0xFF87), ("RESTOR", 0xFF8A),
    ("VECTOR", 0xFF8D), ("SETMSG", 0xFF90), ("SECOND", 0xFF93), ("TKSA", 0xFF96),
    ("MEMTOP", 0xFF99), ("MEMBOT", 0xFF9C), ("SCNKEY", 0xFF9F), ("SETTMO", 0xFFA2),
    ("ACPTR", 0xFFA5), ("CIOUT", 0xFFA8), ("UNTLK", 0xFFAB), ("UNLSN", 0xFFAE),
    ("LISTEN", 0xFFB1), ("TALK", 0xFFB4), ("READST", 0xFFB7), ("SETLFS", 0xFFBA),
    ("SETNAM", 0xFFBD), ("OPEN", 0xFFC0), ("CLOSE", 0xFFC3), ("CHKIN", 0xFFC6),
    ("CHKOUT", 0xFFC9), ("CLRCHN", 0xFFCC), ("CHRIN", 0xFFCF), ("CHROUT", 0xFFD2),
    ("LOAD", 0xFFD5), ("SAVE", 0xFFD8), ("SETTIM", 0xFFDB), ("RDTIM", 0xFFDE),
    ("STOP", 0xFFE1), ("GETIN", 0xFFE4), ("CLALL", 0xFFE7), ("UDTIM", 0xFFEA),
    ("SCREEN", 0xFFED), ("PLOT", 0xFFF0), ("IOBASE", 0xFFF3),
]

# The three kinds of source lines that are looked at: .org, a jump table
# entry, and a .word in the vectors.
_ORG_RE = re.compile(r"^\s*\.org\s+\$([0-9A-Fa-f]+)")
_ENTRY_RE = re.compile(r"^([A-Z0-9_]+):\s+(?:jmp\s+\S+|rts)\s*$")
_WORD_RE = re.compile(r"^\s*\.word\s+(\w+)")


# Read the source: the entries after .org $FF81 with their addresses (3 bytes
# each) and the words after .org $FFFA.
def _sections(path):
    addr = None
    section = None
    entries = []
    words = []
    with open(path) as f:
        for line in f:
            line = line.split(";")[0]  # without the comment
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


# The three hardware vectors: NMI, RESET, IRQ.
def test_vectors():
    _, words = _sections(os.path.join(ROOT, "src/kernal/kernal.asm"))
    assert words == ["nmi_entry", "reset", "irq_entry"], words


# What each vector at $0314-$0333 is set to by RESTOR: a label, or the address
# as a number where the stock ROM has the routine there.
VEC_DEFAULTS = [
    ("irq_main", 0x0314), ("$FE66", 0x0316), ("$FE47", 0x0318),
    ("$F34A", 0x031A), ("$F291", 0x031C), ("$F20E", 0x031E),
    ("$F250", 0x0320), ("$F333", 0x0322), ("$F157", 0x0324),
    ("$F1CA", 0x0326), ("do_stop", 0x0328), ("do_getin", 0x032A),
    ("$F32F", 0x032C), ("$FE66", 0x032E), ("$F4A5", 0x0330),
    ("$F5ED", 0x0332),
]


# The table in the source has these entries in this order.
def test_vec_defaults_reference():
    with open(os.path.join(ROOT, "src/kernal/kernal.asm")) as f:
        src = f.read()
    start = src.index("vec_defaults:")
    end = src.index("do_restor:")
    words = re.findall(r"\.word\s+([^\n]+)", src[start:end])
    got = [w.strip() for line in words for w in line.split(",")]
    assert got == [name for name, _ in VEC_DEFAULTS], got


# The interrupt entries are at the addresses programs use, and the code has no
# 65C02 instruction in it.
def test_irq_roles():
    with open(os.path.join(ROOT, "src/kernal/kernal.asm")) as f:
        src = f.read()
    assert re.search(r"\.org\s+\$FF48\nirq_entry:", src)
    assert re.search(r"\.org\s+\$EA31\nirq_main:", src)
    assert re.search(r"\.org\s+\$EA81\nirq_exit:", src)
    assert "ply" not in src and "plx" not in src


# The first bytes of the BASIC ROM: cold start, warm start, CBMBASIC; and the
# KERNAL goes through them.
def test_basic_entry():
    with open(os.path.join(ROOT, "src/basic/basic.asm")) as f:
        text = f.read()
    assert re.search(r"\.org\s+\$A000", text)
    assert re.search(r'\.text\s+"CBMBASIC"', text)
    import subprocess
    subprocess.run([sys.executable, "tools/asm6502.py", "src/basic/basic.asm",
                    "-o", "/tmp/synth-basic-entry.bin"], cwd=ROOT, check=True)
    img = open("/tmp/synth-basic-entry.bin", "rb").read()
    cold = img[0] | (img[1] << 8)
    warm = img[2] | (img[3] << 8)
    # programs jump through these, and to the addresses themselves
    assert (cold, warm) == (0xE394, 0xE37B)
    assert img[4:12] == b"CBMBASIC"
    with open(os.path.join(ROOT, "src/kernal/kernal.asm")) as f:
        ktext = f.read()
    assert re.search(r"jmp\s+\(\$A000\)", ktext)
    assert re.search(r"jmp\s+\(\$A002\)", ktext)


# The routines of the float package are there under their names.
def test_fp_package_labels():
    src = "".join(open(os.path.join(ROOT, "src/basic", f)).read()
                  for f in ("fp.asm", "fp_io.asm", "fp_fin.asm", "fp_fout.asm", "fp_const.asm", "basic.asm", "eval.asm"))
    for label in ["fp_norm", "fp_add", "fp_submem", "fp_mul", "fp_div", "fp_cmpmem", "fp_neg",
                  "fp_ldfac", "fp_stfac", "fp_int", "fp_fout", "fp_fin"]:
        assert re.search(r"^%s:" % label, src, re.MULTILINE), "missing %s" % label


# The same for tape, RS-232, clock and VECTOR.
def test_m45_labels():
    src = "".join(open(os.path.join(ROOT, p)).read() for p in [
        "src/kernal/kernal.asm", "src/kernal/tape.asm", "src/kernal/rs232.asm",
        "src/kernal/clock.asm", "src/kernal/iec.asm"])
    for label in ["tape_read_pulse", "tape_save", "tape_load", "do_plot",
                  "do_vector", "rs232_open", "rs232_close", "rs232_out", "rs232_in",
                  "nmi_handler", "pal_detect"]:
        assert re.search(r"^%s:" % label, src, re.MULTILINE), "missing %s" % label


# Both images assemble, have the right size, and the jump table has a jump (or
# RTS) at every entry.
def test_assembled_images():
    import subprocess
    subprocess.run([sys.executable, "tools/asm6502.py", "src/kernal/kernal.asm",
                    "-o", "/tmp/synth-kernal.bin"], cwd=ROOT, check=True)
    subprocess.run([sys.executable, "tools/asm6502.py", "src/basic/basic.asm",
                    "-o", "/tmp/synth-basic.bin"], cwd=ROOT, check=True)
    k = open("/tmp/synth-kernal.bin", "rb").read()
    b = open("/tmp/synth-basic.bin", "rb").read()
    assert len(k) == 8192 and len(b) == 8192
    assert k[0xFF80 - 0xE000] == 0x03  # the KERNAL's version byte
    for i, (_, addr) in enumerate(JUMP_TABLE):
        # JMP, JMP () or RTS
        assert k[addr - 0xE000] in (0x4C, 0x6C, 0x60), "bad opcode at $%04X" % addr
    assert k[0xFFD2 - 0xE000:0xFFD2 - 0xE000 + 3] == bytes([0x6C, 0x26, 0x03])  # CHROUT: JMP ($0326)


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
