#!/usr/bin/env python3
"""Character generator image: layout facts from the PRG / VIC-II."""
import os, sys
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
# The modules under test are in tools/.
sys.path.insert(0, os.path.join(ROOT, "tools"))
import mkchargen

# the font, built in memory
IMG = mkchargen.build(mkchargen.parse(os.path.join(ROOT, "src", "chargen", "font.txt")))


def test_size_is_4k():
    assert len(IMG) == 4096


# Codes $80-$FF of each set are $00-$7F inverted.
def test_upper_halves_are_reverse_video():
    for base in (0x000, 0x800):  # the two sets
        for i in range(0x400):
            assert IMG[base + 0x400 + i] == IMG[base + i] ^ 0xFF, hex(base + i)


# A space has no pixel, a reversed one has all.
def test_space_blank_and_reversed_space_solid():
    for base in (0x000, 0x800):
        assert IMG[base + 0x20 * 8:base + 0x21 * 8] == bytes(8)
        assert IMG[base + 0xA0 * 8:base + 0xA1 * 8] == b"\xff" * 8


def test_set2_capitals_are_set1_letters():
    # PRG: in the lower/upper case set, screen codes $41-$5A are the capitals
    for c in range(1, 27):
        assert IMG[0x800 + (0x40 + c) * 8:][:8] == IMG[c * 8:][:8], chr(0x40 + c)


# A safeguard for the clean-room rule: the font must not be a Commodore one.
def test_not_a_known_rom():
    import hashlib
    h = hashlib.md5(IMG).hexdigest()
    assert h not in open(os.path.join(ROOT, "hooks", "known_rom_hashes.txt")).read()


# Run every function here whose name starts with test_, in the order of the
# names, and count the failures. The first failure ends the run.
if __name__ == "__main__":
    tests = [(n, f) for n, f in sorted(globals().items()) if n.startswith("test_")]
    for n, f in tests:
        f(); print("ok  ", n)
    print("%d/%d passed" % (len(tests), len(tests)))
