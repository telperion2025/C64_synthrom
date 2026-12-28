"""Reference model for BASIC line handling: tokenizer, program store, LIST.

Mirrors the 6502 implementation in src/basic/basic.asm; oracle for round-trip tests.
Line format in program memory: [link lo, link hi, line# lo, hi, tokens..., $00],
end of program marked by link $0000.
"""

from basic_tokens import TOKENS

TOKEN_TO_STR = dict(TOKENS)  # token value to keyword, for LIST

# Operators are single characters and get tokens as well.
CHAR_TO_TOKEN = {
    "+": 0xAA, "-": 0xAB, "*": 0xAC, "/": 0xAD, "^": 0xAE,
    ">": 0xB1, "=": 0xB2, "<": 0xB3,
}


# Turn a line of text into the bytes stored in memory. Text in quotes is kept
# as it is; keywords are found anywhere, even inside a word, as BASIC does.
def tokenize(text):
    out = bytearray()
    i = 0
    n = len(text)
    while i < n:
        c = text[i]
        if c == "?":  # ? is short for PRINT
            out.append(0x99)
            i += 1
            continue
        if c in CHAR_TO_TOKEN:
            out.append(CHAR_TO_TOKEN[c])
            i += 1
            continue
        if c == '"':
            j = text.find('"', i + 1)  # the closing quote, or the end of the line
            j = n if j == -1 else j
            out.extend(text[i:j + 1].encode("ascii"))
            i = j + 1
            continue
        if c.isalpha():
            # Try the keywords in token order, as the ROM's list is searched:
            # GOTO before GO, INPUT# before INPUT.
            upper = text[i:].upper()
            for tok in sorted(TOKENS):
                kw = TOKENS[tok]
                if upper.startswith(kw):
                    out.append(tok)
                    i += len(kw)
                    break
            else:  # for-else: no keyword starts here
                out.append(ord(c))
                i += 1
            continue
        out.append(ord(c))
        i += 1
    return bytes(out)


# The reverse, for LIST: tokens become keywords.
def detokenize(data):
    out = []
    for b in data:
        if b >= 0x80:
            out.append(TOKEN_TO_STR.get(b, "?"))
        else:
            out.append(chr(b))
    return "".join(out)


# The program text as it lies in memory from $0801, except that the links are
# offsets into `mem` instead of addresses.
class Program:
    def __init__(self):
        self.mem = bytearray(b"\x00\x00")  # an empty program is just the end marker

    # Follow the links; gives (offset, line number, token bytes) for each
    # line.
    def _lines(self):
        pos = 0
        while not (self.mem[pos] == 0 and self.mem[pos + 1] == 0):
            link = self.mem[pos] | (self.mem[pos + 1] << 8)
            lineno = self.mem[pos + 2] | (self.mem[pos + 3] << 8)
            end = self.mem.index(0, pos + 4)  # a 0 byte ends the line
            yield pos, lineno, bytes(self.mem[pos + 4:end])
            pos = link

    # Store a line, taking the place of one with the same number, and build
    # the memory again from the sorted list. The ROM moves the text up or down
    # instead; the result is the same.
    def insert_line(self, lineno, tokens):
        entries = [e for e in ((ln, t) for _, ln, t in self._lines()) if e[0] != lineno]
        entries.append((lineno, tokens))
        entries.sort(key=lambda e: e[0])
        mem = bytearray()
        offsets = []
        for ln, t in entries:
            # First the lines with links of 0, noting where each one starts
            # ...
            offsets.append(len(mem))
            mem += bytes([0, 0, ln & 0xFF, ln >> 8]) + t + b"\x00"
        # ... then each link is set to the start of the line after it.
        for i, off in enumerate(offsets):
            nxt = offsets[i + 1] if i + 1 < len(offsets) else len(mem)
            mem[off] = nxt & 0xFF
            mem[off + 1] = nxt >> 8
        mem += b"\x00\x00"  # the end marker
        self.mem = mem

    # The listing: line number, a space, the text.
    def list_text(self):
        out = []
        for _, ln, t in self._lines():
            out.append("%d %s" % (ln, detokenize(t)))
        return "\n".join(out)


# Split "10 PRINT" into (10, " PRINT"); (None, text) without a number.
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
