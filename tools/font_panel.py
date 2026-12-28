#!/usr/bin/env python3
"""M7 visual panel: boot the built ROMs in VICE with our font, fill the
screen with PETSCII art and text (screen codes poked into $0400), and save
screenshots of both character sets to docs/c64/m7/.

Usage: python3 tools/font_panel.py [outdir]
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vice_test as vt

W, H = 40, 25


# The picture: 1000 screen codes and 1000 colours.
def panel():
    scr = [[0x20] * W for _ in range(H)]
    col = [[1] * W for _ in range(H)]

    # Write a text. It is given in ASCII, where lower case stands for the
    # codes $41-$5A: capitals in set 2, graphics in set 1.
    def text(r, c, s, colour=1):
        for i, ch in enumerate(s):
            o = ord(ch)
            if 0x41 <= o <= 0x5A:
                code = o - 0x40            # upper case letters
            elif 0x61 <= o <= 0x7A:
                code = o - 0x60 + 0x40     # set 2 capitals / set 1 graphics
            elif o == 0x40:
                code = 0
            else:
                code = o
            scr[r][c + i] = code
            col[r][c + i] = colour

    # box frame: rounded corners and lines
    scr[0][0], scr[0][W - 1], scr[H - 1][0], scr[H - 1][W - 1] = 0x55, 0x49, 0x4A, 0x4B
    for c in range(1, W - 1):
        scr[0][c] = scr[H - 1][c] = 0x40
    for r in range(1, H - 1):
        scr[r][0] = scr[r][W - 1] = 0x5D
    text(2, 3, "SYNTH C64 FONT  synth c64 font", 7)
    text(3, 3, "THE QUICK BROWN FOX JUMPS OVER", 1)
    text(4, 3, "the quick brown fox jumps over", 1)
    text(5, 3, "0123456789 !\"#$%&'()*+,-./:;<=>?", 3)
    # card suits
    for i, (code, colour) in enumerate(((0x41, 1), (0x53, 2), (0x58, 1), (0x5A, 2))):
        scr[7][3 + 2 * i] = code
        col[7][3 + 2 * i] = colour
    # box drawing grid
    grid = [[0x70, 0x40, 0x72, 0x40, 0x6E],
            [0x5D, 0x20, 0x5D, 0x20, 0x5D],
            [0x6B, 0x40, 0x5B, 0x40, 0x73],
            [0x5D, 0x20, 0x5D, 0x20, 0x5D],
            [0x6D, 0x40, 0x71, 0x40, 0x7D]]
    for r, row in enumerate(grid):
        for c, code in enumerate(row):
            scr[9 + r][3 + c] = code
            col[9 + r][3 + c] = 14
    # block shades and partial blocks
    # Eighths of a cell, filling from the bottom, then from the left.
    ramp = [0x20, 0x64, 0x6F, 0x79, 0x62, 0xF8, 0xF7, 0xE3, 0xA0]
    for i, code in enumerate(ramp):
        scr[9][12 + i] = code
        col[9][12 + i] = 5
    ramp_v = [0x20, 0x65, 0x74, 0x75, 0x61, 0xF6, 0xEA, 0xE7, 0xA0]
    for i, code in enumerate(ramp_v):
        scr[11][12 + i] = code
        col[11][12 + i] = 5
    # quarters, checks and shades
    for i, code in enumerate((0x7E, 0x7C, 0x6C, 0x7B, 0x7F, 0xFF, 0x66, 0x5C, 0x68)):
        scr[13][12 + i] = code
        col[13][12 + i] = 13
    # a little PETSCII scene: house with a roof, a sun and the ground
    house = ["   .      ",
             "  /M\\     ",
             " /MMM\\    ",
             " |O|O|    ",
             " |O| |    ",
             "TTTTTTTTTT"]
    # Each letter of the drawing: its screen code and colour.
    cmap = {'/': (0xE9, 10), '\\': (0xDF, 10), 'M': (0xA0, 10), '|': (0x5D, 8),
            'O': (0x66, 7), 'T': (0xA0, 5), '.': (0x51, 7)}
    for r, ln in enumerate(house):
        for c, ch in enumerate(ln):
            if ch in cmap:
                scr[16 + r][3 + c] = cmap[ch][0]
                col[16 + r][3 + c] = cmap[ch][1]
    # diagonals and circles
    for i in range(4):
        scr[16 + i][20 + i] = 0x4D
        scr[16 + i][27 - i] = 0x4E
    scr[17][30], scr[17][32], scr[17][34] = 0x51, 0x57, 0x56
    for c in (30, 32, 34):
        col[17][c] = 3
    text(21, 20, "READY.", 1)
    return [b for row in scr for b in row], [b for row in col for b in row]


def main(argv):
    out = argv[0] if argv else os.path.join(vt.ROOT, "docs", "c64", "m7")
    os.makedirs(out, exist_ok=True)
    scr, col = panel()
    with vt.Vice(extra_args=vt.font_args()) as v:
        v.poke(0x00CC, [1])  # the cursor stays off
        v.poke(0xD020, [14])  # light blue border on blue
        v.poke(0xD021, [6])
        # 64 bytes at a time: the screen, and the colours at $D800.
        for base in range(0, 1000, 64):
            v.poke(0x0400 + base, scr[base:base + 64])
            v.poke(0xD800 + base, col[base:base + 64])
        for set_no, d018 in ((1, 0x15), (2, 0x17)):  # $D018 for the two character sets
            v.poke(0xD018, [d018])
            v.resume(0.5)  # a moment for the new picture
            path = os.path.join(out, "panel-set%d.png" % set_no)
            if os.path.exists(path):
                os.unlink(path)
            v.screenshot(path)
            print(path)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
