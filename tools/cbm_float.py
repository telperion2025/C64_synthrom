"""Reference model of the CBM 5-byte floating-point format and arithmetic.

Packed (variables, constants): [exponent, m1, m2, m3, m4]. Exponent 0 means
zero; otherwise value = 0.1m1m2m3m4 (binary, the leading 1 implied) *
2^(exponent-128), and bit 7 of m1 holds the sign (1 = negative). So 1.0 is
81 00 00 00 00 and -1.0 is 81 80 00 00 00.

Unpacked (the floating accumulator): exponent, a 32-bit mantissa with the
leading 1 present, a separate sign, and one extra rounding byte below the
mantissa. The model keeps mantissa + rounding byte as one 40-bit integer.

The arithmetic is the documented behaviour, measured against the stock ROM in
VICE as a black box (tools/vice_test.py fp cases); it is the oracle for the
ROM's FP package (src/basic/fp.asm):

- add/sub: the smaller operand is shifted right into the rounding byte; bits
  shifted past it are dropped. A carry shifts the sum right one place.
- mul: a 40-bit shift-and-add product (see _mul40), bits below dropped.
- div: the 40-bit quotient (dividend mantissa * 2^40 / divisor mantissa),
  truncated.
- the result is normalized (shifted left, zeros in); storing it rounds: the
  mantissa goes up by one when bit 7 of the rounding byte is set.
"""

BIAS = 128  # the exponent byte of 2^0 (a value of 0.5 to 1)
M40 = (1 << 40) - 1  # mask for mantissa + rounding byte


# Bring (exponent, 40-bit mantissa, sign) into the normal form: the top
# mantissa bit set. Each shift is made up for in the exponent. Too small a
# result becomes zero without an error, too large a one is ?OVERFLOW, as in
# BASIC.
def _norm(exp, m, sign):
    if m == 0:  # no bits at all: zero
        return (0, 0, 0)
    while m >> 40:  # a carry out of the top: move right
        m >>= 1
        exp += 1
    while not (m >> 39):  # leading zeros: move left, zeros come in
        m <<= 1
        exp -= 1
    if exp <= 0:  # underflow
        return (0, 0, 0)
    if exp > 255:  # the exponent has to fit a byte
        raise OverflowError("?OVERFLOW ERROR")
    return (exp, m & M40, sign)


def _mul40(arg32, fac40):
    """The 40-bit product: the accumulator's bytes, lowest first, are the
    multiplier. For each bit (lowest first) arg32 is added to the top 32
    bits when it is set, then the product moves one place right (bits fall
    off the bottom). A zero byte moves the product eight places; each
    further zero byte in a row moves it nine (measured on the stock ROM)."""
    acc = 0
    prev_zero = False
    for k in range(5):  # the rounding byte first, then m4, m3, m2, m1
        byte = (fac40 >> (8 * k)) & 0xFF
        if byte == 0:
            acc >>= 9 if prev_zero else 8  # no bit set: only the move, a byte at a time
            prev_zero = True
            continue
        prev_zero = False
        for _ in range(8):
            if byte & 1:  # this multiplier bit is set: add
                acc += arg32 << 8  # in line with the top 32 of the 40 bits
            acc >>= 1  # one place down for the next bit
            byte >>= 1
    return acc


