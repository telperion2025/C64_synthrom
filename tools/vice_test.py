#!/usr/bin/env python3
"""VICE acceptance harness: boot the built images in headless x64sc and check
observable behaviour (screen RAM, zero page) through the remote monitor.

VICE outranks every in-repo check. Each case starts a fresh x64sc in its own
process group and kills the whole group afterwards, so a stale emulator on
the monitor port can never answer for a later run.

Usage:  python3 tools/vice_test.py [case ...]      (make vice-test)

Needs x64sc (VICE) and xvfb-run on PATH. The character generator is 4096
zero bytes generated into build/ at run time: the checks read screen RAM, not
pixels, so no stand-in font is needed (and none may be committed).
"""

import os
import signal
import socket
import subprocess
import sys
import time

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
BUILD = os.path.join(ROOT, "build")
KERNAL = os.path.join(BUILD, "synth-kernal.bin")
BASIC = os.path.join(BUILD, "synth-basic.bin")
CHARGEN = os.path.join(BUILD, "blank-chargen.bin")


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def screen_code_to_ascii(b):
    """Screen code (upper-case/graphics set) to ASCII, as the PRG documents."""
    b &= 0x7F  # ignore reverse video
    if b == 0x00:
        return "@"
    if 0x01 <= b <= 0x1A:
        return chr(0x40 + b)
    if 0x1B <= b <= 0x1F:
        return "[\\]^_"[b - 0x1B]
    if 0x20 <= b <= 0x3F:
        return chr(b)
    return "?"


