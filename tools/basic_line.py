"""Reference model for BASIC line handling: tokenizer, program store, LIST.

Mirrors the 6502 implementation in src/basic/basic.asm; oracle for round-trip tests.
Line format in program memory: [link lo, link hi, line# lo, hi, tokens..., $00],
end of program marked by link $0000.
"""

from basic_tokens import TOKENS

TOKEN_TO_STR = dict(TOKENS)

CHAR_TO_TOKEN = {
    "+": 0xAA, "-": 0xAB, "*": 0xAC, "/": 0xAD, "^": 0xAE,
    ">": 0xB1, "=": 0xB2, "<": 0xB3,
}


def tokenize(text):
    out = bytearray()
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c == "?":
            out.append(0x99)
            i += 1
            continue
        if c in CHAR_TO_TOKEN:
            out.append(CHAR_TO_TOKEN[c])
            i += 1
            continue
        if c == '"':
            j = text.find('"', i + 1)
            j = n if j == -1 else j
            out.extend(text[i:j + 1].encode("ascii"))
            i = j + 1
            continue
        if c.isalpha():
            upper = text[i:].upper()
            for tok in sorted(TOKENS):
                kw = TOKENS[tok]
                if upper.startswith(kw):
                    out.append(tok)
                    i += len(kw)
                    break
            else:
                out.append(ord(c))
                i += 1
            continue
        out.append(ord(c))
        i += 1
    return bytes(out)


def detokenize(data):
    out = []
    for b in data:
        if b >= 0x80:
            out.append(TOKEN_TO_STR.get(b, "?"))
        else:
            out.append(chr(b))
    return "".join(out)


class Program:
    def __init__(self):
        self.mem = bytearray(b"\x00\x00")

    def _lines(self):
        pos = 0
        while not (self.mem[pos] == 0 and self.mem[pos + 1] == 0):
            link = self.mem[pos] | (self.mem[pos + 1] << 8)
            lineno = self.mem[pos + 2] | (self.mem[pos + 3] << 8)
            end = self.mem.index(0, pos + 4)
            yield pos, lineno, bytes(self.mem[pos + 4:end])
            pos = link

    def insert_line(self, lineno, tokens):
        entries = [e for e in ((ln, t) for _, ln, t in self._lines()) if e[0] != lineno]
        entries.append((lineno, tokens))
        entries.sort(key=lambda e: e[0])
        mem = bytearray()
        offsets = []
        for ln, t in entries:
            offsets.append(len(mem))
            mem += bytes([0, 0, ln & 0xFF, ln >> 8]) + t + b"\x00"
        for i, off in enumerate(offsets):
            nxt = offsets[i + 1] if i + 1 < len(offsets) else len(mem)
            mem[off] = nxt & 0xFF
            mem[off + 1] = nxt >> 8
        mem += b"\x00\x00"
        self.mem = mem

    def list_text(self):
        out = []
        for _, ln, t in self._lines():
            out.append("%d %s" % (ln, detokenize(t)))
        return "\n".join(out)


def parse_line_number(text):
    i = 0
    while i < len(text) and text[i] == " ":
        i += 1
    j = i
    while j < len(text) and text[j].isdigit():
        j += 1
    if j == i:
        return None, text
    return int(text[i:j]), text[j:]
