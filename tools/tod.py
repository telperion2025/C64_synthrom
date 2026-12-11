"""CIA1 TOD clock oracle: 1/60s jiffy counter, SETTIM/RDTIM/UDTIM semantics.

TOD registers at $DC08-$DC0B (tenths, seconds, minutes, hours, PM bit).
Oracle for the M5 long-tail clock routines.
"""

JIFFIES_PER_SECOND = 60


class TodClock:
    def __init__(self):
        self.jiffies = 0

    def set(self, jiffies):
        self.jiffies = jiffies % (24 * 3600 * JIFFIES_PER_SECOND)

    def read(self):
        return self.jiffies

    def tick(self, n=1):
        self.set(self.jiffies + n)

    def to_tod(self):
        t = self.jiffies
        tenths = (t % JIFFIES_PER_SECOND) // 10
        t //= JIFFIES_PER_SECOND
        s = t % 60
        m = (t // 60) % 60
        h = (t // 3600) % 24
        pm = 1 if h >= 12 else 0
        h12 = h % 12
        if h12 == 0:
            h12 = 12
        return (tenths, s, m, h12, pm)

    def from_tod(self, tenths, s, m, h12, pm):
        h = h12 % 12 + (12 if pm else 0)
        total = ((h * 60 + m) * 60 + s) * JIFFIES_PER_SECOND + tenths * 10
        self.set(total)
        return self.jiffies
