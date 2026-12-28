#!/usr/bin/env python3
"""Build the 4 KB character generator image from src/chargen/font.txt.

Layout (VIC-II, PRG): $000-$7FF set 1, $800-$FFF set 2; in each set,
screen code n uses bytes n*8..n*8+7, and codes $80-$FF are the bitwise
inverse of $00-$7F (reverse video).
"""
import argparse, re, sys

# Read the font file: a line "set N $CC name" starts a glyph, and eight lines
# of . and # follow it, one for each pixel row. Lines starting with ; are
# comments. Returns {(set, screen code): [8 row bytes]}; any mistake in the
# file ends the program with its line number.
def parse(path):
    glyphs, cur, lineno = {}, None, 0
    for lineno, raw in enumerate(open(path), 1):
        line = raw.rstrip('\n')
        if not line.strip() or line.startswith(';'):  # blank or comment
            continue
        m = re.match(r'set ([12]) \$([0-9A-F]{2}) (.+)$', line)
        if m:
            if cur and len(cur[1]) != 8:  # the glyph before is not complete
                sys.exit(f"{path}:{lineno}: glyph before this has {len(cur[1])} rows")
            key = (int(m.group(1)), int(m.group(2), 16))
            if key[1] > 0x7F or key in glyphs:  # codes from $80 are made, not drawn
                sys.exit(f"{path}:{lineno}: bad or repeated code")
            cur = (key, [])
            glyphs[key] = cur[1]  # the same list: the rows go into it below
            continue
        if cur is None or not re.fullmatch(r'[.#]{8}', line) or len(cur[1]) == 8:
            sys.exit(f"{path}:{lineno}: expected 8 rows of '.'/'#'")
        # # is a set pixel; the left one is bit 7
        cur[1].append(int(line.replace('#', '1').replace('.', '0'), 2))
    # Both sets have to be complete.
    missing = [(s, c) for s in (1, 2) for c in range(128) if (s, c) not in glyphs]
    if missing or any(len(r) != 8 for r in glyphs.values()):
        sys.exit(f"{path}: missing or short glyphs: {missing[:8]}")
    return glyphs

# Regions for the similarity scan's allowlist (tools/similarity_allow.txt).
# In set 2, $41-$5A are upper case letters, so its graphics label starts
# after them; $40 (a box line) gets a label of its own.
def labels():
    out = []
    for s, base in ((1, 0xD000), (2, 0xD800)):  # where the VIC and CPU see each set
        for rev, off in (('', 0), ('_rev', 0x400)):  # the reversed half is 1K further on
            b = base + off
            out.append((b, f'set{s}{rev}_text'))
            if s == 1:
                out.append((b + 0x40 * 8, f'set{s}{rev}_gfx'))
            else:
                out.append((b + 0x40 * 8, f'set{s}{rev}_line'))
                out.append((b + 0x41 * 8, f'set{s}{rev}_caps'))
                out.append((b + 0x5B * 8, f'set{s}{rev}_gfx'))
    return out

# The image: for each set the 128 glyphs, then the same inverted.
def build(glyphs):
    out = bytearray()
    for s in (1, 2):
        normal = b''.join(bytes(glyphs[(s, c)]) for c in range(128))
        out += normal + bytes(b ^ 0xFF for b in normal)
    assert len(out) == 4096
    return bytes(out)

if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('src'); ap.add_argument('-o', required=True)
    ap.add_argument('--labels', help='write region labels (asm6502 format)')
    a = ap.parse_args()
    data = build(parse(a.src))
    open(a.o, 'wb').write(data)
    if a.labels:
        with open(a.labels, 'w') as f:
            for addr, name in labels():
                f.write('%04X %s\n' % (addr, name))
    print(f"{a.src} -> {a.o} ({len(data)} bytes)")
