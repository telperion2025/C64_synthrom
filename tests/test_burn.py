"""M8: the burnable images are the tested images, laid out for the 64C."""
import os
import subprocess
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
BUILD = os.path.join(ROOT, "build")


# BASIC and KERNAL one after the other, and that twice for the 32K chip.
def test_64c_images():
    subprocess.run([sys.executable, "tools/mkburn.py"], cwd=ROOT, check=True,
                   capture_output=True)
    basic = open(os.path.join(BUILD, "synth-basic.bin"), "rb").read()
    kernal = open(os.path.join(BUILD, "synth-kernal.bin"), "rb").read()
    img = open(os.path.join(BUILD, "synth-64c-16k.bin"), "rb").read()
    assert img == basic + kernal
    assert open(os.path.join(BUILD, "synth-64c-27c256.bin"), "rb").read() == img + img
    # the reset vector at $FFFC sits at the end of the KERNAL half
    reset = img[0x3FFC] | img[0x3FFD] << 8
    assert 0xE000 <= reset <= 0xFFFF, hex(reset)
    sums = open(os.path.join(BUILD, "burn.md5")).read()  # every image has its checksum in the list
    for name in ("synth-64c-16k.bin", "synth-64c-27c256.bin", "synth-kernal.bin"):
        assert name in sums


# Run every function here whose name starts with test_, in the order of the
# names, and count the failures. The exit code is 1 when one failed, which
# stops make.
def main():
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    failed = 0
    for t in tests:
        try:
            t()
            print("ok  ", t.__name__)
        except Exception as e:  # noqa: BLE001
            failed += 1
            print("FAIL", t.__name__, e)
    print("%d/%d passed" % (len(tests) - failed, len(tests)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
