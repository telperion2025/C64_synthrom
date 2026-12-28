#!/usr/bin/env python3
"""Burnable images from the built ROMs (M8, optional).

  synth-64c-16k.bin   16K for the C64C's single BASIC+KERNAL ROM socket
                      (a 23128 mask ROM there; burn a 27128, or a 27C256
                      with the image below): BASIC in the first 8K, KERNAL
                      in the second, as the 64C's combined ROM is laid out
  synth-64c-27c256.bin  the 16K image twice, so the chip works whichever
                      level the board puts on A14
  synth-basic.bin, synth-kernal.bin, synth-chargen.bin are already the
  8K / 8K / 4K images for the separate 2364 / 2332 sockets of older boards
  (through the usual 27C64 / 2732 adapters).

Writes build/burn.md5 with the MD5 of every image. Nothing here touches
the images' contents: what VICE tested is what gets burned.
"""
import hashlib
import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
BUILD = os.path.join(ROOT, "build")


# An image from build/, with its size checked: a wrong size would put the next
# one at the wrong address in the chip.
def read(name, size):
    data = open(os.path.join(BUILD, name), "rb").read()
    if len(data) != size:
        sys.exit("%s: %d bytes, want %d (run make build)" % (name, len(data), size))
    return data


def main():
    basic = read("synth-basic.bin", 8192)
    kernal = read("synth-kernal.bin", 8192)
    chargen = read("synth-chargen.bin", 4096)
    c64c = basic + kernal  # BASIC below, KERNAL above
    out = {"synth-64c-16k.bin": c64c, "synth-64c-27c256.bin": c64c + c64c}  # twice for the 32K chip
    for name, data in out.items():
        with open(os.path.join(BUILD, name), "wb") as f:
            f.write(data)
    sums = {"synth-basic.bin": basic, "synth-kernal.bin": kernal,
            "synth-chargen.bin": chargen}
    sums.update(out)
    # In the format of md5sum, so that md5sum -c can check it.
    with open(os.path.join(BUILD, "burn.md5"), "w") as f:
        for name in sorted(sums):
            f.write("%s  %s\n" % (hashlib.md5(sums[name]).hexdigest(), name))
    for name in sorted(out):
        print("build/%s (%d bytes)" % (name, len(out[name])))
    return 0


if __name__ == "__main__":
    sys.exit(main())
