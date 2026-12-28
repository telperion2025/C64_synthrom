#!/usr/bin/env python3
"""Addresses inside the ROMs that tape and disk loaders call directly, and what
they leave in RAM. Found with the original tapes and disks of the OneLoad64
collection (docs/c64/oneload64-report.md); expected values were observed on the
stock ROMs from outside."""
import os, sys
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
# The modules under test are in tools/.
sys.path.insert(0, os.path.join(ROOT, "tools"))
import sim6502

KERNAL = os.path.join(ROOT, "build", "synth-kernal.bin")
BASIC = os.path.join(ROOT, "build", "synth-basic.bin")


# Boot takes the machine to READY.; the call is then made from a small
# program: JSR addr, and a JMP to itself at $C003 that shows it has come back.
# setup(mem) can prepare memory first.
def call(addr, a=0, x=0, y=0, setup=None, sp=0xF0):
    """Boot, then JSR addr from $C000 with the registers given."""
    cpu, mem = sim6502.boot(KERNAL, BASIC)
    mem[0xC000:0xC006] = bytes([0x20, addr & 0xFF, addr >> 8, 0x4C, 0x03, 0xC0])
    if setup:
        setup(mem)
    cpu.pc, cpu.sp, cpu.a, cpu.x, cpu.y = 0xC000, sp, a, x, y
    cpu.z = int(a == 0)  # so that a caller's flags fit its A
    for _ in range(100):  # at most 20,000 instructions
        cpu.run(200)
        if cpu.pc == 0xC003:
            break
    assert cpu.pc == 0xC003, "$%04X did not return (pc $%04X)" % (addr, cpu.pc)
    return cpu, mem


def target(rom, addr):
    """Where a chain of JMPs at addr ends."""
    while addr >= 0xE000 and rom[addr - 0xE000] == 0x4C:
        addr = rom[addr - 0xE000 + 1] | rom[addr - 0xE000 + 2] << 8
    return addr


# The published inner address of each serial routine leads to the same code as
# its jump table entry.
def test_serial_routines_at_the_stock_addresses():
    rom = open(KERNAL, "rb").read()
    for table, inner in ((0xFFB4, 0xED09), (0xFFB1, 0xED0C), (0xFF93, 0xEDB9),
                         (0xFF96, 0xEDC7), (0xFFA8, 0xEDDD), (0xFFAB, 0xEDEF),
                         (0xFFAE, 0xEDFE), (0xFFA5, 0xEE13)):
        assert target(rom, table) == target(rom, inner), "$%04X" % inner


# CIOUT changes no register. The byte waits in $95, and bit 7 of $94 says that
# there is one.
def test_ciout_keeps_the_byte():
    cpu, mem = call(0xFFA8, a=0x37, x=5, y=9)
    assert (cpu.a, cpu.x, cpu.y) == (0x37, 5, 9)
    assert mem[0x95] == 0x37 and mem[0x94] & 0x80


# USR starts as a jump to ?ILLEGAL QUANTITY ($B248).
def test_usr_vector_after_reset():
    _, mem = sim6502.boot(KERNAL, BASIC)
    assert bytes(mem[0x0310:0x0313]) == bytes([0x4C, 0x48, 0xB2])


# These set the stack pointer to the start value and still return.
def test_empty_basic_stack():
    for addr in (0xA67A, 0xA67E):       # the return address goes to the top
        cpu, mem = call(addr, sp=0x80)
        assert cpu.sp == 0xFA, "$%04X: SP $%02X" % (addr, cpu.sp)
        assert mem[0x3E] == 0  # CONT is not possible after it


# The end of LOAD: X and Y get the end address, and carry is clear.
def test_end_of_a_program_s_own_loader():
    def setup(mem):
        mem[0xAE], mem[0xAF] = 0x34, 0x12
    cpu, _ = call(0xF5A9, setup=setup)
    assert (cpu.x, cpu.y) == (0x34, 0x12)
    assert not cpu.c


# $01 bit 4 is the button line: 0 means a button is down, and then Z is set.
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
        mem[0x3A] = 0  # not in direct mode
    cpu, mem = call(0xE1D4, setup=setup)
    assert (mem[0xB7], mem[0xBA], mem[0xB9]) == (2, 8, 1)  # length, device, secondary address
    name = mem[0xBB] | mem[0xBC] << 8
    assert bytes(mem[name:name + 2]) == b"AB"