class Vice:
    """One headless x64sc session driven over the remote monitor."""

    def __init__(self, extra_args=(), boot_s=4.0):
        self.port = free_port()
        self.extra_args = list(extra_args)
        self.boot_s = boot_s
        self.proc = None
        self.sock = None

    # -- lifecycle -------------------------------------------------------
    def __enter__(self):
        if not os.path.exists(CHARGEN):
            with open(CHARGEN, "wb") as f:
                f.write(bytes(4096))
        self.log = open(os.path.join(BUILD, "vice-%d.log" % self.port), "w")
        # Own X server (not xvfb-run) so key events can be sent to VICE's
        # window with xdotool. Xvfb leads a new process group; x64sc joins
        # it, and close() kills the whole group.
        self.display = self._free_display()
        self.xvfb = subprocess.Popen(["Xvfb", self.display, "-screen", "0", "1024x768x24",
                                      "-nolisten", "tcp"],
                                     stdout=self.log, stderr=subprocess.STDOUT,
                                     process_group=0)
        self.pgid = self.xvfb.pid
        env = dict(os.environ, DISPLAY=self.display)
        deadline = time.time() + 10
        while subprocess.run(["xdpyinfo"], env=env, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL).returncode:
            if time.time() > deadline:
                self.close()
                raise RuntimeError("Xvfb did not start on %s" % self.display)
            time.sleep(0.1)
        cmd = ["x64sc", "-default", "-config", "/dev/null",
               "-kernal", KERNAL, "-basic", BASIC, "-chargen", CHARGEN,
               "-sounddev", "dummy", "-warp",
               "-remotemonitor", "-remotemonitoraddress",
               "ip4://127.0.0.1:%d" % self.port] + self.extra_args
        if "-drive8type" not in self.extra_args:
            cmd += ["-drive8type", "0"]
        self.env = env
        self.proc = subprocess.Popen(cmd, cwd=ROOT, stdout=self.log, env=env,
                                     stderr=subprocess.STDOUT, process_group=self.pgid)
        deadline = time.time() + 30
        while True:
            try:
                self.sock = socket.create_connection(("127.0.0.1", self.port), timeout=2)
                break
            except OSError:
                if time.time() > deadline or self.proc.poll() is not None:
                    self.close()
                    raise RuntimeError("x64sc remote monitor did not come up")
                time.sleep(0.2)
        self._drain(0.5)
        self.resume(self.boot_s)
        return self

    @staticmethod
    def _free_display():
        for n in range(90, 200):
            if not os.path.exists("/tmp/.X%d-lock" % n) and \
                    not os.path.exists("/tmp/.X11-unix/X%d" % n):
                return ":%d" % n
        raise RuntimeError("no free X display")

    def __exit__(self, *exc):
        self.close()

    def close(self):
        if self.sock is not None:
            try:
                self.sock.close()
            except OSError:
                pass
            self.sock = None
        pgid = getattr(self, "pgid", None)
        if pgid:
            try:
                os.killpg(pgid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            for p in (self.proc, getattr(self, "xvfb", None)):
                if p is not None:
                    p.wait()
            self.pgid = None
        self.proc = None
        self.xvfb = None

    # -- monitor ---------------------------------------------------------
    def _drain(self, quiet_s):
        out = b""
        self.sock.settimeout(quiet_s)
        while True:
            try:
                d = self.sock.recv(65536)
            except socket.timeout:
                break
            if not d:
                break
            out += d
        return out.decode("ascii", errors="replace")

    def cmd(self, line, quiet_s=0.4):
        """Send one monitor command (this stops the machine) and return output."""
        self.sock.sendall(line.encode("ascii") + b"\n")
        return self._drain(quiet_s)

    def resume(self, seconds):
        """Let the machine run (warp) for roughly this many host seconds."""
        self.sock.sendall(b"x\n")
        time.sleep(seconds)
        self._drain(0.2)

    def mem(self, start, end):
        out = self.cmd("m %04x %04x" % (start, end))
        data = {}
        for ln in out.splitlines():
            k = ln.find(">C:")
            if k < 0:
                continue
            ln = ln[k:]
            addr = int(ln[3:7], 16)
            want = min(16, end - addr + 1)
            toks = ln[7:].split()[:want]
            for k, t in enumerate(toks):
                data[addr + k] = int(t, 16)
        missing = [a for a in range(start, end + 1) if a not in data]
        if missing:
            raise RuntimeError("monitor read short at $%04x" % missing[0])
        return bytes(data[a] for a in range(start, end + 1))

    def poke(self, addr, values):
        self.cmd("> %04x %s" % (addr, " ".join("%02x" % v for v in values)))

    def regs(self):
        out = self.cmd("r")
        for ln in out.splitlines():
            if ln.startswith(".;"):
                return ln
        return out

    def screen(self):
        raw = self.mem(0x0400, 0x07E7)
        return ["".join(screen_code_to_ascii(b) for b in raw[r * 40:(r + 1) * 40]).rstrip()
                for r in range(25)]

    def type_keys(self, text, run_s=1.5):
        """Put up to 10 keys in the keyboard buffer via $0277/$C6 (the
        documented interface), let the machine consume them, repeat."""
        text = text.replace("\n", "\r")
        while text:
            chunk, text = text[:10], text[10:]
            self.poke(0x0277, [ord(c) for c in chunk])
            self.poke(0x00C6, [len(chunk)])
            self.resume(run_s)

    def press_keys(self, keys, hold_s=0.15, gap_s=0.15):
        """Type through VICE's emulated keyboard matrix: X key events go to
        the x64sc window, VICE maps them onto the CIA 1 matrix, and only the
        ROM's own SCNKEY can turn them into characters. The machine runs
        while the keys are sent. keys: list of X keysym names."""
        self.sock.sendall(b"x\n")
        time.sleep(0.3)
        self._drain(0.1)
        # No window manager: X focus follows the pointer, so put the pointer
        # over the largest visible x64sc window (the emulator screen).
        wids = subprocess.run(["xdotool", "search", "--onlyvisible", "--class", "x64sc"],
                              env=self.env, capture_output=True, text=True).stdout.split()
        best = None
        for w in wids:
            g = subprocess.run(["xdotool", "getwindowgeometry", "--shell", w], env=self.env,
                               capture_output=True, text=True).stdout
            kv = dict(l.split("=", 1) for l in g.split() if "=" in l)
            area = int(kv.get("WIDTH", 0)) * int(kv.get("HEIGHT", 0))
            if best is None or area > best[0]:
                best = (area, w, int(kv.get("WIDTH", 0)), int(kv.get("HEIGHT", 0)))
        if best:
            subprocess.run(["xdotool", "mousemove", "--window", best[1],
                            str(best[2] // 2), str(best[3] // 2)], env=self.env)
            subprocess.run(["xdotool", "windowfocus", best[1]], env=self.env,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        time.sleep(1.0)
        if not getattr(self, "_kbd_warm", False):
            # VICE 3.7.1 GTK under a bare Xvfb drops every key until the
            # first SPACE reaches it (seen: SFDX stays $40 while a letter is
            # held). Type SPACE + DEL once; BASIC's line editor nets it out.
            keys = ["space", "BackSpace"] + list(keys)
            self._kbd_warm = True
        for k in keys:
            subprocess.run(["xdotool", "keydown", k], env=self.env)
            time.sleep(hold_s)
            subprocess.run(["xdotool", "keyup", k], env=self.env)
            time.sleep(gap_s)
        time.sleep(0.5)

    def screenshot(self, path):
        self.cmd('screenshot "%s" 2' % path, quiet_s=1.0)


def read_png_rgb(path):
    """Minimal stdlib PNG reader (8-bit RGB/RGBA, non-interlaced) -> rows of (r,g,b)."""
    import struct
    import zlib
    with open(path, "rb") as f:
        data = f.read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    pos, idat, w = 8, b"", 0
    while pos < len(data):
        n, typ = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if typ == b"IHDR":
            w, h, depth, ctype, _, _, interlace = struct.unpack(">IIBBBBB", body)
            assert depth == 8 and ctype in (2, 6) and not interlace, "unsupported PNG"
            bpp = 3 if ctype == 2 else 4
        elif typ == b"IDAT":
            idat += body
        pos += 12 + n
    raw = zlib.decompress(idat)
    stride = w * bpp
    rows, prev = [], bytearray(stride)
    for y in range(h):
        ft = raw[y * (stride + 1)]
        line = bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0
            b = prev[i]
            c = prev[i - bpp] if i >= bpp else 0
            if ft == 1:
                line[i] = (line[i] + a) & 0xFF
            elif ft == 2:
                line[i] = (line[i] + b) & 0xFF
            elif ft == 3:
                line[i] = (line[i] + (a + b) // 2) & 0xFF
            elif ft == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 0xFF
        rows.append([tuple(line[x * bpp:x * bpp + 3]) for x in range(w)])
        prev = line
    return rows


# --- cases ---------------------------------------------------------------

def _find(lines, text):
    for i, ln in enumerate(lines):
        if text in ln:
            return i
    return -1


def case_boot_banner_ready(v):
    s = v.screen()
    assert _find(s, "**** SYNTH C64 BASIC V2 ****") >= 0, "\n".join(s)
    assert _find(s, "READY.") >= 0, "\n".join(s)


def case_jiffy_clock_advances(v):
    a = v.mem(0xA0, 0xA2)
    v.resume(1.0)
    b = v.mem(0xA0, 0xA2)
    ta = (a[0] << 16) | (a[1] << 8) | a[2]
    tb = (b[0] << 16) | (b[1] << 8) | b[2]
    assert tb > ta, "jiffy clock frozen at %06x" % ta
    assert tb - ta > 10, "jiffy clock advanced only %d" % (tb - ta)


def case_print_expression(v):
    v.type_keys("PRINT 2+3\r")
    s = v.screen()
    i = _find(s, "PRINT 2+3")
    assert i >= 0, "\n".join(s)
    assert s[i + 1].strip() == "5", "line after PRINT is %r\n%s" % (s[i + 1], "\n".join(s))
    assert "READY." in s[i + 2], "\n".join(s)


def case_program_list_run(v):
    v.type_keys("10 PRINT 7\r")
    v.type_keys("LIST\r")
    s = v.screen()
    i = _find(s, "LIST")
    assert i >= 0 and s[i + 1].strip() == "10 PRINT 7", "\n".join(s)
    v.type_keys("RUN\r")
    s = v.screen()
    i = _find(s, "RUN")
    assert i >= 0 and s[i + 1].strip() == "7", "\n".join(s)
    assert "READY." in s[i + 2], "\n".join(s)


def case_multiply_and_line_numbers(v):
    v.type_keys("PRINT 12*11\r")
    s = v.screen()
    i = _find(s, "PRINT 12*11")
    assert i >= 0 and s[i + 1].strip() == "132", "\n".join(s)
    v.type_keys("100 PRINT 1\r")
    v.type_keys("LIST\r")
    s = v.screen()
    i = _find(s, "LIST")
    assert i >= 0 and s[i + 1].strip() == "100 PRINT 1", "\n".join(s)


def case_screen_scrolls(v):
    for n in range(14):
        v.type_keys("PRINT %d\r" % (n + 1), run_s=0.6)
    s = v.screen()
    # 28 lines of output plus banner: the top must have scrolled away
    assert _find(s, "**** SYNTH") < 0, "\n".join(s)
    assert s[-1].strip() == "", "\n".join(s)
    assert s[-2].strip() == "READY." and s[-3].strip() == "14", "\n".join(s)


def case_screen_is_40_columns(v):
    """Screenshot: the background (blank font, so no glyph pixels) must be
    320 pixels wide and 200 high: 40 x 25 cells, not the 38-column window."""
    path = os.path.join(BUILD, "vice-40col.png")
    if os.path.exists(path):
        os.unlink(path)
    v.cmd('screenshot "%s" 2' % path, quiet_s=1.5)
    rows = read_png_rgb(path)
    mid = rows[len(rows) // 2]
    bg = mid[len(mid) // 2]
    xs = [x for x, px in enumerate(mid) if px == bg]
    width = xs[-1] - xs[0] + 1
    col = [r[len(mid) // 2] for r in rows]
    ys = [y for y, px in enumerate(col) if px == bg]
    height = ys[-1] - ys[0] + 1
    assert width == 320, "text window is %d px wide (38 columns = 304)" % width
    assert height == 200, "text window is %d px high" % height


def case_keyboard_matrix(v):
    """Keys pressed on VICE's emulated keyboard (not poked into the buffer):
    exercises CIA 1 setup, SCNKEY, debounce, SHIFT and the IRQ."""
    v.press_keys(["p", "r", "i", "n", "t", "space", "6", "asterisk", "7", "Return"])
    s = v.screen()
    i = _find(s, "PRINT 6*7")
    assert i >= 0, "typed line not echoed:\n" + "\n".join(s)
    assert s[i + 1].strip() == "42", "\n".join(s)
    assert "READY." in s[i + 2], "\n".join(s)
    v.press_keys(["1", "0", "space", "p", "r", "i", "n", "t", "space", "quotedbl",
                  "o", "k", "quotedbl", "Return", "r", "u", "n", "Return"])
    s = v.screen()
    i = _find(s, 'PRINT "OK"')
    assert i >= 0, "shifted quote not typed:\n" + "\n".join(s)
    j = _find(s, "RUN")
    assert j > i and s[j + 1].strip() == "OK", "\n".join(s)


CASES = [
    case_boot_banner_ready,
    case_jiffy_clock_advances,
    case_print_expression,
    case_program_list_run,
    case_multiply_and_line_numbers,
    case_screen_scrolls,
    case_screen_is_40_columns,
    case_keyboard_matrix,
]


def main(argv):
    for tool in ("x64sc", "Xvfb", "xdpyinfo", "xdotool"):
        if subprocess.run(["which", tool], stdout=subprocess.DEVNULL).returncode:
            print("vice-test: %s not found (apt-get install vice xvfb x11-utils xdotool)" % tool)
            return 2
    for img in (KERNAL, BASIC):
        if not os.path.exists(img):
            print("vice-test: %s missing; run make build" % img)
            return 2
    selected = [c for c in CASES if not argv or any(a in c.__name__ for a in argv)]
    failed = 0
    for case in selected:
        try:
            with Vice() as v:
                case(v)
            print("ok   %s" % case.__name__)
        except AssertionError as e:
            failed += 1
            print("FAIL %s:\n%s" % (case.__name__, e))
        except Exception as e:  # rig failure is a failure, not a pass
            failed += 1
            print("ERR  %s: %r" % (case.__name__, e))
    print("%d/%d passed (VICE)" % (len(selected) - failed, len(selected)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
