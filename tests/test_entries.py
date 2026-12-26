#!/usr/bin/env python3
"""Addresses inside the ROMs that tape and disk loaders call directly, and what
they leave in RAM. Found with the original tapes and disks of the OneLoad64
collection (docs/c64/oneload64-report.md); expected values were observed on the
stock ROMs from outside."""
import os, sys
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import sim6502

KERNAL = os.path.join(ROOT, "build", "synth-kernal.bin")
BASIC = os.path.join(ROOT, "build", "synth-basic.bin")


def call(addr, a=0, x=0, y=0, setup=None, sp=0xF0):
    """Boot, then JSR addr from $C000 with the registers given."""
    cpu, mem = sim6502.boot(KERNAL, BASIC)
    mem[0xC000:0xC006] = bytes([0x20, addr & 0xFF, addr >> 8, 0x4C, 0x03, 0xC0])
    if setup:
        setup(mem)
    cpu.pc, cpu.sp, cpu.a, cpu.x, cpu.y = 0xC000, sp, a, x, y
    cpu.z = int(a == 0)
    for _ in range(100):
        cpu.run(200)
        if cpu.pc == 0xC003:
            break
    assert cpu.pc == 0xC003, "$%04X did not return (pc $%04X)" % (addr, cpu.pc)
    return cpu, mem


def target(rom, addr):
    """Where a chain of JMPs at addr ends."""
    while rom[addr - 0xE000] == 0x4C:
        addr = rom[addr - 0xE000 + 1] | rom[addr - 0xE000 + 2] << 8
    return addr


def test_serial_routines_at_the_stock_addresses():
    rom = open(KERNAL, "rb").read()
    for table, inner in ((0xFFB4, 0xED09), (0xFFB1, 0xED0C), (0xFF93, 0xEDB9),
                         (0xFF96, 0xEDC7), (0xFFA8, 0xEDDD), (0xFFAB, 0xEDEF),
                         (0xFFAE, 0xEDFE), (0xFFA5, 0xEE13)):
        assert target(rom, table) == target(rom, inner), "$%04X" % inner


def test_ciout_keeps_the_byte():
    cpu, mem = call(0xFFA8, a=0x37, x=5, y=9)
    assert (cpu.a, cpu.x, cpu.y) == (0x37, 5, 9)
    assert mem[0x95] == 0x37 and mem[0x94] & 0x80


def test_usr_vector_after_reset():
    _, mem = sim6502.boot(KERNAL, BASIC)
    assert bytes(mem[0x0310:0x0313]) == bytes([0x4C, 0x48, 0xB2])


def test_empty_basic_stack():
    for addr in (0xA67A, 0xA67E):       # the return address goes to the top
        cpu, mem = call(addr, sp=0x80)
        assert cpu.sp == 0xFA, "$%04X: SP $%02X" % (addr, cpu.sp)
        assert mem[0x3E] == 0


def test_end_of_a_program_s_own_loader():
    def setup(mem):
        mem[0xAE], mem[0xAF] = 0x34, 0x12
    cpu, _ = call(0xF5A9, setup=setup)
    assert (cpu.x, cpu.y) == (0x34, 0x12)
    assert not cpu.c


def test_tape_button_sense():
    for port, down in ((0x27, True), (0x37, False)):
        def setup(mem):
            mem[0x01] = port
        cpu, _ = call(0xF82E, setup=setup)
        assert bool(cpu.z) == down


def test_load_parameters():
    # the arguments of LOAD from the statement text: "AB",8,1
    def setup(mem):
        text = b'"AB",8,1\0'
        mem[0xC100:0xC100 + len(text)] = text
        mem[0x7A], mem[0x7B] = 0x00, 0xC1
        mem[0x3A] = 0
    cpu, mem = call(0xE1D4, setup=setup)
    assert (mem[0xB7], mem[0xBA], mem[0xB9]) == (2, 8, 1)
    name = mem[0xBB] | mem[0xBC] << 8
    assert bytes(mem[name:name + 2]) == b"AB"


def test_no_name_is_an_empty_name():
    # LOAD, VERIFY and SAVE alone, whatever A was
    def setup(mem):
        mem[0xC100] = 0
        mem[0x7A], mem[0x7B] = 0x00, 0xC1
        mem[0xB7] = 5
    for a in (0, 1, 2):
        _, mem = call(0xE1D4, a=a, setup=setup)
        assert (mem[0xB7], mem[0xBA], mem[0xB9]) == (0, 1, 0), a


def test_entries_of_single_games():
    # PRINT "X" (flags as from CHRGET); the STOP check between two blocks;
    # the return that loaders put in the error vector
    def setup(mem):
        mem[0xC100:0xC104] = b'"X"\0'
        mem[0x7A], mem[0x7B] = 0x00, 0xC1
    before = sim6502.boot(KERNAL, BASIC)[1]
    at = (before[0xD1] | before[0xD2] << 8) + before[0xD3]
    cpu, mem = call(0xAAA0, a=0x22, setup=setup)
    assert mem[at] == 0x18, "PRINT put $%02X on the screen" % mem[at]
    for addr in (0xA82C, 0xE300, 0xE302):
        call(addr)


def test_multiply_with_the_exponent_already_added():
    # 5 * 0.75: ARG's exponent byte is not looked at
    def setup(mem):
        mem[0x61:0x67] = bytes([0x83, 0xA0, 0, 0, 0, 0])
        mem[0x69:0x6F] = bytes([0x99, 0xC0, 0, 0, 0, 0])
        mem[0x6F] = mem[0x70] = 0
    _, mem = call(0xBA33, a=0x83, setup=setup)
    assert bytes(mem[0x61:0x65]) == bytes([0x82, 0xF0, 0, 0])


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