def test_no_name_is_an_empty_name():
    # LOAD, VERIFY and SAVE alone, whatever A was
    def setup(mem):
        # Default values: no name, device 1, secondary address 0.
        mem[0xC100] = 0
        mem[0x7A], mem[0x7B] = 0x00, 0xC1
        mem[0xB7] = 5  # an old length that has to go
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
    # The cursor's place on the screen before the call.
    at = (before[0xD1] | before[0xD2] << 8) + before[0xD3]
    cpu, mem = call(0xAAA0, a=0x22, setup=setup)
    assert mem[at] == 0x18, "PRINT put $%02X on the screen" % mem[at]  # screen code of X
    for addr in (0xA82C, 0xE300, 0xE302):
        call(addr)


def test_multiply_with_the_exponent_already_added():
    # 5 * 0.75: ARG's exponent byte is not looked at
    def setup(mem):
        # FAC = 5 and ARG = 1.5 with a wrong exponent; the sum of the
        # exponents ($83) comes in A.
        mem[0x61:0x67] = bytes([0x83, 0xA0, 0, 0, 0, 0])
        mem[0x69:0x6F] = bytes([0x99, 0xC0, 0, 0, 0, 0])
        mem[0x6F] = mem[0x70] = 0
    _, mem = call(0xBA33, a=0x83, setup=setup)
    assert bytes(mem[0x61:0x65]) == bytes([0x82, 0xF0, 0, 0])  # 3.75


def text(t, **zp):
    """A setup for call(): t at $C100 with TXTPTR on it, and zero page bytes."""
    def setup(mem):
        mem[0xC100:0xC100 + len(t) + 1] = t + b"\0"
        mem[0x7A], mem[0x7B] = 0x00, 0xC1
        # The names are z and the address in hex: z28=1 stores 1 at $28.
        for a, v in zp.items():
            mem[int(a[1:], 16)] = v
    return setup


def test_bytes_for_extensions():
    assert call(0xB7F4, setup=text(b"200:"))[0].x == 200    # a byte
    assert call(0xB7F1, setup=text(b",39:"))[0].x == 39     # a comma, a byte
    cpu, mem = call(0xB7EB, setup=text(b"1024,7:"))         # address, byte
    assert (mem[0x14] | mem[0x15] << 8, cpu.x) == (1024, 7)


def test_16_bit_multiply():
    # X (low) / Y (high) = $28/$29 * $71/$72
    for a, b in ((1000, 40), (3, 5), (65535, 1), (0, 7)):
        cpu, _ = call(0xB357, setup=text(b"", z28=a & 255, z29=a >> 8,
                                         z71=b & 255, z72=b >> 8))
        assert cpu.x | cpu.y << 8 == a * b, (a, b)


# $E0BE with any FAC gives the same number and seed as RND(1).
def test_next_random_number_without_the_sign_test():
    _, one = call(0xE097, a=1, setup=text(b"", z61=0x81, z62=0x80))
    _, two = call(0xE0BE, setup=text(b"", z61=0, z66=0xFF))
    assert one[0x8B:0x90] == two[0x8B:0x90] and one[0x61:0x66] == two[0x61:0x66]


def test_then_calls_chrgot_where_extensions_expect_it():
    rom = open(BASIC, "rb").read()
    # JSR $0079 (CHRGOT) at $A940.
    assert rom[0x0940:0x0943] == bytes([0x20, 0x79, 0x00])


def test_chrout_and_getin_stay_above_the_basic_part():
    # one game has its own code in the RAM at $E000-$E3FF, with the KERNAL's
    # copy above it, and prints and reads keys; another (Atomino) also sets up
    # the vectors and the screen, closes files and takes interrupts
    for addr in (0xFFD2, 0xFFE4, 0xFF9F, 0xFFEA, 0xFFE1, 0xFF8A, 0xFFE7, 0xFF81,
                 label("tape_irq_motor")):
        cpu, mem = sim6502.boot(KERNAL, BASIC)
        # $02 stops the simulator: any use of that memory shows
        mem[0xE000:0xE400] = bytes([0x02]) * 0x400
        mem[0xC000:0xC006] = bytes([0x20, addr & 0xFF, addr >> 8, 0x4C, 0x03, 0xC0])
        cpu.pc, cpu.sp, cpu.a = 0xC000, 0xF0, 0x41
        for _ in range(100):
            cpu.run(200)
            if cpu.pc == 0xC003:
                break
        assert cpu.pc == 0xC003, "$%04X" % addr


