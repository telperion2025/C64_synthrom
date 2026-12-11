"""Reference direct-mode runner: LET assignment + PRINT over the variable store.

Oracle for the 6502 statement layer. Variables are CBM floats keyed by
uppercase name with optional $ / % suffix.
"""

from basic_expr import ExprSyntaxError, TypeMismatch, evaluate
from basic_line import tokenize
from cbm_float import CbmFloat

LET = 0x88
PRINT = 0x99
EQ = 0xB2
INPUT = 0x85


def fmt(v):
    if isinstance(v, str):
        return v
    f = v.to_float()
    if f == int(f) and abs(f) < 1e15:
        return str(int(f))
    return repr(f)


def is_alpha(t):
    return t is not None and (0x41 <= t <= 0x5A or 0x61 <= t <= 0x7A)


class Runner:
    def __init__(self):
        self.vars = {}
        self.inputs = []

    def run_direct(self, text):
        toks = [t for t in tokenize(text) if t != 0x20]
        if not toks:
            return ""
        if toks[0] == INPUT:
            return self._input(toks[1:])
        if toks[0] == PRINT:
            try:
                return fmt(evaluate(toks[1:], self.vars))
            except TypeMismatch:
                return "?TYPE MISMATCH ERROR"
            except (ExprSyntaxError, ZeroDivisionError):
                return "?SYNTAX ERROR"
        if toks[0] == LET:
            toks = toks[1:]
            if not toks:
                return ""
        if is_alpha(toks[0]):
            name = chr(toks[0]).upper()
            i = 1
            if i < len(toks) and toks[i] in (0x24, 0x25):
                name += chr(toks[i])
                i += 1
            if i < len(toks) and toks[i] == EQ:
                try:
                    self.vars[name] = evaluate(toks[i + 1:], self.vars)
                except (ExprSyntaxError, TypeMismatch, ZeroDivisionError):
                    return "?SYNTAX ERROR"
                return ""
        return "?SYNTAX ERROR"

    def _input(self, toks):
        if not toks or not self.inputs:
            return "?SYNTAX ERROR"
        line = self.inputs.pop(0)
        name = chr(toks[0]).upper()
        i = 1
        if i < len(toks) and toks[i] in (0x24, 0x25):
            name += chr(toks[i])
            i += 1
        try:
            self.vars[name] = CbmFloat.from_float(float(line.strip()))
        except ValueError:
            return "?REDO FROM START"
        return ""
