"""Jiffy clock (TI) oracle: 24-bit little-endian count at $A2/$A1/$A0,
rolling over at 5,184,000 jiffies (24 h at 60 Hz). The KERNAL does not use
the CIA TOD. Oracle for the M5 clock routines.
"""

JIFFIES_PER_SECOND = 60
ROLLOVER = 24 * 3600 * JIFFIES_PER_SECOND  # 5,184,000


class JiffyClock:
    def __init__(self):
        self.jiffies = 0

    def set(self, j):  # (past midnight starts again at 0)
        self.jiffies = j % ROLLOVER

    def read(self):
        return self.jiffies

    def tick(self, n=1):
        self.set(self.jiffies + n)

    # The three bytes as they lie at $A2, $A1 and $A0.
    def lo(self):
        return self.jiffies & 0xFF

    def mid(self):
        return (self.jiffies >> 8) & 0xFF

    def hi(self):
        return (self.jiffies >> 16) & 0xFF
