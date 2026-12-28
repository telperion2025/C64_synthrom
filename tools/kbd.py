"""Keyboard matrix oracle: CIA1 $DC00/$DC01 scan and STOP-key law.

Column select on $DC00, row bits on $DC01; STOP is row 7 of column 7 ($7F).
Oracle for do_stop / scnkey in src/kernal/kernal.asm.
"""

STOP_COL = 0x7F  # the column value that selects STOP's column
STOP_ROW_BIT = 0x80  # STOP is the row's top bit

# One bit low at a time: that column is selected.
COLS = [0xFE, 0xFD, 0xFB, 0xF7, 0xEF, 0xDF, 0xBF, 0x7F]


# The keyboard: which (column, row) keys are down.
class Keyboard:
    def __init__(self):
        self.pressed = set()

    def press(self, col, row):
        self.pressed.add((col, row))

    def release_all(self):
        self.pressed.clear()

    # What a scan of all columns finds: (column value, rows down) for each
    # column with a key in it.
    def scan(self):
        keys = []
        for ci, col in enumerate(COLS):
            rows = 0
            for ri in range(8):
                if (ci, ri) in self.pressed:
                    rows |= 1 << ri
            if rows:
                keys.append((col, rows))
        return keys

    # STOP alone in its column counts as pressed.
    def stop_pressed(self):
        for col, rows in self.scan():
            if col == STOP_COL:
                return rows == STOP_ROW_BIT
        return False