def label(name, rom="kernal"):
    for line in open(os.path.join(ROOT, "build", "synth-%s.lbl" % rom)):
        addr, n = line.split()[:2]
        if n == name:
            return int(addr, 16)
    raise KeyError(name)


def test_stop_call_of_the_serial_load():
    # disk loaders that decode the file in the STOP call: A = 0, Z set, C clear,
    # X = the byte that was just stored
    def setup(mem):
        # The routine that receives a byte is replaced: INC $CFF0, LDA $CFF0,
        # CLC, RTS, so the bytes are $71, $72 and so on.
        rx = label("iec_acptr")
        mem[rx:rx + 9] = bytes([0xEE, 0xF0, 0xCF, 0xAD, 0xF0, 0xCF, 0x18, 0x60, 0])
        hook = bytes([
            0x08, 0x48, 0xAC, 0xF1, 0xCF,           # PHP PHA LDY $CFF1
            0x8A, 0x99, 0x00, 0xCD,                 # TXA STA $CD00,Y
            0x68, 0x99, 0x00, 0xCE,                 # PLA STA $CE00,Y
            0x68, 0x99, 0x00, 0xCF,                 # PLA STA $CF00,Y (flags)
            0xEE, 0xF1, 0xCF, 0xC0, 0x05,           # INC $CFF1 CPY #5
            0xD0, 0x04, 0xA9, 0x40, 0x85, 0x90,     # after six bytes: end of file
            0x60])
        mem[0xCF80:0xCF80 + len(hook)] = hook
        mem[0xCFF0], mem[0xCFF1] = 0x70, 0
        mem[label("load_end")] = 0x60  # RTS: end there
        mem[0x0328], mem[0x0329] = 0x80, 0xCF  # the STOP vector points at the hook
        mem[0x90] = mem[0x93] = 0
        mem[0xAE], mem[0xAF] = 0x26, 0x20       # (also at $2029)
    # (Entry 0 is the call before the first byte, when X holds nothing yet.)
    cpu, mem = call(label("load_data"), setup=setup)
    for i in range(1, 6):
        assert mem[0xCD00 + i] == 0x70 + i, "X = $%02X" % mem[0xCD00 + i]
        assert mem[0xCE00 + i] == 0 and mem[0xCF00 + i] & 3 == 2, "A and flags"
    assert bytes(mem[0x2026:0x202B]) == bytes(range(0x71, 0x76))


def test_acknowledge_is_polled_in_a_tight_loop():
    # A drive that has no use for a byte under ATN holds DATA for some 60 us
    # only (Bazooka Bill, Stealth): 11 cycles a turn, for about 1 ms
    rom = open(KERNAL, "rb").read()
    at = label("tx_ack") - 0xE000
    assert rom[at:at + 4] == bytes([0x2C, 0x00, 0xDD, 0x10])        # BIT $DD00, BPL
    assert rom[at + 5:at + 9] == bytes([0xE9, 0x01, 0xD0, 0xF7])    # SBC #1, BNE
    assert rom[at - 3] == 0xA9 and 80 <= rom[at - 2] <= 110  # LDA # with 80 to 110 turns


def test_ready_before_the_program_is_relinked():
    # files loaded over the vector of CHROUT start themselves through READY.
    cpu, mem = sim6502.boot(KERNAL, BASIC)
    # A program whose first link is wrong on purpose: relinking would change
    # it. CHROUT's vector leads to a loop, where the program would start.
    mem[0x0801:0x0809] = bytes([0x11, 0x22, 10, 0, 0x99, 0, 0, 0])
    mem[0xCFA0:0xCFA3] = bytes([0x4C, 0xA0, 0xCF])
    mem[0x0326], mem[0x0327] = 0xA0, 0xCF
    cpu.pc, cpu.sp = label("load_ready", "basic"), 0xF0
    cpu.run(5000)
    assert cpu.pc == 0xCFA0 and bytes(mem[0x0801:0x0803]) == b"\x11\x22"