class CbmFloat:
    """exp (0 = zero), m (40 bits: mantissa with leading 1, then the
    rounding byte), sign (0/1)."""

    # raw=True takes the three parts as they are (for values that are known to
    # be normal, or that must keep the odd left-over bytes the ROM leaves);
    # otherwise they are normalized first.
    def __init__(self, exp=0, m=0, sign=0, raw=False):
        if raw:
            self.exp, self.m, self.sign = exp, m, sign
        else:
            self.exp, self.m, self.sign = _norm(exp, m, sign)

    # -- conversions -----------------------------------------------------
    # Unpack 5 bytes as they lie in memory. The sign bit's place in m1 is
    # where the leading 1 belongs, so it is put back with OR $80.
    @classmethod
    def from_bytes(cls, b):
        assert len(b) == 5
        if b[0] == 0:  # exponent 0: the other bytes mean nothing
            return cls()
        m = ((b[1] | 0x80) << 32) | (b[2] << 24) | (b[3] << 16) | (b[4] << 8)
        return cls(b[0], m, b[1] >> 7, raw=True)

    @classmethod
    # Take x apart by hand into a mantissa in [0.5, 1) and a power of two, so
    # that the 32-bit rounding is under our control.
    def from_float(cls, x):
        """Nearest packed value to a Python float (round half up)."""
        if x == 0:
            return cls()
        sign = 1 if x < 0 else 0
        x = abs(x)
        exp = 0
        while x >= 1.0:  # too large: halve
            x /= 2.0
            exp += 1
        while x < 0.5:  # too small: double
            x *= 2.0
            exp -= 1
        m = int(x * (1 << 32) + 0.5)  # 32 mantissa bits, half rounds up
        if m >> 32:  # rounding carried out of the top (.1111.. to 1.0)
            m >>= 1
            exp += 1
        return cls(exp + BIAS, m << 8, sign)

    @classmethod
    # Exact for up to 40 bits: the number's own top bit becomes the leading 1.
    def from_int(cls, n):
        if n == 0:
            return cls()
        mag = abs(n)
        bits = mag.bit_length()  # so 2^(bits-1) <= mag < 2^bits
        return cls(BIAS + bits, mag << (40 - bits), 1 if n < 0 else 0)

    def rounded(self):
        """The value as stored: rounding byte folded into the mantissa."""
        if self.exp == 0:
            return CbmFloat()
        m = self.m >> 8  # drop the rounding byte ...
        exp = self.exp
        if self.m & 0x80:  # ... but its top bit rounds the mantissa up
            m += 1
            if m >> 32:  # all ones plus one: the carry makes it 0.1000..
                m >>= 1
                exp += 1
        if exp > 255:
            raise OverflowError("?OVERFLOW ERROR")
        return CbmFloat(exp, m << 8, self.sign, raw=True)

    # Pack into 5 bytes, rounding first; the leading 1 gives way to the sign.
    def to_bytes(self):
        if self.exp == 0:
            m = self.m >> 8          # usually 0; see div's underflow
            return bytes([0, (m >> 24) & 0x7F, (m >> 16) & 0xFF, (m >> 8) & 0xFF, m & 0xFF])
        r = self.rounded()
        if r.exp == 0:
            return bytes(5)
        m = r.m >> 8
        return bytes([r.exp, ((m >> 24) & 0x7F) | (r.sign << 7),
                      (m >> 16) & 0xFF, (m >> 8) & 0xFF, m & 0xFF])

    # The value as a Python float; 53 bits hold all 40 without loss.
    def to_float(self):
        if self.exp == 0:
            return 0.0
        v = self.m / float(1 << 40) * (2.0 ** (self.exp - BIAS))
        return -v if self.sign else v

    def to_int(self):
        """Truncated toward zero."""
        v = self.to_float()
        return int(v)

    # -- arithmetic ------------------------------------------------------
    # Change the sign; zero has none, so it stays as it is.
    def neg(self):
        if self.exp == 0:
            return self
        return CbmFloat(self.exp, self.m, self.sign ^ 1, raw=True)

    # Add as the ROM does. The operand with the larger exponent (or mantissa,
    # for equal exponents) stays in place and the other moves to it.
    def add(self, other):
        a, b = self, other
        if a.exp == 0:  # 0 + b
            return b
        if b.exp == 0:  # a + 0
            return a
        if (a.exp, a.m) < (b.exp, b.m):  # make a the larger in size
            a, b = b, a
        d = a.exp - b.exp  # how many places b has to move
        bm = b.m >> d if d < 48 else 0  # bits below the rounding byte are lost
        if a.sign == b.sign:
            return CbmFloat(a.exp, a.m + bm, a.sign)  # same sign: add the sizes
        return CbmFloat(a.exp, a.m - bm, a.sign)  # different: a's sign wins, since a is larger

    # a - b is a + (-b).
    def sub(self, other):
        return self.add(other.neg())

    def mul(self, other):
        """self (a packed operand: its rounding byte is not used) times
        other (the accumulator: all 40 bits take part)."""
        if self.exp == 0:
            # a zero operand: zero, the accumulator's bytes left in it
            return CbmFloat(0, other.m, 0, raw=True)
        if other.exp == 0:
            return other
        # exponents add; one bias too many comes off
        return CbmFloat(self.exp + other.exp - BIAS, _mul40(self.m >> 8, other.m),
                        self.sign ^ other.sign)  # the signs differ: negative

    def div(self, other):
        """self (a packed operand) over other (the accumulator, rounded
        first). The quotient has 33 significant bits; the rest are 0."""
        if other.exp == 0:
            raise ZeroDivisionError("?DIVISION BY ZERO ERROR")
        d = other.rounded()  # the divisor loses its rounding byte first
        if self.exp == 0:
            return CbmFloat(0, d.m, 0, raw=True)
        q = ((self.m >> 8) << 40) // (d.m >> 8)  # 32-bit over 32-bit, 40 quotient bits
        q = q >> 7 << 7  # only the top 33 are worked out by the ROM
        e = self.exp - d.exp + BIAS  # exponents subtract; the bias goes back on
        if q >> 40:  # the quotient was 1 or more: move right
            q >>= 1
            e += 1
        if e < 0:
            # underflow: zero, with the divisor's bytes left in the
            # accumulator (what the stock ROM stores for such a result)
            return CbmFloat(0, d.m, 0, raw=True)
        if e == 0:
            # exponent exactly 0: zero, the quotient's bytes stay
            return CbmFloat(0, q, 0, raw=True)
        return CbmFloat(e, q, self.sign ^ d.sign)

    def mul10(self):
        """x * 10 as BASIC's number conversions do it: x rounded, times 4
        (exponent + 2) plus x, times 2."""
        r = self.rounded()
        if r.exp == 0:
            return r
        # 4x + x = 5x, and the doubling is just one more in the exponent.
        s = CbmFloat(r.exp + 2, r.m, r.sign, raw=True).add(r)
        if s.exp + 1 > 255:
            raise OverflowError("?OVERFLOW ERROR")
        return CbmFloat(s.exp + 1, s.m, s.sign, raw=True)

    def div10(self):
        """x / 10: x rounded, divided by the constant 10."""
        return self.rounded().div(CbmFloat.from_int(10))

    def cmp(self, other):
        """-1, 0 or 1 comparing self (the accumulator) with other (a packed
        number). The accumulator's rounding bit is added to its last
        mantissa byte only, as a 9-bit value: no carry into the bytes above
        (measured on the stock ROM)."""
        # Compare the signs first (zero counts as a sign of its own); if they
        # differ, the sizes do not matter.
        sa = 0 if self.exp == 0 else (-1 if self.sign else 1)
        sb = 0 if other.exp == 0 else (-1 if other.sign else 1)
        if sa != sb:
            return -1 if sa < sb else 1
        if sa == 0:
            return 0
        # Same sign: compare (exponent, upper 24 bits, lowest byte) in order.
        # Python compares tuples item by item, like the ROM's byte loop.
        m = self.m >> 8
        ka = (self.exp, m >> 8, (m & 0xFF) + (1 if self.m & 0x80 else 0))
        om = other.m >> 8
        kb = (other.exp, om >> 8, om & 0xFF)
        if ka == kb:
            return 0
        r = 1 if ka > kb else -1
        return -r if sa < 0 else r  # both negative: the larger size is the smaller number

    def __repr__(self):
        return "CbmFloat(%s = %r)" % (self.to_bytes().hex(), self.to_float())


