"""Cross-check sim6502 and asm6502 opcode tables against the published
NMOS 6502 official opcode matrix (fixed reference values, not derived
from either tool)."""

import os
import sys

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

import asm6502
import sim6502

# Canonical official 6502 opcode matrix: mnemonic -> {mode: opcode}.
# Modes: imm zp zpx zpy abs abx aby izx izy acc impl rel ind
REFERENCE = {
    "adc": {"imm": 0x69, "zp": 0x65, "zpx": 0x75, "abs": 0x6D, "abx": 0x7D, "aby": 0x79, "izx": 0x61, "izy": 0x71},
    "and": {"imm": 0x29, "zp": 0x25, "zpx": 0x35, "abs": 0x2D, "abx": 0x3D, "aby": 0x39, "izx": 0x21, "izy": 0x31},
    "asl": {"acc": 0x0A, "zp": 0x06, "zpx": 0x16, "abs": 0x0E, "abx": 0x1E},
    "bcc": {"rel": 0x90}, "bcs": {"rel": 0xB0}, "beq": {"rel": 0xF0}, "bmi": {"rel": 0x30},
    "bne": {"rel": 0xD0}, "bpl": {"rel": 0x10}, "bvc": {"rel": 0x50}, "bvs": {"rel": 0x70},
    "bit": {"zp": 0x24, "abs": 0x2C},
    "brk": {"impl": 0x00},
    "clc": {"impl": 0x18}, "cld": {"impl": 0xD8}, "cli": {"impl": 0x58}, "clv": {"impl": 0xB8},
    "sec": {"impl": 0x38}, "sed": {"impl": 0xF8}, "sei": {"impl": 0x78},
    "cmp": {"imm": 0xC9, "zp": 0xC5, "zpx": 0xD5, "abs": 0xCD, "abx": 0xDD, "aby": 0xD9, "izx": 0xC1, "izy": 0xD1},
    "cpx": {"imm": 0xE0, "zp": 0xE4, "abs": 0xEC},
    "cpy": {"imm": 0xC0, "zp": 0xC4, "abs": 0xCC},
    "dec": {"zp": 0xC6, "zpx": 0xD6, "abs": 0xCE, "abx": 0xDE},
    "dex": {"impl": 0xCA}, "dey": {"impl": 0x88},
    "eor": {"imm": 0x49, "zp": 0x45, "zpx": 0x55, "abs": 0x4D, "abx": 0x5D, "aby": 0x59, "izx": 0x41, "izy": 0x51},
    "inc": {"zp": 0xE6, "zpx": 0xF6, "abs": 0xEE, "abx": 0xFE},
    "inx": {"impl": 0xE8}, "iny": {"impl": 0xC8},
    "jmp": {"abs": 0x4C, "ind": 0x6C},
    "jsr": {"abs": 0x20},
    "lda": {"imm": 0xA9, "zp": 0xA5, "zpx": 0xB5, "abs": 0xAD, "abx": 0xBD, "aby": 0xB9, "izx": 0xA1, "izy": 0xB1},
    "ldx": {"imm": 0xA2, "zp": 0xA6, "zpy": 0xB6, "abs": 0xAE, "aby": 0xBE},
    "ldy": {"imm": 0xA0, "zp": 0xA4, "zpx": 0xB4, "abs": 0xAC, "abx": 0xBC},
    "lsr": {"acc": 0x4A, "zp": 0x46, "zpx": 0x56, "abs": 0x4E, "abx": 0x5E},
    "nop": {"impl": 0xEA},
    "ora": {"imm": 0x09, "zp": 0x05, "zpx": 0x15, "abs": 0x0D, "abx": 0x1D, "aby": 0x19, "izx": 0x01, "izy": 0x11},
    "pha": {"impl": 0x48}, "php": {"impl": 0x08}, "pla": {"impl": 0x68}, "plp": {"impl": 0x28},
    "rol": {"acc": 0x2A, "zp": 0x26, "zpx": 0x36, "abs": 0x2E, "abx": 0x3E},
    "ror": {"acc": 0x6A, "zp": 0x66, "zpx": 0x76, "abs": 0x6E, "abx": 0x7E},
    "rti": {"impl": 0x40}, "rts": {"impl": 0x60},
    "sbc": {"imm": 0xE9, "zp": 0xE5, "zpx": 0xF5, "abs": 0xED, "abx": 0xFD, "aby": 0xF9, "izx": 0xE1, "izy": 0xF1},
    "sta": {"zp": 0x85, "zpx": 0x95, "abs": 0x8D, "abx": 0x9D, "aby": 0x99, "izx": 0x81, "izy": 0x91},
    "stx": {"zp": 0x86, "zpy": 0x96, "abs": 0x8E},
    "sty": {"zp": 0x84, "zpx": 0x94, "abs": 0x8C},
    "tax": {"impl": 0xAA}, "tay": {"impl": 0xA8}, "tsx": {"impl": 0xBA},
    "txa": {"impl": 0x8A}, "txs": {"impl": 0x9A}, "tya": {"impl": 0x98},
}

