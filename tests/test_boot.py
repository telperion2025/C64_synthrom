"""Boot smoke test: run the assembled ROM images on the mini 6502 simulator
and check the screen shows the banner and READY. Catches real-byte control
flow bugs the Python models can't."""

import os
import subprocess
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
# The modules under test are in tools/.
sys.path.insert(0, os.path.join(ROOT, "tools"))


def test_boot_shows_banner_and_ready():
    # Build both ROMs into /tmp, so that the test does not depend on what is
    # in build/.
    subprocess.run([sys.executable, "tools/asm6502.py", "src/kernal/kernal.asm",
                    "-o", "/tmp/boot-kernal.bin"], cwd=ROOT, check=True)
    subprocess.run([sys.executable, "tools/asm6502.py", "src/basic/basic.asm",
                    "-o", "/tmp/boot-basic.bin"], cwd=ROOT, check=True)
    from sim6502 import boot, screen_text
    # enough instructions to reach READY.
    cpu, mem = boot("/tmp/boot-kernal.bin", "/tmp/boot-basic.bin", max_steps=100000)
    text = screen_text(mem)
    assert text.startswith("** C64 SYNTHETIC ROM ** ")
    assert "COPYRIGHT 2026 DEAD SILICON" in text and "MIT LICENSE" in text, text[:200]
    assert "READY." in text, text[:200]


def test_stop_key():
    """STOP ($FFE1): Z set and the keyboard queue emptied with RUN/STOP down,
    Z clear and nothing changed without it."""
    test_boot_shows_banner_and_ready()
    from sim6502 import boot
    cpu, mem = boot("/tmp/boot-kernal.bin", "/tmp/boot-basic.bin", max_steps=100000)
    # $91 is the key row UDTIM read last ($7F: STOP is down); $C6 is the
    # number of keys waiting.
    for row, queue in ((0x7F, 0), (0xFF, 2)):
        # JSR $FFE1; PHP; then JMP to itself at $C004
        mem[0xC000:0xC008] = bytes([0x20, 0xE1, 0xFF, 0x08, 0x4C, 0x04, 0xC0, 0])
        mem[0x91], mem[0xC6] = row, 2
        cpu.pc, cpu.sp = 0xC000, 0xF0  # a stack pointer of our own: PHP writes to $01F0
        for _ in range(2000):
            if cpu.pc == 0xC004:
                break
            cpu.step()
        assert cpu.pc == 0xC004, "STOP did not return"
        # bit 1 of the pushed flags is Z
        assert bool(mem[0x1F0] & 2) == (row == 0x7F), "Z flag, $91 = $%02X" % row
        assert mem[0xC6] == queue
    # programs switch the key off by pointing the vector at other code that
    # comes back with Z clear, whatever is in memory
    # The low bytes that programs put into the STOP vector ($0328), each with
    # three different fillings of the free memory at $02A7.
    for at in (0xF6DF, 0xF6E1, 0xF6EA, 0xF6EF, 0xF6FB, 0xF6FC, 0xF6FE, 0xF602, 0xFE27, 0xFFED):
        for fill in (0x00, 0x01, 0x02):
            mem[0x02A7:0x0300] = bytes([fill]) * 0x59
            mem[0x91], mem[0x0328], mem[0x0329] = 0xFF, at & 0xFF, at >> 8
            cpu.pc, cpu.sp, cpu.a = 0xC000, 0xF0, 0xFF
            for _ in range(200):
                if cpu.pc == 0xC004:
                    break
                cpu.step()
            assert cpu.pc == 0xC004 and not mem[0x1F0] & 2, "STOP vector $%04X" % at


def test_cint_starts_the_jiffy_interrupt():
    """CINT sets timer A of CIA 1 for the video standard, starts it and lets
    it interrupt: programs that masked it call CINT to get it back."""
    test_boot_shows_banner_and_ready()
    from sim6502 import boot
    cpu, mem = boot("/tmp/boot-kernal.bin", "/tmp/boot-basic.bin", max_steps=100000)
    for entry in (0xFF81, 0xFF5E, 0xFF84):  # the jump table's CINT, CINT inside the ROM, IOINIT
        # JSR entry; JMP to itself
        mem[0xC000:0xC006] = bytes([0x20, entry & 0xFF, entry >> 8, 0x4C, 3, 0xC0])
        for a in (0xDC04, 0xDC05, 0xDC0D, 0xDC0E):  # clear the timer and its control registers first
            mem[a] = 0
        cpu.pc, cpu.sp = 0xC000, 0xF0
        for _ in range(60000):
            if cpu.pc == 0xC003:
                break
            cpu.step()
            cpu.steps += 1          # (the raster counter runs on it)
        assert cpu.pc == 0xC003, "$%04X did not return" % entry
        # the PAL value $4025, or the NTSC one $4295
        assert (mem[0xDC04], mem[0xDC05]) in ((0x25, 0x40), (0x95, 0x42))
        # interrupt from timer A enabled; timer running
        assert mem[0xDC0D] == 0x81 and mem[0xDC0E] & 1, "$%04X: timer off" % entry


def test_load_save_through_vectors():
    """LOAD and SAVE leave the address in $C3/$C4, and the range in $C1/$C2
    and $AE/$AF, before they go through $0330/$0332: a loader hooked there
    reads them, with A as the caller passed it to LOAD."""
    test_boot_shows_banner_and_ready()
    from sim6502 import boot
    cpu, mem = boot("/tmp/boot-kernal.bin", "/tmp/boot-basic.bin", max_steps=100000)
    # Point the LOAD and SAVE vectors at $C100 and stop when the CPU gets
    # there.
    mem[0x0330:0x0334] = bytes([0x00, 0xC1, 0x00, 0xC1])
    mem[0xFB], mem[0xFC] = 0x01, 0x08  # SAVE's start address, in $FB/$FC
    # LOAD to $1234 with A = 0; SAVE from $0801 to $1234 with A = $FB. Each
    # with the cells that must be set by then.
    for entry, a, cells in ((0xD5, 0, {0xC3: 0x34, 0xC4: 0x12}),
                            (0xD8, 0xFB, {0xC1: 0x01, 0xC2: 0x08, 0xAE: 0x34, 0xAF: 0x12})):
        for at in cells:
            mem[at] = 0  # so that an old value cannot pass
        mem[0xC000:0xC003] = bytes([0x20, entry, 0xFF])
        cpu.pc, cpu.sp, cpu.a, cpu.x, cpu.y = 0xC000, 0xF0, a, 0x34, 0x12
        for _ in range(100):
            if cpu.pc == 0xC100:
                break
            cpu.step()
        assert cpu.pc == 0xC100, "$FF%02X did not go through its vector" % entry
        assert entry != 0xD5 or cpu.a == a
        for at, want in cells.items():
            assert mem[at] == want, "$%02X = $%02X after $FF%02X" % (at, mem[at], entry)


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