# -- number conversions (BASIC's FOUT and FIN) -------------------------------

# The constants FOUT and FIN use, from their packed bytes: the decimal limits
# between which a number has nine digits before the point.
_ONE = CbmFloat.from_int(1)
_HALF = CbmFloat.from_bytes(bytes([0x80, 0, 0, 0, 0]))
_E9 = CbmFloat.from_bytes(bytes([0x9E, 0x6E, 0x6B, 0x28, 0x00]))  # 1E9
_LO = CbmFloat.from_bytes(bytes([0x9B, 0x3E, 0xBC, 0x1F, 0xFD]))   # 99999999.9
_HI = CbmFloat.from_bytes(bytes([0x9E, 0x6E, 0x6B, 0x27, 0xFE]))   # 999999999.5


def fout(x):
    """The text BASIC prints for x (no trailing space): a space or minus,
    then up to nine significant digits; E notation outside 0.01 ..
    999999999. x below 1 is first multiplied by 10^9; then times ten while
    at most 99999999.9, over ten while above 999999999.5; plus 0.5, the
    integer part gives the digits."""
    sign = "-" if x.sign else " "  # BASIC leaves a space where the minus would be
    if x.exp == 0:
        return sign + "0"
    x = CbmFloat(x.exp, x.m, 0, raw=True)  # work on the size; the sign is already printed
    # dexp is the power of ten taken out so far: the value is always x *
    # 10^dexp.
    dexp = 0
    if x.cmp(_ONE) < 0:
        x = _E9.mul(x)
        dexp = -9
    # Bring x into 99999999.9 .. 999999999.5: nine digits before the point.
    while x.cmp(_LO) <= 0:
        x = x.mul10()
        dexp -= 1
    while x.cmp(_HI) > 0:
        x = x.div10()
        dexp += 1
    x = _HALF.add(x)  # round at the ninth digit
    n = int(x.to_float())  # cut off the fraction
    # The rounding made it ten digits (999999999.5 and up): drop one.
    if n >= 10 ** 9:
        n //= 10
        dexp += 1
    digits = ("%09d" % n).rstrip("0") or "0"  # trailing zeros are not printed
    e10 = dexp + 8  # decimal exponent of the first digit
    if -3 < e10 < 9:  # 0.01 .. 999999999 print without an E
        if e10 < 0:
            s = "." + "0" * (-e10 - 1) + digits  # zeros between the point and the first digit
        else:
            s = digits[:e10 + 1].ljust(e10 + 1, "0")  # digits before the point, filled with zeros
            if len(digits) > e10 + 1:
                s += "." + digits[e10 + 1:]
    else:
        # E notation: one digit, the others after a point, a sign and always
        # two exponent digits.
        s = digits[0] + ("." + digits[1:] if len(digits) > 1 else "")
        s += "E" + ("+" if e10 >= 0 else "-") + "%02d" % abs(e10)
    return sign + s