def test_small_entries_of_disk_loaders():
    def setup(mem):
        # Fill the registers with a value that is easily seen, then look at
        # what $FDD5 sets.
        for a in (0, 1, 0xDC04, 0xDC05, 0xDD00):
            mem[a] = 0x37
    _, mem = call(0xFDD5, setup=setup)              # the port and the jiffy timer
    assert (mem[0], mem[1], mem[0xDD00]) == (0x2F, 0xE7, 0x37)
    assert mem[0xDC05] == 0x40
    rom = open(KERNAL, "rb").read()
    assert rom[0x0260] == ord("#")                  # a buffer's name for OPEN
    for a, name in ((0xE12A, "do_sys"), (0xE16F, "lsv_run"),
                    (0xE25A, "nam_str")):
        assert target(rom, a) == label(name, "basic"), "$%04X" % a


def test_byte_at_the_start_of_the_kernal():
    assert open(KERNAL, "rb").read(1) == bytes([0x85])


def test_load_leaves_its_channel_in_the_secondary_address():
    for sa in (0, 1):                               # and goes by the one given
        def setup(mem):  # OPEN: CLC, RTS
            mem[label("fa_open"):label("fa_open") + 2] = bytes([0x18, 0x60])
            for a in ("t_srch", "iec_talk", "do_tksa", "t_lmsg"):  # these do nothing
                mem[label(a)] = 0x60
            # every byte received is $77
            mem[label("iec_acptr"):label("iec_acptr") + 3] = bytes([0xA9, 0x77, 0x60])
            mem[label("load_data")] = 0x60
            mem[0xB9], mem[0xC3], mem[0xC4], mem[0x90] = sa, 0x34, 0x12, 0
        cpu, mem = call(label("load_serial"), setup=setup)
        assert mem[0xB9] == 0x60
        # the address from the file, or from X/Y in $C3/$C4
        assert mem[0xAE] | mem[0xAF] << 8 == (0x7777 if sa else 0x1234)


def test_save_sends_the_range():
    def setup(mem):
        mem[label("fa_open"):label("fa_open") + 2] = bytes([0x18, 0x60])
        for a in ("t_saving", "fa_listen", "iec_unlsn", "fa_close"):
            mem[label(a)] = 0x60
        out = bytes([0x8D, 0x00, 0xCE, 0xEE, 0x81, 0xCF, 0x60])     # one more byte
        mem[0xCF80:0xCF80 + len(out)] = out
        mem[label("iec_ciout"):label("iec_ciout") + 3] = bytes([0x4C, 0x80, 0xCF])
        mem[0x20F0:0x2110] = bytes(range(0x40, 0x60))
        mem[0xC1], mem[0xC2], mem[0xAE], mem[0xAF] = 0xF0, 0x20, 0x10, 0x21  # $20F0 to $2110
    cpu, mem = call(label("save_serial"), setup=setup)
    # the address first, then the bytes
    assert bytes(mem[0xCE00:0xCE22]) == bytes([0xF0, 0x20]) + bytes(range(0x40, 0x60))
    assert mem[0xCF81] == 0x22 and cpu.c == 0  # $22 bytes were sent


def test_open_and_close_on_the_drive_keep_x_and_y():
    def setup(mem):
        for a in (label("iec_listen"), label("do_second")):
            mem[a:a + 4] = bytes([0xA9, 0, 0x60, 0])
    cpu, mem = call(label("fa_listen"), a=0xF0, x=0x5A, y=0xA7, setup=setup)
    assert (cpu.x, cpu.y) == (0x5A, 0xA7)


def test_open_and_close_on_the_drive():
    def setup(sa, name):
        def f(mem):
            for a in (label("iec_ciout"), label("fa_listen")):
                mem[a] = 0x60                       # no drive: count nothing
            mem[label("fa_open")] = 0x38            # SEC, RTS: OPEN got here
            mem[label("fa_open") + 1] = 0x60
            mem[label("fa_close"):label("fa_close") + 4] = bytes([0x85, 0xFB, 0x38, 0x60])
            mem[0x90], mem[0xB9], mem[0xB7] = 0x40, sa, name
        return f
    for sa, name, opened in ((0x60, 1, 1), (0x60, 0, 0), (0xFF, 1, 0)):
        cpu, mem = call(0xF3D5, x=0x5A, setup=setup(sa, name))
        assert (cpu.c, mem[0x90], cpu.x) == (opened, 0, 0x5A), "OPEN %02X %d" % (sa, name)
        assert cpu.a == (0xF0 if opened else cpu.a)
    # CLOSE sends $E0 + channel, but nothing when the secondary address has
    # bit 7 set; the inner entry goes by the low four bits.
    for addr, sa, sent in ((0xF642, 0x62, 0xE2), (0xF642, 0xFF, 0), (0xF646, 0xFF, 0xEF)):
        cpu, mem = call(addr, setup=setup(sa, 1))
        assert mem[0xFB] == sent and cpu.c == 0, "$%04X %02X" % (addr, sa)


