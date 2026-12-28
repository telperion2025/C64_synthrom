"""BASIC V2 token and error-message tables (documented dialect, spec §3.4).

Token values per the C64 Programmer's Reference Guide: $80 END ... $CB GO,
pi at $FF.
"""

# Statements are $80-$A2, words used inside statements $A3-$A9, operators
# $AA-$B3, functions $B4-$CA, and GO (for "GO TO") is $CB.
TOKENS = {
    0x80: "END", 0x81: "FOR", 0x82: "NEXT", 0x83: "DATA", 0x84: "INPUT#",
    0x85: "INPUT", 0x86: "DIM", 0x87: "READ", 0x88: "LET", 0x89: "GOTO",
    0x8A: "RUN", 0x8B: "IF", 0x8C: "RESTORE", 0x8D: "GOSUB", 0x8E: "RETURN",
    0x8F: "REM", 0x90: "STOP", 0x91: "ON", 0x92: "WAIT", 0x93: "LOAD",
    0x94: "SAVE", 0x95: "VERIFY", 0x96: "DEF", 0x97: "POKE", 0x98: "PRINT#",
    0x99: "PRINT", 0x9A: "CONT", 0x9B: "LIST", 0x9C: "CLR", 0x9D: "CMD",
    0x9E: "SYS", 0x9F: "OPEN", 0xA0: "CLOSE", 0xA1: "GET", 0xA2: "NEW",
    0xA3: "TAB(", 0xA4: "TO", 0xA5: "FN", 0xA6: "SPC(", 0xA7: "THEN",
    0xA8: "NOT", 0xA9: "STEP", 0xAA: "+", 0xAB: "-", 0xAC: "*", 0xAD: "/",
    0xAE: "^", 0xAF: "AND", 0xB0: "OR", 0xB1: ">", 0xB2: "=", 0xB3: "<",
    0xB4: "SGN", 0xB5: "INT", 0xB6: "ABS", 0xB7: "USR", 0xB8: "FRE",
    0xB9: "POS", 0xBA: "SQR", 0xBB: "RND", 0xBC: "LOG", 0xBD: "EXP",
    0xBE: "COS", 0xBF: "SIN", 0xC0: "TAN", 0xC1: "ATN", 0xC2: "PEEK",
    0xC3: "LEN", 0xC4: "STR$", 0xC5: "VAL", 0xC6: "ASC", 0xC7: "CHR$",
    0xC8: "LEFT$", 0xC9: "RIGHT$", 0xCA: "MID$", 0xCB: "GO",
    0xFF: "π",
}

# The error texts in their order: the first is error 1. BASIC prints "?", the
# text and " ERROR".
ERRORS = [
    "TOO MANY FILES", "FILE OPEN", "FILE NOT OPEN", "FILE NOT FOUND",
    "DEVICE NOT PRESENT", "NOT INPUT FILE", "NOT OUTPUT FILE",
    "MISSING FILENAME", "ILLEGAL DEVICE NUMBER", "NEXT WITHOUT FOR",
    "REDIM'D ARRAY", "RETURN WITHOUT GOSUB", "UNDEF'D STATEMENT",
    "SYNTAX ERROR", "TYPE MISMATCH", "STRING TOO LONG", "FORMULA TOO COMPLEX",
    "CAN'T CONTINUE", "UNDEF'D FUNCTION", "OVERFLOW", "OUT OF DATA",
    "ILLEGAL QUANTITY", "OUT OF MEMORY", "DIVISION BY ZERO",
]

PRINT_ABBREV = {"?": 0x99}  # the one abbreviation that is a character of its own
