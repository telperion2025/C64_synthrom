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