def test_end_of_a_program_set_from_its_page():
    cpu, mem = call(0xA657, a=0x20, sp=0x80)
    assert mem[0x2E] == 0x20 and mem[0x30] == mem[0x32] == 0x20  # the variables start at that page


def test_ready_loop_without_the_message():
    rom = open(BASIC, "rb").read()
    at = label("rdy_quiet", "basic")
    assert at == 0xA47B or rom[0x47B:0x47E] == bytes([0x4C, at & 0xFF, at >> 8])


def test_stop_key_switched_off_by_the_low_byte():
    # The values POKEd into 808, the low byte of the STOP vector.
    for low in (223, 225, 230, 234, 251, 252, 254):
        def setup(mem):
            mem[0x91] = 0x7F
        cpu, mem = call(0xF600 + low, setup=setup)
        assert cpu.z == 0, "POKE 808,%d" % low


# Printing a number leaves a space at $FF, where FOUT starts its text (the
# place of the sign).
def test_blank_left_by_the_banner():
    _, mem = sim6502.boot(KERNAL, BASIC)
    assert mem[0xFF] == 0x20


# 2073 ($0819): high byte in A and $15, low byte in Y and $14.
def test_number_to_address():
    def setup(mem):
        mem[0x61:0x67] = bytes([0x8C, 0x81, 0x90, 0, 0, 0])
    cpu, mem = call(0xB7F7, setup=setup)
    assert (cpu.a, cpu.y, mem[0x15], mem[0x14]) == (8, 0x19, 8, 0x19)


def test_read_timeout_status():
    # a loader tests the end-of-file bit alone
    cpu, mem = sim6502.boot(KERNAL, BASIC)
    mem[0x90] = 0
    cpu.pc, cpu.sp = label("rx_timeout"), 0xF0
    cpu.run(200)
    assert mem[0x90] == 0x42  # bit 1 timeout, bit 6 end of file


def test_maths_leaves_the_memory_of_compiled_programs_alone():
    # their runtime keeps its own pointers in $07-$11 and $13-$21
    for name, addr in (("SIN", 0xE26B), ("COS", 0xE264), ("TAN", 0xE2B4), ("ATN", 0xE30E),
                       ("LOG", 0xB9EA), ("EXP", 0xBFED), ("SQR", 0xBF71), ("^", 0xBF7B)):
        want = bytes(range(0x81, 0x81 + 0x1B))  # values that are easily told apart

        def setup(mem):
            mem[0x07:0x22] = want
            mem[0x61:0x67] = bytes([0x82, 0xA0, 0, 0, 0, 0])        # 2.5
            mem[0x69:0x6F] = bytes([0x82, 0xC0, 0, 0, 0, 0])        # 3
            mem[0x70] = 0
        _, mem = call(addr, a=0x82, setup=setup)
        # ($12 is left out)
        bad = [0x07 + i for i in range(0x1B) if mem[0x07 + i] != want[i] and i != 0x0B]
        assert not bad, "%s writes %s" % (name, " ".join("$%02X" % b for b in bad))


# FAC = 128 with the rounding bit set: the mantissa goes up by one.
def test_round_with_the_exponent_loaded():
    def setup(mem):
        mem[0x61:0x67] = bytes([0x88, 0x80, 0, 0, 0, 0])
        mem[0x70] = 0x80
    _, mem = call(0xBC1D, a=0x88, setup=setup)
    assert bytes(mem[0x61:0x66]) == bytes([0x88, 0x80, 0, 0, 1])


def test_clock_of_compiled_programs():
    # TI$ = "000102": 62 seconds.
    def setup(mem):
        mem[0x1000:0x1006] = b"000102"
        mem[0x22], mem[0x23] = 0x00, 0x10
    _, mem = call(0xA9E9, setup=setup)
    assert bytes(mem[0xA0:0xA3]) == (62 * 60).to_bytes(3, "big")

    def clock(mem):
        mem[0xA0:0xA3] = bytes(3)  # TI = 3
        mem[0xA2] = 3
        mem[0x0D] = 0x55
    _, mem = call(0xAF7B, setup=clock)
    assert bytes(mem[0x61:0x67]) == bytes([0x82, 0xC0, 0, 0, 0, 0])
    assert mem[0x0D] == 0x55  # $0D (string or number) stays


