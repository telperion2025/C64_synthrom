"""Transcendental / math functions over the CBM float reference model.

Reference for the ROM FP package (spec §5, TBD #4). Trig in radians, matching
CBM BASIC. RND: CBM law is RND(0) = clock-derived, RND(positive) = PRNG
sequence; the exact ROM PRNG recurrence is [TBD] vs VICE — the sequence here
is a documented placeholder, not the ROM's.
"""

import math

from cbm_float import CbmFloat


# Make a CBM float function from a Python one: convert, compute in double
# precision, round to the 5-byte format.
def _wrap(fn):
    def f(x):
        return CbmFloat.from_float(fn(x.to_float()))
    return f


sqr = _wrap(math.sqrt)
log = _wrap(math.log)
exp = _wrap(math.exp)
sin = _wrap(math.sin)
cos = _wrap(math.cos)
tan = _wrap(math.tan)
atn = _wrap(math.atan)


# A stand-in generator (a linear congruential one) with values from 0 up to 1.
# It is not the sequence the ROM gives.
class Rnd:
    def __init__(self, seed=1.0):
        self.state = seed

    def next(self):
        self.state = (self.state * 1103515245.0 + 12345.0) % (2.0 ** 31)
        return self.state / (2.0 ** 31)


# RND(x). With no clock in the model, x = 0 and x > 0 both take the next
# number.
def rnd(x, rng=None):
    rng = rng or Rnd()
    if x.to_float() == 0:
        return CbmFloat.from_float(rng.next())
    return CbmFloat.from_float(rng.next())
