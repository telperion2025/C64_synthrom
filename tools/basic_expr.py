"""Reference expression evaluator for the BASIC dialect (token-stream in, CBM float out).

Precedence: unary minus, ^, * /, + -. Operators are tokens $AA-$AE; parens,
numeric literals, variables (letter, optionally followed by $ or %).
Oracle for the 6502 evaluator.
"""

from cbm_float import CbmFloat


class ExprSyntaxError(Exception):
    pass


class TypeMismatch(Exception):
    pass


def evaluate(data, variables=None):
    variables = variables or {}
    toks = [t for t in data if t != 0x20]
    pos = [0]

    def peek():
        return toks[pos[0]] if pos[0] < len(toks) else None

    def advance():
        t = peek()
        pos[0] += 1
        return t

    def is_num_start(t):
        return t is not None and (0x30 <= t <= 0x39 or t == 0x2E)

    def is_alpha(t):
        return t is not None and (0x41 <= t <= 0x5A or 0x61 <= t <= 0x7A)

    def parse_relation():
        v = parse_expr()
        if peek() in (0xB1, 0xB2, 0xB3):
            op = advance()
            r = parse_expr()
            if isinstance(v, str) or isinstance(r, str):
                if not (isinstance(v, str) and isinstance(r, str)):
                    raise TypeMismatch("string vs number")
                ok = (v > r) if op == 0xB1 else (v == r) if op == 0xB2 else (v < r)
            else:
                a, b = v.to_float(), r.to_float()
                ok = (a > b) if op == 0xB1 else (a == b) if op == 0xB2 else (a < b)
            return CbmFloat.from_int(-1 if ok else 0)
        return v

    def parse_expr():
        v = parse_term()
        while peek() in (0xAA, 0xAB):
            op = advance()
            r = parse_term()
            if isinstance(v, str) or isinstance(r, str):
                raise TypeMismatch("arithmetic on string")
            v = v.add(r) if op == 0xAA else v.sub(r)
        return v

    def parse_term():
        v = parse_power()
        while peek() in (0xAC, 0xAD):
            op = advance()
            r = parse_power()
            if isinstance(v, str) or isinstance(r, str):
                raise TypeMismatch("arithmetic on string")
            v = v.mul(r) if op == 0xAC else v.div(r)
        return v

    def parse_power():
        v = parse_unary()
        if peek() == 0xAE:
            advance()
            r = parse_power()
            return CbmFloat.from_float(v.to_float() ** r.to_float())
        return v

    def parse_unary():
        if peek() == 0xAB:
            advance()
            return parse_unary().neg()
        return parse_primary()

    def parse_primary():
        t = peek()
        if t == 0x22:
            advance()
            chars = []
            while peek() is not None and peek() != 0x22:
                chars.append(chr(advance()))
            if peek() is None:
                raise ExprSyntaxError("unterminated string")
            advance()
            return "".join(chars)
        if t == 0xC2:
            advance()
            if advance() != 0x28:
                raise ExprSyntaxError("missing ( after LEN")
            v = parse_expr()
            if advance() != 0x29:
                raise ExprSyntaxError("missing )")
            if not isinstance(v, str):
                raise TypeMismatch("LEN of number")
            return CbmFloat.from_int(len(v))
        if t == 0x28:
            advance()
            v = parse_expr()
            if advance() != 0x29:
                raise ExprSyntaxError("missing )")
            return v
        if is_num_start(t):
            s = ""
            while is_num_start(peek()):
                s += chr(advance())
            return CbmFloat.from_float(float(s))
        if is_alpha(t):
            name = chr(advance()).upper()
            suffix = ""
            if peek() in (0x24, 0x25):
                suffix = chr(advance())
            name += suffix
            default = "" if suffix == "$" else CbmFloat()
            return variables.get(name, default)
        raise ExprSyntaxError("unexpected token $%02X" % t if t is not None else "unexpected end")

    v = parse_relation()
    if pos[0] != len(toks):
        raise ExprSyntaxError("trailing tokens")
    return v