def test_end_of_load_goes_by_the_text_pointer():
    # a loader started through $0302 after a typed LOAD: the current line still
    # says direct mode, but the text pointer is at the program, not in the buffer
    def setup(mem):
        # CLC, JMP $E17A.
        mem[0xC010:0xC014] = bytes([0x18, 0x4C, 0x7A, 0xE1])
        mem[0x7A], mem[0x7B], mem[0x3A], mem[0x0A], mem[0x90] = 0x00, 0x08, 0xFF, 0, 0
        mem[0x0800:0x0804] = bytes(4)
    call(0xC010, x=0x03, y=0x08, setup=setup)


# The same three bytes at $A7A8 and $A7AE, so that a return to either goes on
# in the same way.
def test_return_addresses_on_a_loaded_stack():
    call(0xE9E2)
    rom = open(BASIC, "rb").read()
    assert rom[0x7A8:0x7AB] == rom[0x7AE:0x7B1]


def test_text_pointer_after_a_typed_load():
    cpu, mem = sim6502.boot(KERNAL, BASIC)
    mem[0x0302], mem[0x0303] = 0x00, 0xC0
    mem[0xC000:0xC003] = bytes([0x4C, 0x00, 0xC0])
    mem[0x7A], mem[0x7B] = 0x04, 0x02
    cpu.pc, cpu.sp = label("load_ready", "basic"), 0xF0
    cpu.run(20000)
    assert cpu.pc == 0xC000 and (mem[0x7A], mem[0x7B]) == (0x00, 0x08)


def test_ioinit_with_a_mask_of_the_callers_own():
    # $FDA5 is past the load of the mask: the CIAs get what is in A
    # Go one instruction at a time and note X whenever STX $DC0D runs.
    for addr, a in ((0xFDA3, 0), (0xFDA5, 0x1F)):
        cpu, mem = sim6502.boot(KERNAL, BASIC)
        mem[0xC000:0xC006] = bytes([0x20, addr & 0xFF, addr >> 8, 0x4C, 0x03, 0xC0])
        cpu.pc, cpu.sp, cpu.a, cpu.x = 0xC000, 0xF0, a, 0
        seen = []
        for _ in range(60):
            before = cpu.pc
            cpu.run(1)
            if before >= 0xE000 and open(KERNAL, "rb").read()[before - 0xE000:before - 0xE000 + 3] == bytes([0x8E, 0x0D, 0xDC]):
                seen.append(cpu.x)
        assert seen == [a or 0x7F], (hex(addr), seen)  # without a mask of its own: $7F


def test_home_and_the_cursor_row():
    def setup(mem):
        mem[0xD3], mem[0xD6], mem[0xD5] = 7, 9, 0
    cpu, mem = call(0xE566, setup=setup)
    # $0400, and a row of 40
    assert (mem[0xD3], mem[0xD6], mem[0xD1], mem[0xD2], mem[0xD5]) == (0, 0, 0, 4, 39)
    _, mem = call(0xE56C, setup=setup)
    # row 9 starts at $0400 + 360
    assert (mem[0xD3], mem[0xD6], mem[0xD1] | mem[0xD2] << 8) == (7, 9, 0x0400 + 9 * 40)
    cpu, mem = call(0xE544, setup=setup)            # clear screen: home too
    assert (mem[0xD3], mem[0xD6], mem[0xD1], mem[0xD2]) == (0, 0, 0, 4)


def test_shift_a_number_right():
    # The mantissa bytes $62-$65; A holds minus the number of places.
    def setup(mem):
        mem[0x62:0x66] = bytes([0x81, 0x23, 0x45, 0x67])
    for n in (1, 5, 8):
        cpu, mem = call(0xB999, a=256 - n, x=0x61, setup=setup)
        assert int.from_bytes(bytes(mem[0x62:0x66]), "big") == 0x81234567 >> n
        assert (cpu.a, cpu.x) == (0, 0x61)


def lines(*lines):
    """Program text at $1000: (number, tokens) each."""
    # Links, numbers and text as in memory, with the end marker.
    out, at = b"", 0x1000
    for number, text in lines:
        at += len(text) + 5
        out += bytes([at & 0xFF, at >> 8, number & 0xFF, number >> 8]) + text + b"\0"
    return out + b"\0\0"