def fin(text):
    """(value, characters used) for the number at the start of text, as
    BASIC reads one: spaces skipped, a sign, digits and a point, then E with
    a sign and digits. Each digit: x rounded, times ten, plus the digit;
    then times or over ten for the exponent."""
    chars = [c for c in text]
    i = 0

    # The next character that is not a space, without using it up; "" at the
    # end. Spaces inside a number do not count, as in BASIC.
    def peek():
        nonlocal i
        while i < len(chars) and chars[i] == " ":
            i += 1
        return chars[i] if i < len(chars) else ""

    x = CbmFloat()
    neg = False
    after_point = 0  # digits seen after the point
    point = False
    c = peek()
    if c in ("-", "+"):
        neg = c == "-"
        i += 1
    while True:
        c = peek()
        if c.isdigit():
            # x * 10 + digit, rounding in between as the ROM does
            x = x.mul10().rounded().add(CbmFloat.from_int(int(c)))
            if point:
                after_point += 1
        elif c == "." and not point:
            point = True
        else:  # a second point, or anything else, ends the number
            break
        i += 1
    e = 0
    if peek() == "E":
        i += 1
        esign = 1
        c = peek()
        if c in ("-", "+"):
            esign = -1 if c == "-" else 1
            i += 1
        while peek().isdigit():
            # 60 is far too large either way: enough to overflow or give 0
            e = e * 10 + int(peek()) if e < 10 else 60
            i += 1
        e *= esign
    n = e - after_point  # every digit after the point is a division by ten
    while n > 0:
        x = x.mul10()
        n -= 1
    while n < 0:
        x = x.div10()
        n += 1
    if neg:
        # -0 keeps its sign bit, as in the ROM
        x = x.neg() if x.exp else CbmFloat(0, x.m, x.sign ^ 1, raw=True)
    return x, i
