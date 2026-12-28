#!/usr/bin/env python3
"""PETSCII screen output through CHROUT ($FFD2) on the built KERNAL, run in
the house simulator. Expected values are PETSCII / screen-code facts from the
Programmer's Reference Guide and User's Guide (quote mode, INST, the
character-set codes), written out by hand."""
import os, sys
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
# The modules under test are in tools/.
sys.path.insert(0, os.path.join(ROOT, "tools"))
import sim6502

KERNAL = os.path.join(ROOT, "build", "synth-kernal.bin")
BASIC = os.path.join(ROOT, "build", "synth-basic.bin")


def chrout(codes):
    """Boot, clear the screen, print codes; return (row 0 screen codes, mem)."""
    cpu, mem = sim6502.boot(KERNAL, BASIC)
    prog = []
    for c in [0x93] + list(codes):  # $93 first: clear the screen
        prog += [0xA9, c, 0x20, 0xD2, 0xFF]          # LDA #c / JSR CHROUT
    end = 0xC000 + len(prog)
    prog += [0x4C, end & 0xFF, end >> 8]             # JMP * (stop here)
    mem[0xC000:0xC000 + len(prog)] = bytes(prog)
    cpu.pc = 0xC000
    for _ in range(400):
        cpu.run(1000)
        if cpu.pc == end:
            break
    assert cpu.pc == end, "CHROUT did not return (pc $%04X)" % cpu.pc
    return list(mem[0x0400:0x0428]), mem  # the first screen row


# PETSCII codes of plain text.
def s(text):
    return [ord(c) for c in text]


# After a quote, control codes are shown instead of carried out.
def test_quote_mode_shows_clear_as_reversed_heart():
    row, _ = chrout(s('"') + [0x93] + s('"'))
    assert row[:3] == [0x22, 0xD3, 0x22]


def test_quote_mode_shows_low_codes_reversed():
    # cursor right ($1D) -> reversed ']' (screen $1D + $80); RVS ON ($12) -> reversed R
    row, _ = chrout(s('"') + [0x1D, 0x12])
    assert row[:3] == [0x22, 0x9D, 0x92]


# The second quote ends quote mode: cursor right moves again.
def test_quote_mode_ends_and_codes_act_again():
    row, mem = chrout(s('"A"') + [0x1D] + s("B"))
    assert row[:5] == [0x22, 0x01, 0x22, 0x20, 0x02]


# DEL is the exception: it deletes also in quote mode.
def test_del_works_in_quote_mode():
    row, _ = chrout(s('"AB') + [0x14])
    assert row[:3] == [0x22, 0x01, 0x20]


def test_insert_opens_a_gap_and_shows_controls():
    # ABC, two cursor-lefts, INST: A _ B C; the next control code fills the gap reversed
    row, mem = chrout(s("ABC") + [0x9D, 0x9D, 0x94])
    assert row[:4] == [0x01, 0x20, 0x02, 0x03]
    assert mem[0xD8] == 1                            # INSRT: one pending insert
    row, mem = chrout(s("ABC") + [0x9D, 0x9D, 0x94, 0x05])
    assert row[:4] == [0x01, 0x85, 0x02, 0x03]       # CHR$(5) shown as reversed E
    assert mem[0xD8] == 0


# CHR$(14) lower case, CHR$(142) upper case and graphics.
def test_charset_codes_switch_d018():
    _, mem = chrout([0x0E])
    assert mem[0xD018] & 0x02
    _, mem = chrout([0x0E, 0x8E])
    assert not mem[0xD018] & 0x02


# CHR$(8) locks SHIFT + C=, CHR$(9) frees it.
def test_shift_cbm_lock_codes():
    _, mem = chrout([0x08])
    assert mem[0x0291] == 0x80
    _, mem = chrout([0x08, 0x09])
    assert mem[0x0291] == 0x00


def test_shifted_and_graphics_codes():
    # $C1 -> $41, $A0-$BF -> $60-$7F, $FF (pi) -> $5E, $60-$7F -> $40-$5F
    row, _ = chrout([0xC1, 0xA0, 0xBF, 0xFF, 0x61])
    assert row[:5] == [0x41, 0x60, 0x7F, 0x5E, 0x41]


# Keyboard matrix positions (column = $DC00 bit, row = $DC01 bit), PRG.
KEY = {"A": (1, 2), "K": (4, 5), "Q": (7, 6), "1": (7, 0), "9": (4, 0),
       "+": (5, 0), "SPACE": (7, 4), "LSHIFT": (1, 7), "CBM": (7, 5), "CTRL": (7, 2), "LARROW": (7, 1),
       "STOP": (7, 7), "RSHIFT": (6, 4)}