# Opcodes the simulator executes inline in step() rather than via OP_MODES.
SIM_INLINE = {0x00, 0xEA, 0x4C, 0x6C, 0x20, 0x60, 0x40, 0x48, 0x68, 0x08, 0x28,
              0xAA, 0xA8, 0x8A, 0x98, 0xBA, 0x9A,
              0x90, 0xB0, 0xF0, 0xD0, 0x30, 0x10, 0x50, 0x70,
              0x18, 0x38, 0x58, 0x78, 0xB8, 0xD8, 0xF8,
              0xE8, 0xC8, 0xCA, 0x88}

# The modes have the same names in both tables; this list says so for each.
SIM_MODE_NAMES = {"imm": "imm", "zp": "zp", "zpx": "zpx", "zpy": "zpy",
                  "abs": "abs", "abx": "abx", "aby": "aby",
                  "izx": "izx", "izy": "izy", "acc": "acc", "impl": "impl"}


# {opcode: (mnemonic, mode)}; no opcode may stand for two instructions.
def all_reference_opcodes():
    out = {}
    for mn, modes in REFERENCE.items():
        for mode, op in modes.items():
            assert op not in out, "duplicate opcode $%02X" % op
            out[op] = (mn, mode)
    return out


# The simulator reads operands the right way for every opcode.
def test_sim_modes_match_reference():
    ref = all_reference_opcodes()
    for op, (mn, mode) in ref.items():
        if op in SIM_INLINE:
            continue
        assert op in sim6502.OP_MODES, "sim missing $%02X (%s %s)" % (op, mn, mode)
        assert sim6502.OP_MODES[op] == SIM_MODE_NAMES[mode], \
            "sim $%02X: got %s, want %s (%s)" % (op, sim6502.OP_MODES[op], mode, mn)


# And it knows all the official opcodes and no others.
def test_sim_covers_exactly_the_official_set():
    ref = all_reference_opcodes()
    handled = set(sim6502.OP_MODES) | SIM_INLINE
    assert handled == set(ref), \
        "sim handles non-official or misses official opcodes: %s" % \
        sorted(hex(o) for o in handled ^ set(ref))


# The four that are easily mixed up: LDX goes with Y, LDY with X.
def test_sim_late_indexed_modes():
    assert sim6502.OP_MODES[0xB6] == "zpy"   # LDX zp,Y
    assert sim6502.OP_MODES[0xB4] == "zpx"   # LDY zp,X
    assert sim6502.OP_MODES[0xBC] == "abx"   # LDY abs,X
    assert sim6502.OP_MODES[0xBE] == "aby"   # LDX abs,Y


# The bits of the status byte that are not real flags.
def test_sim_pushed_status_has_b_flag():
    cpu = sim6502.CPU(bytearray(65536))
    f = cpu.flags()
    assert f & 0x10, "B flag (bit 4) must be set in pushed status"
    assert f & 0x20 and f & 0x08, "bits 5 and 3 are always set when pushed"


# The assembler's table for instructions with several modes.
def test_assembler_grid_matches_reference():
    for mn, modes in REFERENCE.items():
        for mode, op in modes.items():
            if mn in asm6502.GRID and mode in asm6502.GRID[mn]:
                assert asm6502.GRID[mn][mode] == op, \
                    "asm %s %s: got $%02X want $%02X" % (mn, mode, asm6502.GRID[mn][mode], op)


# The assembler's one-byte instructions, shifts on A and branches.
def test_assembler_implied_matches_reference():
    for mn, modes in REFERENCE.items():
        for mode, op in modes.items():
            if mode == "impl" and mn in asm6502.OPS:
                assert asm6502.OPS[mn] == op, \
                    "asm %s: got $%02X want $%02X" % (mn, asm6502.OPS[mn], op)
            if mode == "acc":
                assert mn in asm6502.ACC_OPS and asm6502.GRID[mn]["acc"] == op, \
                    "asm %s acc: want $%02X" % (mn, op)
            if mode == "rel":
                assert mn in asm6502.BRANCHES and asm6502.OPS[mn] == op, \
                    "asm %s rel: got $%02X want $%02X" % (mn, asm6502.OPS.get(mn), op)


# The remaining ones that have an immediate or absolute form.
def test_assembler_derived_imm_abs_match_reference():
    for mn, modes in REFERENCE.items():
        for mode in ("imm", "abs"):
            if mode in modes and mn in asm6502.GRID and mode in asm6502.GRID[mn]:
                continue
            if mode in modes and mn in asm6502.OPS:
                assert asm6502.OPS[mn] == modes[mode], \
                    "asm %s %s: got $%02X want $%02X" % (mn, mode, asm6502.OPS[mn], modes[mode])


TESTS = [v for k, v in sorted(globals().items()) if k.startswith("test_")]

# Run every function here whose name starts with test_, in the order of the
# names, and count the failures. The exit code is 1 when one failed, which
# stops make.
if __name__ == "__main__":
    failed = 0
    for t in TESTS:
        try:
            t()
            print("ok   %s" % t.__name__)
        except AssertionError as e:
            failed += 1
            print("FAIL %s: %s" % (t.__name__, e))
    print("%d/%d passed" % (len(TESTS) - failed, len(TESTS)))
    sys.exit(1 if failed else 0)
