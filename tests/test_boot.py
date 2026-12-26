"""Boot smoke test: run the assembled ROM images on the mini 6502 simulator
and check the screen shows the banner and READY. Catches real-byte control
flow bugs the Python models can't."""

import os
import subprocess
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))


def test_boot_shows_banner_and_ready():
    subprocess.run([sys.executable, "tools/asm6502.py", "src/kernal/kernal.asm",
                    "-o", "/tmp/boot-kernal.bin"], cwd=ROOT, check=True)
    subprocess.run([sys.executable, "tools/asm6502.py", "src/basic/basic.asm",
                    "-o", "/tmp/boot-basic.bin"], cwd=ROOT, check=True)
    from sim6502 import boot, screen_text
    cpu, mem = boot("/tmp/boot-kernal.bin", "/tmp/boot-basic.bin", max_steps=100000)
    text = screen_text(mem)
    assert "SYNTH" in text, text[:200]
    assert "READY." in text, text[:200]


def test_stop_key():
    """STOP ($FFE1): Z set and the keyboard queue emptied with RUN/STOP down,
    Z clear and nothing changed without it."""
    test_boot_shows_banner_and_ready()
    from sim6502 import boot
    cpu, mem = boot("/tmp/boot-kernal.bin", "/tmp/boot-basic.bin", max_steps=100000)
    for row, queue in ((0x7F, 0), (0xFF, 2)):
        mem[0xC000:0xC008] = bytes([0x20, 0xE1, 0xFF, 0x08, 0x4C, 0x04, 0xC0, 0])
        mem[0x91], mem[0xC6] = row, 2
        cpu.pc, cpu.sp = 0xC000, 0xF0
        for _ in range(2000):
            if cpu.pc == 0xC004:
                break
            cpu.step()
        assert cpu.pc == 0xC004, "STOP did not return"
        assert bool(mem[0x1F0] & 2) == (row == 0x7F), "Z flag, $91 = $%02X" % row
        assert mem[0xC6] == queue
    # programs switch the key off by pointing the vector at other code that
    # comes back with Z clear, whatever is in memory
    for at in (0xF6E1, 0xF6EA, 0xF6EF, 0xF6FB, 0xF6FC, 0xF6FE, 0xF602, 0xFE27, 0xFFED):
        for fill in (0x00, 0x01, 0x02):
            mem[0x02A7:0x0300] = bytes([fill]) * 0x59
            mem[0x91], mem[0x0328], mem[0x0329] = 0xFF, at & 0xFF, at >> 8
            cpu.pc, cpu.sp, cpu.a = 0xC000, 0xF0, 0xFF
            for _ in range(200):
                if cpu.pc == 0xC004:
                    break
                cpu.step()
            assert cpu.pc == 0xC004 and not mem[0x1F0] & 2, "STOP vector $%04X" % at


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
