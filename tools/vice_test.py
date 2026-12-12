#!/usr/bin/env python3
"""VICE acceptance harness: boot the built images in headless x64sc and check
observable behaviour (screen RAM, zero page) through the remote monitor.

VICE outranks every in-repo check. Each case starts a fresh x64sc in its own
process group and kills the whole group afterwards, so a stale emulator on
the monitor port can never answer for a later run.

Usage:  python3 tools/vice_test.py [case ...]      (make vice-test)

Needs x64sc (VICE) and xvfb-run on PATH. Most cases run with a character
generator of 4096 zero bytes generated into build/ (they read screen RAM, not
pixels); the font cases run with our own build/synth-chargen.bin.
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
SYNTH_CHARGEN = os.path.join(BUILD, "synth-chargen.bin")
FONT_SRC = os.path.join(ROOT, "src", "chargen", "font.txt")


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
        for n in range(90, 400):
            lock = "/tmp/.X%d-lock" % n
            if os.path.exists(lock):
                try:
                    pid = int(open(lock).read().strip())
                    os.kill(pid, 0)
                    continue                    # a live X server owns it
                except (ValueError, ProcessLookupError, PermissionError, OSError):
                    pass                        # stale lock from a killed Xvfb
            sock = "/tmp/.X11-unix/X%d" % n
            for f in (lock, sock):
                try:
                    os.unlink(f)
                except OSError:
                    pass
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
            n = self.display.lstrip(":")
            for f in ("/tmp/.X%s-lock" % n, "/tmp/.X11-unix/X%s" % n):
                try:
                    os.unlink(f)                # SIGKILL leaves these behind
                except OSError:
                    pass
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
            # "Control_L+k": hold the keys together (a modifier chord)
            parts = k.split("+") if len(k) > 1 and "+" in k else [k]
            for p in parts:
                subprocess.run(["xdotool", "keydown", p], env=self.env)
                time.sleep(hold_s)
            for p in reversed(parts):
                subprocess.run(["xdotool", "keyup", p], env=self.env)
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


# --- disk drive (true drive emulation) -----------------------------------

DOS1541_CANDIDATES = [
    os.environ.get("SYNTH_DOS1541", ""),
    "/usr/share/vice/DRIVES/dos1541-325302-01+901229-05.bin",
    "/usr/lib/vice/DRIVES/dos1541-325302-01+901229-05.bin",
    os.path.expanduser("~/.local/share/vice/DRIVES/dos1541-325302-01+901229-05.bin"),
]


class Skip(Exception):
    pass


def dos1541():
    """The 1541 drive ROM is a test-rig input like VICE itself: found on the
    machine (SYNTH_DOS1541 or a VICE install), never committed here."""
    for p in DOS1541_CANDIDATES:
        if p and os.path.exists(p):
            return p
    raise Skip("no 1541 drive ROM (set SYNTH_DOS1541); disk cases need true drive emulation")


def test_disk():
    """A fresh D64 with TESTFILE: load address $3000, 700 bytes (i*7+3)."""
    path = os.path.join(BUILD, "vice-test.d64")
    prg = os.path.join(BUILD, "testfile.prg")
    with open(prg, "wb") as f:
        f.write(bytes([0x00, 0x30]) + TESTFILE)
    for f in (path,):
        if os.path.exists(f):
            os.unlink(f)
    r = subprocess.run(["c1541", "-format", "synth,01", "d64", path,
                        "-write", prg, "testfile"], capture_output=True, text=True)
    if r.returncode or not os.path.exists(path):
        raise RuntimeError("c1541 could not build the test disk: %s" % r.stderr)
    return path


TESTFILE = bytes((i * 7 + 3) & 0xFF for i in range(700))


def drive_args(disk=True):
    args = ["-drive8type", "1541", "-drive8truedrive", "+virtualdev8",
            "-dos1541", dos1541()]
    if disk:
        args += ["-8", test_disk()]
    return args


def run_stub(v, body, timeout_s=30):
    """Assemble body at $C000 with the house assembler, run it with the
    monitor's g command, and wait for it to write $AA to $C100. The stub's
    results are at $C101.. (stub's choice)."""
    src = os.path.join(BUILD, "stub.asm")
    out = os.path.join(BUILD, "stub.bin")
    with open(src, "w") as f:
        f.write(".org $C000\n" + body + "\n    lda #$AA\n    sta $C100\nstub_done:\n"
                "    jmp stub_done\n")
    subprocess.run([sys.executable, os.path.join(ROOT, "tools", "asm6502.py"), src, "-o", out],
                   check=True, stdout=subprocess.DEVNULL)
    code = open(out, "rb").read()
    end = len(code.rstrip(b"\x00")) + 3
    v.poke(0xC100, [0] * 16)
    for i in range(0, end, 32):
        v.poke(0xC000 + i, list(code[i:min(end, i + 32)]))
    v.cmd("g c000", quiet_s=0.2)
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        time.sleep(1.0)
        if v.mem(0xC100, 0xC100)[0] == 0xAA:
            return v.mem(0xC101, 0xC10F)
        v.resume(0)
    raise AssertionError("stub did not finish; PC: %s" % v.regs())


SETUP = """
    lda #{lfn}
    ldx #{dev}
    ldy #{sa}
    jsr $FFBA
    lda #{nlen}
    ldx #<name
    ldy #>name
    jsr $FFBD
"""

SAVE_RESULTS = """
    php
    sta $C101
    stx $C102
    sty $C103
    pla
    sta $C104
    lda $90
    sta $C105
"""


def load_stub(name, sa=1, verify=0, xy=0x0000, dev=8):
    return (SETUP.format(lfn=1, dev=dev, sa=sa, nlen=len(name)) +
            "    lda #%d\n    ldx #$%02X\n    ldy #$%02X\n    jsr $FFD5\n" % (verify, xy & 0xFF, xy >> 8) +
            SAVE_RESULTS + "    jmp stub_end\nname:\n    .text \"%s\"\nstub_end:" % name)


def _carry(res):
    return res[3] & 1


def case_disk_load_byte_exact(v):
    """LOAD"TESTFILE",8,1 through the real 1541 DOS: payload byte-exact at
    the file's own address, end address in X/Y, ST = EOI, carry clear."""
    res = run_stub(v, load_stub("TESTFILE", sa=1))
    assert not _carry(res), "LOAD returned carry set, A=%d" % res[0]
    end = res[1] | (res[2] << 8)
    assert end == 0x3000 + len(TESTFILE), "end address $%04X" % end
    assert res[4] & 0x40 and not res[4] & 0x83, "ST=$%02X" % res[4]
    got = v.mem(0x3000, 0x3000 + len(TESTFILE) - 1)
    bad = [i for i in range(len(TESTFILE)) if got[i] != TESTFILE[i]]
    assert not bad, "%d bytes differ, first at +%d" % (len(bad), bad[0])


def case_disk_load_to_xy_and_verify(v):
    """SA=0 loads at X/Y; VERIFY matches, then reports a changed byte."""
    res = run_stub(v, load_stub("TESTFILE", sa=0, xy=0x4000))
    assert not _carry(res) and (res[1] | res[2] << 8) == 0x4000 + len(TESTFILE), res.hex()
    assert v.mem(0x4000, 0x4000 + len(TESTFILE) - 1) == TESTFILE, "payload differs"
    res = run_stub(v, load_stub("TESTFILE", sa=0, xy=0x4000, verify=1))
    assert not _carry(res) and not res[4] & 0x10, "verify of equal data: ST=$%02X" % res[4]
    v.poke(0x4123, [v.mem(0x4123, 0x4123)[0] ^ 0xFF])
    res = run_stub(v, load_stub("TESTFILE", sa=0, xy=0x4000, verify=1))
    assert res[4] & 0x10, "verify missed a changed byte: ST=$%02X" % res[4]


def case_disk_file_not_found(v):
    res = run_stub(v, load_stub("NOSUCHFILE"))
    assert _carry(res) and res[0] == 4, "want carry set, A=4; got A=%d P=$%02X" % (res[0], res[3])


def case_disk_save_then_load(v):
    """SAVE $3000-$30FF as SAVED, then LOAD it back at $5000 (SA=0)."""
    v.poke(0x3000, list(TESTFILE[:32]))
    body = (SETUP.format(lfn=1, dev=8, sa=0, nlen=5) +
            "    lda #$00\n    sta $FB\n    lda #$30\n    sta $FC\n"
            "    lda #$FB\n    ldx #$00\n    ldy #$31\n    jsr $FFD8\n" + SAVE_RESULTS +
            "    jmp stub_end\nname:\n    .text \"SAVED\"\nstub_end:")
    res = run_stub(v, body, timeout_s=60)
    assert not _carry(res), "SAVE carry set, A=%d ST=$%02X" % (res[0], res[4])
    want = v.mem(0x3000, 0x30FF)
    res = run_stub(v, load_stub("SAVED", sa=0, xy=0x5000))
    assert not _carry(res) and (res[1] | res[2] << 8) == 0x5100, res.hex()
    assert v.mem(0x5000, 0x50FF) == want, "saved file reads back different"


def case_disk_command_channel(v):
    """OPEN 15,8,15,"I": CHKIN 15 and CHRIN read the drive status line."""
    body = (SETUP.format(lfn=15, dev=8, sa=15, nlen=1) +
            "    jsr $FFC0\n    ldx #15\n    jsr $FFC6\n    ldy #0\n"
            "rd:\n    jsr $FFCF\n    sta $C140,y\n    iny\n    cmp #$0D\n    beq rd_end\n"
            "    cpy #40\n    bne rd\nrd_end:\n    jsr $FFCC\n    lda #15\n    jsr $FFC3\n"
            "    lda $90\n    sta $C101\n    jmp stub_end\nname:\n    .text \"I\"\nstub_end:")
    run_stub(v, body)
    raw = v.mem(0xC140, 0xC167)
    line = raw[:raw.index(0x0D)].decode("ascii", "replace") if 0x0D in raw else raw.hex()
    assert line.startswith("00, OK,00,00"), "status line %r" % line


def case_disk_device_not_present(v):
    """No drive on the bus: LOAD fails with error 5 instead of hanging."""
    res = run_stub(v, load_stub("TESTFILE"), timeout_s=20)
    assert _carry(res) and res[0] == 5, "want carry set, A=5; got A=%d P=$%02X ST=$%02X" % (
        res[0], res[3], res[4])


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


def case_insert_line_between(v):
    """RAM above the program is not zero in VICE: entering lines out of
    order must keep the end marker and the links right."""
    for line in ('10 PRINT "HELLO"\r', "30 PRINT 3\r", "20 PRINT 2\r", "LIST\r"):
        v.type_keys(line)
    s = v.screen()
    i = _find(s, "LIST")
    got = [x.strip() for x in s[i + 1:i + 5]]
    assert got == ['10 PRINT "HELLO"', "20 PRINT 2", "30 PRINT 3", "READY."], "\n".join(s)
    v.type_keys("RUN\r")
    s = v.screen()
    i = _find(s, "RUN")
    got = [x.strip() for x in s[i + 1:i + 5]]
    assert got == ["HELLO", "2", "3", "READY."], "\n".join(s)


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
    exercises CIA 1 setup, SCNKEY, debounce, SHIFT (the quote) and the IRQ."""
    # minus: unshifted on the host and on the C64. (Host-shifted keys such
    # as * race VICE's SHIFT mapping and sometimes arrive shifted.)
    v.press_keys(["p", "r", "i", "n", "t", "space", "5", "0", "minus", "8", "Return"])
    s = v.screen()
    i = _find(s, "PRINT 50-8")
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


def font_args():
    # a later -chargen overrides the blank one
    return ["-chargen", SYNTH_CHARGEN]


def _screen_cells(path):
    """Screenshot -> {(row, col): 8 bytes} for the 40x25 text window.
    A pixel is ink when it differs from the background colour."""
    rows = read_png_rgb(path)
    border = rows[0][0]
    ys = [y for y, r in enumerate(rows) if any(px != border for px in r)]
    xs = [x for x in range(len(rows[0])) if any(r[x] != border for r in rows)]
    y0, x0 = ys[0], xs[0]
    assert ys[-1] - y0 + 1 == 200 and xs[-1] - x0 + 1 == 320, \
        "text window %dx%d" % (xs[-1] - x0 + 1, ys[-1] - y0 + 1)
    bg = rows[y0 + 199][x0 + 319]           # bottom-right cell holds a space
    cells = {}
    for r in range(25):
        for c in range(40):
            cells[(r, c)] = bytes(
                sum(0x80 >> x for x in range(8) if rows[y0 + r * 8 + y][x0 + c * 8 + x] != bg)
                for y in range(8))
    return cells


def _font_case(set_no):
    """Show all 256 screen codes of one set and compare every cell's pixels
    with the glyphs in src/chargen/font.txt (codes $80-$FF reversed). This
    checks the built image, its layout and the VIC's view of it."""
    def case(v):
        sys.path.insert(0, os.path.join(ROOT, "tools"))
        import mkchargen
        glyphs = mkchargen.parse(FONT_SRC)
        v.poke(0xD020, [14])
        v.poke(0xD021, [6])
        v.poke(0xD018, [0x15 if set_no == 1 else 0x17])
        v.poke(0x00CC, [1])                 # cursor blink off
        for base in range(0, 1000, 64):
            n = min(64, 1000 - base)
            v.poke(0x0400 + base, [base + i if base + i < 256 else 0x20 for i in range(n)])
            v.poke(0xD800 + base, [1] * n)
        v.resume(0.5)                       # let the VIC draw a frame
        cur = v.mem(0x00D1, 0x00D6)
        path = os.path.join(BUILD, "vice-font-set%d.png" % set_no)
        if os.path.exists(path):
            os.unlink(path)
        v.screenshot(path)
        cells = _screen_cells(path)
        bad = []
        for code in range(256):
            want = bytes(glyphs[(set_no, code & 0x7F)])
            if code & 0x80:
                want = bytes(b ^ 0xFF for b in want)
            got = cells[(code // 40, code % 40)]
            if got != want:
                bad.append("$%02X" % code)
        assert not bad, "set %d: %d glyphs differ on screen: %s (cursor at $%02X%02X+%d)" % (
            set_no, len(bad), " ".join(bad[:16]), cur[1], cur[0], cur[2])
    case.__name__ = "case_font_set%d_on_screen" % set_no
    return case


FONT_CASES = [(_font_case(1), font_args), (_font_case(2), font_args)]


def case_keyboard_cbm_ctrl_keys(v):
    """C= and CTRL through VICE's keyboard (host Tab = C=, Control_L = CTRL
    in VICE 3.7.1's default keymap, as observed): C=+K types the left half block (screen $61),
    CTRL+9 turns reverse on, SHIFT+C= switches the character set."""
    v.press_keys(["Tab+k", "Control_L+9", "a"])
    raw = v.mem(0x0400, 0x07E7)
    row = v.mem(0x00D6, 0x00D6)[0]
    line = list(raw[row * 40:row * 40 + 40])
    assert line[:2] == [0x61, 0x81], "cursor line: %s" % " ".join("%02X" % b for b in line[:8])
    before = v.mem(0xD018, 0xD018)[0]
    v.press_keys(["Shift_L+Tab"])
    after = v.mem(0xD018, 0xD018)[0]
    assert before ^ after == 0x02, "$D018 %02X -> %02X" % (before, after)


def _entry_point_case(i):
    """One internal entry point from tools/m0_survey.py, on our ROMs."""
    def case(v):
        import m0_survey
        addr, what, body, ok, want = m0_survey.PROBES[i]
        r = run_stub(v, body + "\n", timeout_s=12)
        assert ok(r), "%s (%s): want %s, got %s" % (addr, what, want, " ".join("%02X" % b for b in r[:5]))
    return case


def _entry_point_cases():
    sys.path.insert(0, os.path.join(ROOT, "tools"))
    import m0_survey
    cases = []
    for i, p in enumerate(m0_survey.PROBES):
        c = _entry_point_case(i)
        c.__name__ = "case_entry_point_%s" % p[0][1:]
        cases.append(c)
    return cases


ACCEPTANCE = os.path.join(ROOT, "tests", "acceptance")


def run_acceptance(v, name):
    """Type tests/acceptance/<name>.basic into the real BASIC, RUN it, feed
    <name>.inputs to INPUT, and return the output lines between RUN and
    READY. (stripped; INPUT's '? answer' echo lines dropped)."""
    with open(os.path.join(ACCEPTANCE, name + ".basic")) as f:
        lines = [l.rstrip("\n") for l in f if l.strip() and not l.startswith("#")]
    inputs = []
    ip = os.path.join(ACCEPTANCE, name + ".inputs")
    if os.path.exists(ip):
        with open(ip) as f:
            inputs = [l.rstrip("\n") for l in f if l.strip()]
    for l in lines:
        v.type_keys(l + "\r", run_s=0.8)
    v.type_keys("RUN\r", run_s=2.0)
    for answer in inputs:
        v.type_keys(answer + "\r", run_s=2.0)
    s = v.screen()
    start = max(i for i, ln in enumerate(s) if ln.strip() == "RUN")
    out = []
    for ln in s[start + 1:]:
        t = ln.strip()
        if t == "READY.":
            break
        if t.startswith("?") and t[1:].strip() in inputs:
            continue
        if t:
            out.append(t)
    return out, s


def _acceptance_case(name):
    def case(v):
        with open(os.path.join(ACCEPTANCE, name + ".expected")) as f:
            want = [l.strip() for l in f if l.strip()]
        got, screen = run_acceptance(v, name)
        assert got == want, "want %r\ngot  %r\n%s" % (want, got, "\n".join(screen))
    case.__name__ = "case_acceptance_" + name
    return case


ACCEPTANCE_CASES = [_acceptance_case(f[:-6]) for f in sorted(os.listdir(ACCEPTANCE))
                    if f.endswith(".basic")]


CASES = [
    case_boot_banner_ready,
    case_jiffy_clock_advances,
    case_print_expression,
    case_program_list_run,
    case_multiply_and_line_numbers,
    case_insert_line_between,
    case_screen_scrolls,
    case_screen_is_40_columns,
    case_keyboard_matrix,
    case_keyboard_cbm_ctrl_keys,
] + ACCEPTANCE_CASES

# cases that need the 1541 drive: name -> VICE arguments factory
DISK_CASES = [
    (case_disk_load_byte_exact, drive_args),
    (case_disk_load_to_xy_and_verify, drive_args),
    (case_disk_file_not_found, drive_args),
    (case_disk_save_then_load, drive_args),
    (case_disk_command_channel, drive_args),
    (case_disk_device_not_present, lambda: []),
]


def main(argv):
    for tool in ("x64sc", "Xvfb", "xdpyinfo", "xdotool"):
        if subprocess.run(["which", tool], stdout=subprocess.DEVNULL).returncode:
            print("vice-test: %s not found (apt-get install vice xvfb x11-utils xdotool)" % tool)
            return 2
    for img in (KERNAL, BASIC, SYNTH_CHARGEN):
        if not os.path.exists(img):
            print("vice-test: %s missing; run make build" % img)
            return 2
    plan = [(c, list) for c in CASES + _entry_point_cases()] + FONT_CASES + DISK_CASES
    selected = [(c, a) for c, a in plan if not argv or any(x in c.__name__ for x in argv)]
    failed = skipped = 0
    for case, args in selected:
        try:
            with Vice(extra_args=args()) as v:
                case(v)
            print("ok   %s" % case.__name__)
        except Skip as e:
            skipped += 1
            print("SKIP %s: %s" % (case.__name__, e))
        except AssertionError as e:
            failed += 1
            print("FAIL %s:\n%s" % (case.__name__, e))
        except Exception as e:  # rig failure is a failure, not a pass
            failed += 1
            print("ERR  %s: %r" % (case.__name__, e))
    if skipped:
        print("%d skipped (not run, not passed)" % skipped)
    print("%d/%d passed (VICE)" % (len(selected) - failed - skipped, len(selected)))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
