"""Reference model of the CBM 5-byte floating-point format (MBF).

Layout: [exponent, m1, m2, m3, m4]; value = (-1)^sign * mantissa * 2^(exp-128),
mantissa normalized so bit 7 of m1 is set; sign is bit 7 of m4; zero has exp=0.
Test oracle for the ROM's FP package (spec §5).
"""

BIAS = 128


def _norm(exp, m, sign):
    if m == 0:
        return (0, 0, 0)
    while m & 0x100000000:
        m = (m >> 1) | (m & 1)
        exp += 1
    m &= 0xFFFFFFFF
    if m == 0:
        return (0, 0, 0)
    while not (m & 0x80000000):
        m <<= 1
        exp -= 1
    if exp <= 0:
        return (0, 0, 0)
    if exp > 255:
        raise OverflowError("float overflow")
    return (exp, m, sign)


class CbmFloat:
    def __init__(self, exp=0, mant=0, sign=0):
        self.exp, self.mant, self.sign = _norm(exp, mant, sign)

    @classmethod
    def from_bytes(cls, b):
        assert len(b) == 5
        mant = (b[1] << 24) | (b[2] << 16) | (b[3] << 8) | b[4]
        sign = mant >> 31
        return cls(b[0], mant & 0x7FFFFFFF, sign)

    @classmethod
    def from_float(cls, x):
        if x == 0:
            return cls()
        sign = 1 if x < 0 else 0
        x = abs(x)
        exp = 0
        while x >= 1.0:
            x /= 2.0
            exp += 1
        while x < 0.5:
            x *= 2.0
            exp -= 1
        mant = int(x * (1 << 32))
        if mant & 0x100000000:
            mant >>= 1
            exp += 1
        return cls(exp + BIAS, mant, sign)

    @classmethod
    def from_int(cls, n):
        if n == 0:
            return cls()
        sign = 1 if n < 0 else 0
        m = abs(n)
        exp = BIAS + m.bit_length()
        mant = m << (32 - m.bit_length())
        return cls(exp, mant, sign)

    def to_bytes(self):
        return bytes([self.exp,
                      (self.mant >> 24) & 0xFF,
                      (self.mant >> 16) & 0xFF,
                      (self.mant >> 8) & 0xFF,
                      (self.mant & 0xFF) | (0x80 if self.sign else 0)])

    def to_float(self):
        if self.exp == 0:
            return 0.0
        return ((-1) ** self.sign) * (self.mant / float(1 << 32)) * (2.0 ** (self.exp - BIAS))

    def to_int(self):
        return round(self.to_float())

    def neg(self):
        return CbmFloat(self.exp, self.mant, self.sign ^ 1) if self.exp else self

    def add(self, other):
        if self.exp == 0:
            return CbmFloat(other.exp, other.mant, other.sign)
        if other.exp == 0:
            return CbmFloat(self.exp, self.mant, self.sign)
        a, b = (self, other) if self.exp >= other.exp else (other, self)
        shift = a.exp - b.exp
        bm = b.mant >> shift if shift <= 32 else 0
        if shift < 32 and (b.mant << (32 - shift)) & 0x80000000:
            bm += 1
        if a.sign == b.sign:
            return CbmFloat(a.exp, a.mant + bm, a.sign)
        if a.mant >= bm:
            return CbmFloat(a.exp, a.mant - bm, a.sign)
        return CbmFloat(a.exp, bm - a.mant, b.sign)

    def sub(self, other):
        return self.add(other.neg())

    def mul(self, other):
        if self.exp == 0 or other.exp == 0:
            return CbmFloat()
        m = self.mant * other.mant
        exp = self.exp + other.exp - BIAS
        m >>= 32
        return CbmFloat(exp, m, self.sign ^ other.sign)

    def div(self, other):
        if other.exp == 0:
            raise ZeroDivisionError("division by zero")
        if self.exp == 0:
            return CbmFloat()
        m = (self.mant << 31) // other.mant
        exp = self.exp - other.exp + BIAS + 1
        return CbmFloat(exp, m, self.sign ^ other.sign)

    def cmp(self, other):
        if self.sign != other.sign:
            return -1 if self.sign else 1
        if self.exp != other.exp or self.mant != other.mant:
            gt = self.exp > other.exp or (self.exp == other.exp and self.mant > other.mant)
            r = 1 if gt else -1
            return r if not self.sign else -r
        return 0