def test_goto_ahead_in_a_program_away_from_the_start_of_basic():
    # a program that runs at $1000 while TXTTAB still points to $0801: GOTO to
    # a later line looks from the current line on, as on the stock ROM
    prog = lines((10, b"\x89 30"), (20, b"\x80"), (30, b"A"))
    # Both entries of GOTO.
    for entry in (0xA8A6, 0xA8BC):
        def setup(mem):
            mem[0x1000:0x1000 + len(prog)] = prog
            mem[0x0800:0x0804] = bytes(4)
            mem[0x2B], mem[0x2C] = 0x01, 0x08
            mem[0x39], mem[0x3A], mem[0x14], mem[0x15] = 10, 0, 30, 0
            mem[0x7A], mem[0x7B] = 0x05, 0x10
        _, mem = call(entry, setup=setup)
        want = 0x1000 + prog.index(b"A") - 5  # TXTPTR is on the 0 byte before the line
        assert mem[0x7A] | mem[0x7B] << 8 == want, hex(mem[0x7A] | mem[0x7B] << 8)


def test_goto_back_and_to_the_same_line():
    prog = lines((10, b"A"), (20, b"B"), (30, b"C"))

    # Run GOTO in line `now` to line `to`; every line takes 6 bytes.
    def run(now, to):
        def setup(mem):
            mem[0x1000:0x1000 + len(prog)] = prog
            mem[0x2B], mem[0x2C] = 0x00, 0x10
            mem[0x39], mem[0x3A], mem[0x14], mem[0x15] = now, 0, to, 0
            at = 0x1004 + (now // 10 - 1) * 6
            mem[0x7A], mem[0x7B] = at & 0xFF, at >> 8
        _, mem = call(0xA8A6, setup=setup)
        return mem[0x7A] | mem[0x7B] << 8
    for now in (10, 20, 30):
        for to in (10, 20, 30):
            assert run(now, to) == 0x1000 + (to // 10 - 1) * 6 - 1, (now, to)


def test_relink_a_line_whose_first_character_is_0():
    prog = lines((10, b"\0AB"), (20, b"C"))

    def setup(mem):
        mem[0x1000:0x1000 + len(prog)] = prog
        mem[0x1000], mem[0x1001] = 0xFF, 0xFF  # the first link is wrong
        mem[0x2B], mem[0x2C] = 0x00, 0x10
    _, mem = call(0xA533, setup=setup)
    assert bytes(mem[0x1000:0x1000 + len(prog)]) == prog


def test_serial_lines_let_go_one_by_one():
    # To let a line go is to write a 0 to its bit; the other two stay.
    for name, bit in (("atn_hi", 0x08), ("clk_hi", 0x10), ("data_hi", 0x20)):
        def setup(mem):
            mem[0xDD00] = 0x3F
        _, mem = call(label(name), setup=setup)
        assert mem[0xDD00] & 0x38 == 0x38 & ~bit, name


def test_nmi_masks_what_rs232_has_not_enabled():
    # a program's CIA 2 timer interrupt comes once and is then masked (Zulu)
    # $02A1 holds the interrupts RS-232 uses.
    for enabl in (0x00, 0x12):
        cpu, mem = sim6502.boot(KERNAL, BASIC)
        mem[0x02A1], mem[0xDD0D] = enabl, 0
        cpu.pc, cpu.sp = label("nmi_source"), 0xF0
        cpu.run(7)
        assert mem[0xDD0D] == 0x7F ^ enabl  # all others are masked


def test_single_bytes_used_as_joystick_masks():
    rom = open(KERNAL, "rb").read()                 # (Rollin)
    assert [rom[a - 0xE000] for a in (0xFF09, 0xFF43, 0xFF4F, 0xFF50)] == [2, 8, 4, 1]


def test_what_ready_leaves_in_the_zero_page():
    # Where the string stack and the last string's pointer end up.
    _, mem = call(label("ready_msg", "basic"))
    assert (mem[0x17], mem[0x16]) == (0x16, 0x19)
    text = mem[0x1A] | mem[0x1B] << 8
    assert bytes(mem[text:text + 7]) == b"\rREADY."


def test_failed_open_leaves_the_file_in_the_table():
    def setup(mem):
        mem[0xB8], mem[0xB9], mem[0xBA], mem[0xB7] = 2, 0, 8, 1
        mem[0xDD00] = 0xC7                          # (nobody pulls DATA down)
    cpu, mem = call(0xFFC0, setup=setup)
    # 5: DEVICE NOT PRESENT; one file, number 2
    assert (cpu.a, cpu.c, mem[0x98], mem[0x0259]) == (5, 1, 1, 2)


def test_screen_part_of_cint_leaves_the_jiffy_timer_alone():
    # (it runs on from IOINIT: the Serpentine cartridge copies the character
    # set without SEI between two interrupts)
    # $55 in every register shows a write to any of them.
    def setup(mem):
        mem[0xDC04] = mem[0xDC05] = mem[0xDC0D] = mem[0xDC0E] = 0x55
    _, mem = call(0xE518, setup=setup)
    assert [mem[a] for a in (0xDC04, 0xDC05, 0xDC0D, 0xDC0E)] == [0x55] * 4


def test_sys_from_linnum_needs_only_the_kernal():
    # (Bouncing Ball calls it with its own code in place of the BASIC ROM)
    assert (label("sys_go"), label("sys_back")) == (0xE130, 0xE147)

    def setup(mem):
        mem[0x14], mem[0x15] = 0x00, 0xC1
        mem[0x030C:0x0310] = bytes([1, 2, 3, 0x21])  # A, X, Y, P for SYS
        mem[0xC100:0xC104] = bytes([0xE8, 0xC8, 0x18, 0x60])    # INX INY CLC RTS
        mem[0xA000:0xC000] = bytes([0x02]) * 0x2000  # the BASIC ROM's place is filled with $02
    _, mem = call(0xE130, setup=setup)
    assert (mem[0x030C], mem[0x030D], mem[0x030E], mem[0x030F] & 1) == (1, 3, 4, 0)


def test_beat_it_reads_its_tune_from_the_basic_rom():
    # (its player starts with the BASIC ROM still in place of its own tables:
    # it follows the pointers at these addresses, and goes round for ever when
    # one of them leads to $FF. In the ROM we know what is there; $0801-$3FFF
    # is the game itself; the rest of the RAM is anybody's guess)
    rom = open(BASIC, "rb").read()
    for a in (0xB500, 0xB530, 0xB560):
        p = rom[a - 0xA000] | rom[a - 0x9FFF] << 8
        assert (0xA000 <= p < 0xC000 and rom[p - 0xA000] != 0xFF
                or 0x0801 <= p < 0x4000), "$%04X -> $%04X" % (a, p)


def test_every_error_message_in_full():
    # (the table shares repeated words; $A437 is the published error entry)
    texts = ["TOO MANY FILES", "FILE OPEN", "FILE NOT OPEN", "FILE NOT FOUND", "DEVICE NOT PRESENT",
             "NOT INPUT FILE", "NOT OUTPUT FILE", "MISSING FILE NAME", "ILLEGAL DEVICE NUMBER",
             "NEXT WITHOUT FOR", "SYNTAX", "RETURN WITHOUT GOSUB", "OUT OF DATA", "ILLEGAL QUANTITY",
             "OVERFLOW", "OUT OF MEMORY", "UNDEF'D STATEMENT", "BAD SUBSCRIPT", "REDIM'D ARRAY",
             "DIVISION BY ZERO", "ILLEGAL DIRECT", "TYPE MISMATCH", "STRING TOO LONG", "FILE DATA",
             "FORMULA TOO COMPLEX", "CAN'T CONTINUE", "UNDEF'D FUNCTION", "VERIFY", "LOAD", "BREAK"]
    cpu, mem = sim6502.boot(KERNAL, BASIC)  # (one machine for all 30)
    for n, text in enumerate(texts, 1):
        cpu.pc, cpu.x = 0xA437, n
        cpu.run(80000)
        shown = [ln.strip() for ln in sim6502.screen_text(mem).split("\n") if ln.strip()]
        assert shown[-2:] == ["?%s  ERROR" % text, "READY."], "%d: %r" % (n, shown[-2:])


def test_startup_colours():
    # (border and background are the VIC-20's, the text colour is stock's:
    # the loader of Pro Boxing decodes itself with it)
    cpu, mem = sim6502.boot(KERNAL, BASIC)
    assert (mem[0xD020] & 15, mem[0xD021] & 15, mem[0x0286]) == (3, 1, 14)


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
