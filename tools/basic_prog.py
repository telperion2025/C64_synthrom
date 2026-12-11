"""Reference program interpreter: RUN stored lines with PRINT/LET/GOTO/END.

Oracle for the 6502 do_run. Step-limited so GOTO loops can't hang tests.
"""

from basic_expr import ExprSyntaxError, TypeMismatch, evaluate
from basic_line import Program
from basic_run import Runner, fmt
from cbm_float import CbmFloat

PRINT = 0x99
LET = 0x88
GOTO = 0x89
END = 0x80
IF = 0x8B
THEN = 0xA7
REM = 0x8F
SYS = 0x9E
FOR = 0x81
NEXT = 0x82
TO = 0xA4
STEP = 0xA9
EQ = 0xB2
GOSUB = 0x8D
RETURN = 0x8E


class StepLimit(Exception):
    pass


class Interpreter(Runner):
    def __init__(self):
        super().__init__()
        self.program = Program()
        self.loops = []
        self.callstack = []

    def execute(self, max_steps=10000):
        lines = [(ln, t) for _, ln, t in self.program._lines()]
        out = []
        pc = 0
        steps = 0
        while 0 <= pc < len(lines):
            steps += 1
            if steps > max_steps:
                raise StepLimit("step limit exceeded")
            ln, toks = lines[pc]
            toks = [t for t in toks if t != 0x20]
            if not toks:
                pc += 1
                continue
            t0 = toks[0]
            if t0 == END:
                break
            if t0 == REM:
                pc += 1
                continue
            if t0 == SYS:
                pc += 1
                continue
            if t0 == PRINT:
                try:
                    out.append(fmt(evaluate(toks[1:], self.vars)))
                except TypeMismatch:
                    out.append("?TYPE MISMATCH ERROR")
                except (ExprSyntaxError, ZeroDivisionError):
                    out.append("?SYNTAX ERROR")
                pc += 1
            elif t0 == LET:
                r = self._assign(toks[1:])
                if r:
                    out.append(r)
                pc += 1
            elif t0 == GOTO:
                target = self._parse_int(toks[1:])
                pc = next((i for i, (l, _) in enumerate(lines) if l == target), len(lines))
            elif t0 == 0x85:
                r = self._input_prog(toks[1:])
                if r:
                    out.append(r)
                pc += 1
            elif t0 == FOR:
                pc = self._do_for(toks, pc, lines)
            elif t0 == NEXT:
                pc = self._do_next(pc)
            elif t0 == GOSUB:
                target = self._parse_int(toks[1:])
                self.callstack.append(pc + 1)
                pc = next((i for i, (l, _) in enumerate(lines) if l == target), len(lines))
            elif t0 == RETURN:
                pc = self.callstack.pop() if self.callstack else len(lines)
            elif t0 == IF:
                then_idx = next((i for i, t in enumerate(toks) if t == THEN), len(toks))
                cond = toks[1:then_idx]
                rest = toks[then_idx + 1:] if then_idx < len(toks) else []
                try:
                    truth = evaluate(cond, self.vars).to_float()
                except (ExprSyntaxError, TypeMismatch, ZeroDivisionError):
                    truth = 0.0
                if truth == -1:
                    if rest and all(0x30 <= t <= 0x39 for t in rest):
                        pc = next((i for i, (l, _) in enumerate(lines)
                                   if l == self._parse_int(rest)), len(lines))
                    elif rest:
                        out.append(self._exec_inline(rest, lines))
                        pc += 1
                    else:
                        pc += 1
                else:
                    pc += 1
            elif 0x41 <= t0 <= 0x5A or 0x61 <= t0 <= 0x7A:
                r = self._assign(toks)
                if r:
                    out.append(r)
                pc += 1
            else:
                out.append("?SYNTAX ERROR")
                pc += 1
        return "\n".join(out)

    def _do_for(self, toks, pc, lines):
        rest = toks[1:]
        if not rest or not (0x41 <= rest[0] <= 0x5A or 0x61 <= rest[0] <= 0x7A):
            return pc + 1
        name = chr(rest[0]).upper()
        i = 1
        if i < len(rest) and rest[i] in (0x24, 0x25):
            name += chr(rest[i])
            i += 1
        if i >= len(rest) or rest[i] != EQ:
            return pc + 1
        rest = rest[i + 1:]
        to_idx = next((j for j, t in enumerate(rest) if t == TO), len(rest))
        start_toks = rest[:to_idx]
        rest = rest[to_idx + 1:] if to_idx < len(rest) else []
        step_idx = next((j for j, t in enumerate(rest) if t == STEP), len(rest))
        end_toks = rest[:step_idx]
        step_toks = rest[step_idx + 1:] if step_idx < len(rest) else []
        try:
            start = evaluate(start_toks, self.vars)
            end = evaluate(end_toks, self.vars)
            step = evaluate(step_toks, self.vars) if step_toks else CbmFloat.from_int(1)
        except (ExprSyntaxError, TypeMismatch, ZeroDivisionError):
            return pc + 1
        self.vars[name] = start
        self.loops.append({"var": name, "end": end.to_float(),
                           "step": step.to_float(), "pc": pc + 1})
        return pc + 1

    def _do_next(self, pc):
        if not self.loops:
            return pc + 1
        frame = self.loops[-1]
        cur = self.vars.get(frame["var"], CbmFloat()).to_float() + frame["step"]
        self.vars[frame["var"]] = CbmFloat.from_float(cur)
        cont = (cur <= frame["end"]) if frame["step"] >= 0 else (cur >= frame["end"])
        if cont:
            return frame["pc"]
        self.loops.pop()
        return pc + 1

    def _input_prog(self, toks):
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

    def _exec_inline(self, toks, lines):
        t0 = toks[0]
        if t0 == PRINT:
            try:
                return fmt(evaluate(toks[1:], self.vars))
            except TypeMismatch:
                return "?TYPE MISMATCH ERROR"
            except (ExprSyntaxError, ZeroDivisionError):
                return "?SYNTAX ERROR"
        if t0 == LET:
            return self._assign(toks[1:])
        if 0x41 <= t0 <= 0x5A or 0x61 <= t0 <= 0x7A:
            return self._assign(toks)
        return "?SYNTAX ERROR"

    def _assign(self, toks):
        if not toks:
            return "?SYNTAX ERROR"
        name = chr(toks[0]).upper()
        i = 1
        if i < len(toks) and toks[i] in (0x24, 0x25):
            name += chr(toks[i])
            i += 1
        if i >= len(toks) or toks[i] != 0xB2:
            return "?SYNTAX ERROR"
        try:
            self.vars[name] = evaluate(toks[i + 1:], self.vars)
        except TypeMismatch:
            return "?TYPE MISMATCH ERROR"
        except (ExprSyntaxError, ZeroDivisionError):
            return "?SYNTAX ERROR"
        return ""

    def _parse_int(self, toks):
        s = ""
        for t in toks:
            if 0x30 <= t <= 0x39:
                s += chr(t)
            else:
                break
        return int(s) if s else 0