class MatrixCPU(sim6502.CPU):
    """The simulator with CIA 1 port B answering for a set of held keys."""
    held = ()

    def rd(self, a):
        a &= 0xFFFF
        if a == 0xDC01:
            cols = self.mem[0xDC00]  # the columns the ROM has selected (low bits)
            v = 0xFF
            for k in self.held:
                c, r = KEY[k]
                if not cols & (1 << c):  # this key's column is selected
                    v &= ~(1 << r) & 0xFF  # so its row reads as 0
            return v
        return self.mem[a]


# d018: which character set is on; mode: the SHIFT + C= lock ($0291).
def scan(*keys, d018=None, mode=0):
    """Run SCNKEY ($FF9F) once with keys held; return (buffer, mem)."""
    _, mem = sim6502.boot(KERNAL, BASIC)
    cpu = MatrixCPU(mem)
    mem[0xC6] = 0
    mem[0x0291] = mode
    if d018 is not None:
        mem[0xD018] = d018
    mem[0xC000:0xC006] = bytes([0x20, 0x9F, 0xFF, 0x4C, 0x03, 0xC0])  # JSR SCNKEY / JMP *
    cpu.pc, cpu.sp = 0xC000, 0xF0
    cpu.held = keys
    cpu.run(5000)
    assert cpu.pc == 0xC003, "SCNKEY did not return"
    return list(mem[0x0277:0x0277 + mem[0xC6]]), mem  # the keys that got into the buffer


def test_stop_key_with_shift_is_not_stop():
    """SHIFT + RUN/STOP starts a LOAD, which STOP would break off again."""
    for keys, down in ((("STOP",), True), ((), False),
                       (("LSHIFT", "STOP"), False), (("RSHIFT", "STOP"), False)):
        _, mem = sim6502.boot(KERNAL, BASIC)
        cpu = MatrixCPU(mem)
        # JSR UDTIM / JSR STOP / JMP *
        mem[0xC000:0xC009] = bytes([0x20, 0xEA, 0xFF, 0x20, 0xE1, 0xFF, 0x4C, 0x06, 0xC0])
        mem[0xDC00] = 0x7F  # column 7 selected, where STOP is
        cpu.pc, cpu.sp = 0xC000, 0xF0
        cpu.held = keys
        cpu.run(5000)
        assert cpu.pc == 0xC006
        assert (mem[0x91] == 0x7F) == down, keys
        assert mem[0xDC00] == 0x7F, "column 7 no longer selected"


# A letter alone and with SHIFT.
def test_plain_and_shifted_keys():
    assert scan("A")[0] == [0x41]
    assert scan("LSHIFT", "A")[0] == [0xC1]


def test_cbm_key_gives_left_graphics():
    # User's Guide key caps: C=+K left half block ($A1), C=+A ($B0), C=++ ($A6)
    assert scan("CBM", "K")[0] == [0xA1]
    assert scan("CBM", "A")[0] == [0xB0]
    assert scan("CBM", "+")[0] == [0xA6]
    assert scan("CBM", "SPACE")[0] == [0xA0]
    assert scan("CBM", "1")[0] == [0x81]           # orange


def test_ctrl_key_colours_rvs_and_letters():
    assert scan("CTRL", "1")[0] == [0x90]          # black
    assert scan("CTRL", "9")[0] == [0x12]          # RVS ON
    assert scan("CTRL", "A")[0] == [0x01]
    assert scan("CTRL", "Q")[0] == [0x11]          # cursor down
    assert scan("CTRL", "LARROW")[0] == [0x06]     # (Grandmaster Chess)


def test_shift_cbm_switches_character_set():
    _, mem = scan("LSHIFT", "CBM", d018=0x15)
    assert mem[0xD018] == 0x17  # upper case to lower case
    _, mem = scan("LSHIFT", "CBM", d018=0x17)
    assert mem[0xD018] == 0x15  # and back
    _, mem = scan("LSHIFT", "CBM", d018=0x15, mode=0x80)   # locked by CHR$(8)
    assert mem[0xD018] == 0x15


# Run every function here whose name starts with test_, in the order of the
# names, and count the failures. The exit code is 1 when one failed, which
# stops make.
if __name__ == "__main__":
    tests = [(n, f) for n, f in sorted(globals().items()) if n.startswith("test_")]
    bad = 0
    for n, f in tests:
        try:
            f(); print("ok  ", n)
        except AssertionError as e:
            bad += 1; print("FAIL", n, e)
    print("%d/%d passed" % (len(tests) - bad, len(tests)))
    sys.exit(1 if bad else 0)
