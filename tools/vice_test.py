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

# Where everything is. All files the harness makes go into build/, which git
# ignores.
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
BUILD = os.path.join(ROOT, "build")
KERNAL = os.path.join(BUILD, "synth-kernal.bin")
BASIC = os.path.join(BUILD, "synth-basic.bin")
# all pixels off: screens are read from RAM, not from pixels
CHARGEN = os.path.join(BUILD, "blank-chargen.bin")
SYNTH_CHARGEN = os.path.join(BUILD, "synth-chargen.bin")
FONT_SRC = os.path.join(ROOT, "src", "chargen", "font.txt")

# SYNTH_STOCK_ROMS=<dir with VICE's kernal-901227-03.bin, basic-901226-01.bin>
# runs the cases on the stock ROMs instead: a check that a case asks only
# for documented behaviour. A local oracle; those images are never committed.
# SYNTH_ORACLE_ROMS=<same dir> lets case_tape_stock_recorded have the stock
# ROM record a tape (in a second VICE) for ours to read; skipped without it.
ORACLE = os.environ.get("SYNTH_ORACLE_ROMS")
STOCK = os.environ.get("SYNTH_STOCK_ROMS")
if STOCK:
    KERNAL = os.path.join(STOCK, "kernal-901227-03.bin")
    BASIC = os.path.join(STOCK, "basic-901226-01.bin")


# Let the system pick a free TCP port: bind to port 0 and see what came out.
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
        return "[\\]^_"[b - 0x1B]  # (the C64 has a pound sign, an arrow up and an arrow left here)
    if 0x20 <= b <= 0x3F:
        return chr(b)
    return "?"  # a graphics character


# Used as `with Vice() as v:`. Entering starts an X server and the emulator,
# connects to its monitor and lets the machine boot; leaving kills both.
# Between calls the machine is stopped, whenever a monitor command was the
# last thing sent; resume() lets it run.
class Vice:
    """One headless x64sc session driven over the remote monitor."""

    # kernal, basic: other ROMs than the ones under test
    def __init__(self, extra_args=(), boot_s=4.0, kernal=None, basic=None):
        self.kernal = kernal or KERNAL
        self.basic = basic or BASIC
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
        # the output of VICE and of the X server
        self.log = open(os.path.join(BUILD, "vice-%d.log" % self.port), "w")
        # Own X server (not xvfb-run) so key events can be sent to VICE's
        # window with xdotool. Xvfb leads a new process group; x64sc joins
        # it, and close() kills the whole group.
        self.display = self._free_display()
        self.xvfb = subprocess.Popen(["Xvfb", self.display, "-screen", "0", "1024x768x24",
                                      "-nolisten", "tcp"],
                                     stdout=self.log, stderr=subprocess.STDOUT,
                                     process_group=0)  # a group of its own, so that close() gets all
        self.pgid = self.xvfb.pid
        env = dict(os.environ, DISPLAY=self.display)
        deadline = time.time() + 10  # wait until the X server answers
        while subprocess.run(["xdpyinfo"], env=env, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL).returncode:
            if time.time() > deadline:
                self.close()
                raise RuntimeError("Xvfb did not start on %s" % self.display)
            time.sleep(0.1)
        # No settings of the user, no sound, and full speed (-warp).
        cmd = ["x64sc", "-default", "-config", "/dev/null",
               "-kernal", self.kernal, "-basic", self.basic, "-chargen", CHARGEN,
               "-sounddev", "dummy", "-warp",
               "-remotemonitor", "-remotemonitoraddress",
               "ip4://127.0.0.1:%d" % self.port] + self.extra_args
        # no drive unless the case asks for one: it takes long to boot
        if "-drive8type" not in self.extra_args:
            cmd += ["-drive8type", "0"]
        self.env = env
        self.proc = subprocess.Popen(cmd, cwd=ROOT, stdout=self.log, env=env,
                                     stderr=subprocess.STDOUT, process_group=self.pgid)
        deadline = time.time() + 30
        # VICE opens the monitor port some time after it starts: try until it
        # answers, or give up after 30 seconds or when VICE has ended.
        while True:
            try:
                self.sock = socket.create_connection(("127.0.0.1", self.port), timeout=2)
                break
            except OSError:
                if time.time() > deadline or self.proc.poll() is not None:
                    self.close()
                    raise RuntimeError("x64sc remote monitor did not come up")
                time.sleep(0.2)
        self._drain(0.5)  # the monitor's greeting
        self.resume(self.boot_s)  # the machine boots to READY.
        return self

    # A display number no living X server uses. Old lock files of servers that
    # were killed are cleared away.
    @staticmethod
    def _free_display():
        for n in range(90, 400):
            lock = "/tmp/.X%d-lock" % n
            if os.path.exists(lock):
                try:
                    pid = int(open(lock).read().strip())
                    os.kill(pid, 0)  # signal 0 only asks whether the process exists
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
    # Read what the monitor sends until it has been quiet for quiet_s seconds.
    # (There is no reliable end mark: the prompt comes without a newline.)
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
        self.sock.sendall(b"x\n")  # x: leave the monitor
        time.sleep(seconds)
        self._drain(0.2)

    # Memory from start to end, end included, as bytes. The monitor prints
    # lines like ">C:0400  20 20 ...  text"; only as many numbers as are
    # wanted are taken from each, so that the text at the end is never read as
    # data.
    def mem(self, start, end):
        out = self.cmd("m %04x %04x" % (start, end))
        data = {}
        for ln in out.splitlines():
            k = ln.find(">C:")
            if k < 0:  # other output in between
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

    # Write bytes to memory.
    def poke(self, addr, values):
        self.cmd("> %04x %s" % (addr, " ".join("%02x" % v for v in values)))

    # The line with the CPU registers.
    def regs(self):
        out = self.cmd("r")
        for ln in out.splitlines():
            if ln.startswith(".;"):
                return ln
        return out

    # The text screen as 25 strings, without the spaces at the end.
    def screen(self):
        raw = self.mem(0x0400, 0x07E7)
        # 40 columns to a row
        return ["".join(screen_code_to_ascii(b) for b in raw[r * 40:(r + 1) * 40]).rstrip()
                for r in range(25)]

    def type_keys(self, text, run_s=1.5):
        """Put up to 10 keys in the keyboard buffer via $0277/$C6 (the
        documented interface), let the machine consume them, repeat."""
        text = text.replace("\n", "\r")
        while text:
            chunk, text = text[:10], text[10:]
            self.poke(0x0277, [ord(c) for c in chunk])  # the keyboard buffer
            self.poke(0x00C6, [len(chunk)])  # the number of keys in it: the ROM sees them now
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

    # Format 2 of the monitor's screenshot command is PNG.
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
    # A PNG is a list of chunks: length, type, data, checksum.
    while pos < len(data):
        n, typ = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if typ == b"IHDR":
            w, h, depth, ctype, _, _, interlace = struct.unpack(">IIBBBBB", body)
            assert depth == 8 and ctype in (2, 6) and not interlace, "unsupported PNG"
            bpp = 3 if ctype == 2 else 4  # bytes per pixel
        elif typ == b"IDAT":
            idat += body  # the picture may come in several pieces
        pos += 12 + n
    raw = zlib.decompress(idat)
    stride = w * bpp
    rows, prev = [], bytearray(stride)
    # Each row starts with a byte that says how it was filtered: the bytes are
    # differences to the left neighbour (a), the row above (b), both, or the
    # Paeth predictor, which picks a, b or c (above left).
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
        rows.append([tuple(line[x * bpp:x * bpp + 3]) for x in range(w)])  # drop the alpha byte
        prev = line
    return rows


# --- disk drive (true drive emulation) -----------------------------------

DOS1541_CANDIDATES = [
    os.environ.get("SYNTH_DOS1541", ""),
    "/usr/share/vice/DRIVES/dos1541-325302-01+901229-05.bin",
    "/usr/lib/vice/DRIVES/dos1541-325302-01+901229-05.bin",
    os.path.expanduser("~/.local/share/vice/DRIVES/dos1541-325302-01+901229-05.bin"),
]


# Raised by a case that cannot run on this machine. It is reported as SKIP,
# not as passed.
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
    for f in (path,):  # a new disk each time: cases write to it
        if os.path.exists(f):
            os.unlink(f)
    r = subprocess.run(["c1541", "-format", "synth,01", "d64", path,
                        "-write", prg, "testfile"], capture_output=True, text=True)
    if r.returncode or not os.path.exists(path):
        raise RuntimeError("c1541 could not build the test disk: %s" % r.stderr)
    return path


TESTFILE = bytes((i * 7 + 3) & 0xFF for i in range(700))


# VICE options for a real 1541 with its own processor, and no shortcut that
# would do the KERNAL's work.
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
    start_stub(v, body)
    return wait_stub(v, timeout_s)


# The first half of run_stub(): assemble, write into memory, start.
def start_stub(v, body):
    src = os.path.join(BUILD, "stub-%d.asm" % v.port)
    out = os.path.join(BUILD, "stub-%d.bin" % v.port)
    with open(src, "w") as f:
        # cli: the monitor may have stopped the machine inside an interrupt
        # handler, and g keeps that I flag; SYS from BASIC starts with it clear
        f.write(".org $C000\n    cli\n" + body + "\n    lda #$AA\n    sta $C100\nstub_done:\n"
                "    jmp stub_done\n")
    subprocess.run([sys.executable, os.path.join(ROOT, "tools", "asm6502.py"), src, "-o", out],
                   check=True, stdout=subprocess.DEVNULL)
    code = open(out, "rb").read()
    # without the zeros at the end (a few more, in case the code ends in one)
    end = len(code.rstrip(b"\x00")) + 3
    v.poke(0xC100, [0] * 16)  # clear the finished mark and the results
    for i in range(0, end, 32):
        v.poke(0xC000 + i, list(code[i:min(end, i + 32)]))
    v.cmd("g c000", quiet_s=0.2)


# The second half: look once a second whether the mark is there; then return
# the 15 result bytes behind it.
def wait_stub(v, timeout_s=30, flag=0xC100, value=0xAA):
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        time.sleep(1.0)
        if v.mem(flag, flag)[0] == value:
            return v.mem(0xC101, 0xC10F)
        v.resume(0)  # looking has stopped the machine: go on
    raise AssertionError("stub did not finish; PC: %s" % v.regs())


# Pieces of 6502 code for the stubs. This one is SETLFS and SETNAM; the text
# after "name:" is the file name.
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

# Store what a call left: A, X, Y, the flags and ST, in the order the cases
# look at them.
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


# A stub that calls LOAD ($FFD5). verify=1 compares instead; xy is the address
# for secondary address 0.
def load_stub(name, sa=1, verify=0, xy=0x0000, dev=8):
    return (SETUP.format(lfn=1, dev=dev, sa=sa, nlen=len(name)) +
            "    lda #%d\n    ldx #$%02X\n    ldy #$%02X\n    jsr $FFD5\n" % (verify, xy & 0xFF, xy >> 8) +
            SAVE_RESULTS + "    jmp stub_end\nname:\n    .text \"%s\"\nstub_end:" % name)


# The carry flag in the stored results: set means an error, with its number in
# A.
def _carry(res):
    return res[3] & 1


def case_disk_load_byte_exact(v):
    """LOAD"TESTFILE",8,1 through the real 1541 DOS: payload byte-exact at
    the file's own address, end address in X/Y, ST = EOI, carry clear."""
    res = run_stub(v, load_stub("TESTFILE", sa=1))
    assert not _carry(res), "LOAD returned carry set, A=%d" % res[0]
    end = res[1] | (res[2] << 8)
    assert end == 0x3000 + len(TESTFILE), "end address $%04X" % end
    # bit 6 EOI must be set; bits 0, 1 (timeouts) and 7 (no device) not
    assert res[4] & 0x40 and not res[4] & 0x83, "ST=$%02X" % res[4]
    got = v.mem(0x3000, 0x3000 + len(TESTFILE) - 1)
    bad = [i for i in range(len(TESTFILE)) if got[i] != TESTFILE[i]]
    assert not bad, "%d bytes differ, first at +%d" % (len(bad), bad[0])


def case_disk_load_to_xy_and_verify(v):
    """SA=0 loads at X/Y; VERIFY matches, then reports a changed byte."""
    res = run_stub(v, load_stub("TESTFILE", sa=0, xy=0x4000))
    # X/Y is the address after the last byte
    assert not _carry(res) and (res[1] | res[2] << 8) == 0x4000 + len(TESTFILE), res.hex()
    assert v.mem(0x4000, 0x4000 + len(TESTFILE) - 1) == TESTFILE, "payload differs"
    res = run_stub(v, load_stub("TESTFILE", sa=0, xy=0x4000, verify=1))
    assert not _carry(res) and not res[4] & 0x10, "verify of equal data: ST=$%02X" % res[4]
    v.poke(0x4123, [v.mem(0x4123, 0x4123)[0] ^ 0xFF])  # change one byte in memory ...
    res = run_stub(v, load_stub("TESTFILE", sa=0, xy=0x4000, verify=1))
    # ... and VERIFY has to notice: ST bit 4
    assert res[4] & 0x10, "verify missed a changed byte: ST=$%02X" % res[4]


# Error 4 is FILE NOT FOUND.
def case_disk_file_not_found(v):
    res = run_stub(v, load_stub("NOSUCHFILE"))
    assert _carry(res) and res[0] == 4, "want carry set, A=4; got A=%d P=$%02X" % (res[0], res[3])


def case_disk_save_then_load(v):
    """SAVE $3000-$30FF as SAVED, then LOAD it back at $5000 (SA=0)."""
    # (Only the first 32 bytes are set; the rest of the page is saved as it
    # is.)
    v.poke(0x3000, list(TESTFILE[:32]))
    body = (SETUP.format(lfn=1, dev=8, sa=0, nlen=5) +
            # SAVE ($FFD8): A is the zero page pointer to the start, X/Y the
            # end.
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


def _dir_listing(v):
    """LOAD"$",8 and LIST: the listing lines (between LIST and READY.)."""
    _basic(v, 'LOAD"$",8', timeout_s=120)  # the drive's work included
    out = _basic(v, "LIST", 60)
    end = [j for j, ln in enumerate(out) if ln.strip() == "READY."]
    return [ln.rstrip() for ln in out[1:end[0] if end else len(out)] if ln.strip()]


def case_disk_directory(v):
    """LOAD"$",8 then LIST shows the directory as a BASIC program: header
    line, TESTFILE with its block count, BLOCKS FREE; with stock ROMs at
    hand (SYNTH_ORACLE_ROMS), exactly as the stock ROM lists it."""
    ours = _dir_listing(v)
    assert len(ours) == 3 and '"TESTFILE"' in ours[1] and "BLOCKS FREE" in ours[2], "\n".join(ours)
    if ORACLE:  # the exact text only where the stock ROMs are there
        with Vice(extra_args=drive_args(), kernal=os.path.join(ORACLE, "kernal-901227-03.bin"),
                  basic=os.path.join(ORACLE, "basic-901226-01.bin")) as s:
            stock = _dir_listing(s)
        assert ours == stock, "ours:\n%s\nstock:\n%s" % ("\n".join(ours), "\n".join(stock))


def case_disk_basic_save_load(v):
    """SAVE"PROG",8 from BASIC, NEW, LOAD"PROG",8, LIST and RUN."""
    v.type_keys('10 PRINT "DISK"\r20 PRINT 6*7\r', run_s=1.0)
    _basic(v, 'SAVE"PROG",8', timeout_s=120)
    _basic(v, "NEW")
    _basic(v, 'LOAD"PROG",8', timeout_s=120)
    out = _basic(v, "LIST", 30)
    assert _find(out, '10 PRINT "DISK"') >= 0 and _find(out, "20 PRINT 6*7") >= 0, "\n".join(out)
    out = _basic(v, "RUN", 30)
    assert out[1].strip() == "DISK" and out[2].strip() == "42", "\n".join(out)


# Writes lines of 88 and 89 characters and reads each one back.
LONG_LINE_PROG = [
    '10 A$="' + "A" * 40 + '"',
    '20 OPEN2,8,2,"LONG,S,W"',
    '21 PRINT#2,A$;A$;"12345678"',
    '22 PRINT#2,A$;A$;"123456789":CLOSE2',
    '30 OPEN2,8,2,"LONG,S,R":INPUT#2,B$:PRINT LEN(B$)',
    '35 INPUT#2,B$:PRINT LEN(B$)',
    '40 CLOSE2',
]


def _long_line_run(v):  # type it in, RUN, and give the screen up to READY.
    v.type_keys("\r".join(LONG_LINE_PROG) + "\r", run_s=2.0)
    out = [ln.rstrip() for ln in _basic(v, "RUN", timeout_s=240)]
    return out[:out.index("READY.") + 1]


def case_disk_input_long_line(v):
    """INPUT# takes a line of up to 88 characters (INLIN, $A560, fills BUF to
    $0258); the 89th is ?STRING TOO LONG. Same screen as the stock ROMs."""
    out = _long_line_run(v)
    assert out[1].strip() == "88" and "STRING TOO LONG" in " ".join(out[2:4]), "\n".join(out)
    if ORACLE:
        with Vice(extra_args=drive_args(), kernal=os.path.join(ORACLE, "kernal-901227-03.bin"),
                  basic=os.path.join(ORACLE, "basic-901226-01.bin")) as s:
            want = _long_line_run(s)
        assert out == want, "ours:\n%s\nstock:\n%s" % ("\n".join(out), "\n".join(want))


def case_disk_device_not_present(v):
    """No drive on the bus: LOAD fails with error 5 instead of hanging."""
    res = run_stub(v, load_stub("TESTFILE"), timeout_s=20)
    assert _carry(res) and res[0] == 5, "want carry set, A=5; got A=%d P=$%02X ST=$%02X" % (
        res[0], res[3], res[4])


# --- datasette (VICE plays and records .TAP files) -----------------------

# Write pulses to a .TAP file in build/.
def tape_file(name, pulses):
    import tape
    path = os.path.join(BUILD, name)
    tape.write_tap(path, pulses)
    return path


def tape_args(path):
    # +virtualdev1: no tape traps, so every bit goes through our pulse code
    return ["+virtualdev1", "-1", path]


# Write a longer block, 32 bytes a command.
def poke_block(v, addr, data):
    for i in range(0, len(data), 32):
        v.poke(addr + i, list(data[i:i + 32]))


def tape_test_tap():
    """TESTFILE (type 3, $3000), SECOND (type 1, $2000), end-of-tape."""
    import tape
    p = []
    for name, start, data, kind in (("TESTFILE", 0x3000, TESTFILE, tape.T_PRG_ABS),
                                    ("SECOND", 0x2000, SECOND, tape.T_PRG)):
        p += tape.block_pulses(tape.header(kind, start, start + len(data), name), leader=0x6A00)
        p += tape.block_pulses(data, leader=0x1500)
    p += tape.block_pulses(tape.header(tape.T_EOT, 0, 0, ""), leader=0x6A00)
    return tape_file("vice-test.tap", p)


SECOND = TESTFILE[::-1][:300]  # a second file with other data: the first one backwards, 300 bytes


def tape_play_args():
    return tape_args(tape_test_tap())


# An (almost) empty tape to record on.
def blank_tape():
    import tape
    return tape_file("vice-rec.tap", [tape.SHORT] * 8)


def tape_rec_args():
    return tape_args(blank_tape())


def tape_reload(v, path):
    """Back to the start of the tape: attach the image again, press PLAY.
    (Rewinding needs the motor, which the KERNAL runs only while the
    machine is running; re-attaching is deterministic.)"""
    v.cmd('attach "%s" 1' % path, quiet_s=1.0)
    v.cmd("tapectrl 1")  # 1 is PLAY, 4 RECORD, 0 STOP


# LOAD from device 1.
def tape_load(v, name, sa, xy=0x0000, verify=0):
    return run_stub(v, load_stub(name, sa=sa, dev=1, xy=xy, verify=verify), timeout_s=180)


def _regs(res):
    return "A=$%02X X=$%02X Y=$%02X P=$%02X ST=$%02X" % tuple(res[:5])


def case_tape_load_own_address(v):
    """LOAD"TESTFILE",1,1: header and data block decoded from real pulses,
    payload at the header's address, X/Y = end, carry clear, ST clean."""
    v.cmd("tapectrl 1")
    res = tape_load(v, "TESTFILE", sa=1)
    assert not _carry(res), _regs(res)
    end = res[1] | (res[2] << 8)
    assert end == 0x3000 + len(TESTFILE), "end address $%04X" % end
    assert not res[4] & 0xBF, _regs(res)  # any ST bit but EOI is an error
    got = v.mem(0x3000, 0x3000 + len(TESTFILE) - 1)
    bad = [i for i in range(len(TESTFILE)) if got[i] != TESTFILE[i]]
    assert not bad, "%d bytes differ, first at +%d" % (len(bad), bad[0])
    # the header is still in the tape buffer: type 3
    assert v.mem(0x033C, 0x033C)[0] == 3, "tape buffer type $%02X" % v.mem(0x033C, 0x033C)[0]


def case_tape_load_by_name(v):
    """LOAD"SECOND",1,1 passes over TESTFILE and loads the second file."""
    v.cmd("tapectrl 1")
    res = tape_load(v, "SECOND", sa=1, xy=0x5000)
    assert not _carry(res) and (res[1] | res[2] << 8) == 0x2000 + len(SECOND), _regs(res)
    assert v.mem(0x2000, 0x2000 + len(SECOND) - 1) == SECOND, "payload differs"


def case_tape_load_relocated(v):
    """SA 0: a type-1 file loads at X/Y, a type-3 file at its own address."""
    import tape
    # The same two files the other way round: type 1 first.
    p = []
    for name, start, data, kind in (("RELOC", 0x2000, SECOND, tape.T_PRG),
                                    ("TESTFILE", 0x3000, TESTFILE, tape.T_PRG_ABS)):
        p += tape.block_pulses(tape.header(kind, start, start + len(data), name), leader=0x6A00)
        p += tape.block_pulses(data, leader=0x1500)
    tape_reload(v, tape_file("vice-reloc.tap", p))
    res = tape_load(v, "", sa=0, xy=0x5000)
    assert not _carry(res) and (res[1] | res[2] << 8) == 0x5000 + len(SECOND), _regs(res)
    assert v.mem(0x5000, 0x5000 + len(SECOND) - 1) == SECOND, "payload differs"
    res = tape_load(v, "", sa=0, xy=0x6000)
    assert not _carry(res) and (res[1] | res[2] << 8) == 0x3000 + len(TESTFILE), _regs(res)
    assert v.mem(0x3000, 0x3000 + len(TESTFILE) - 1) == TESTFILE, "payload differs"


def case_tape_load_low_memory(v):
    """A file at $02A7-$0313, where most commercial tape loaders go: LOAD
    keeps no variables of its own there."""
    import tape
    # $02A7-$02FF is free memory; from $0300 on are BASIC's vectors, which
    # have to be loaded with the values they have.
    data = bytes(i * 7 + 1 & 0xFF for i in range(0x59)) + v.mem(0x0300, 0x0313)
    p = tape.block_pulses(tape.header(tape.T_PRG_ABS, 0x02A7, 0x02A7 + len(data), "LOW"), leader=0x6A00)
    p += tape.block_pulses(data, leader=0x1500)
    tape_reload(v, tape_file("vice-low.tap", p))
    res = tape_load(v, "", sa=1)
    assert not _carry(res) and (res[1] | res[2] << 8) == 0x0314, _regs(res)
    assert not res[4] & 0xBF, _regs(res)
    assert v.mem(0x02A7, 0x0313) == data, "payload differs"


def case_tape_verify(v):
    """VERIFY of equal data leaves ST bit 4 clear; a changed byte sets it
    and memory is not written."""
    poke_block(v, 0x3000, TESTFILE)
    v.cmd("tapectrl 1")
    res = tape_load(v, "TESTFILE", sa=1, verify=1)
    assert not _carry(res) and not res[4] & 0x10, "verify of equal data: " + _regs(res)
    v.poke(0x3123, [TESTFILE[0x123] ^ 0xFF])
    tape_reload(v, os.path.join(BUILD, "vice-test.tap"))  # back to the start for the second round
    res = tape_load(v, "TESTFILE", sa=1, verify=1)
    assert not _carry(res) and res[4] & 0x10, "verify missed a changed byte: " + _regs(res)
    assert v.mem(0x3123, 0x3123)[0] == TESTFILE[0x123] ^ 0xFF, "VERIFY wrote memory"


def case_tape_end_of_tape(v):
    """A name not on the tape: the end-of-tape header ends the search with
    carry set and A = 5 (what the stock ROM returns there, not 4)."""
    v.cmd("tapectrl 1")
    res = tape_load(v, "NOSUCH", sa=0)
    assert _carry(res) and res[0] == 5, "want carry set, A=5; got " + _regs(res)


def worn_tap(speed, flutter=0.0, jitter=0, name="vice-worn.tap"):
    """TESTFILE as a worn preservation copy would play it."""
    import tape
    p = tape.block_pulses(tape.header(tape.T_PRG_ABS, 0x3000, 0x3000 + len(TESTFILE),
                                      "TESTFILE"), leader=0x1A00)
    p += tape.block_pulses(TESTFILE, leader=0x1500)
    p = tape.worn(p, speed=speed, flutter=flutter, jitter=jitter)
    return tape_file(name, p)


def case_tape_worn(v):
    """Preserved tapes are not exact: TESTFILE loads when played up to 15%
    slow or 25% fast, with 3% flutter and +-24 cycles of jitter on every pulse
    (the thresholds follow each byte's long pulse). Measured in VICE: ours
    loads 0.70x..1.30x like this; the stock ROM 0.88x..1.06x."""
    for speed in (0.85, 0.92, 1.08, 1.15, 1.25):
        v.poke(0x3000, list(bytes(32)))  # clear the start, so that old data cannot pass
        tape_reload(v, worn_tap(speed, flutter=0.03, jitter=24))
        try:
            res = tape_load(v, "TESTFILE", sa=1)
        except AssertionError as e:
            raise AssertionError("speed %.2f: %s" % (speed, e))
        assert not _carry(res) and not res[4] & 0xBF, "speed %.2f: %s" % (speed, _regs(res))
        got = v.mem(0x3000, 0x3000 + len(TESTFILE) - 1)
        assert got == TESTFILE, "speed %.2f: payload differs" % speed


def case_tape_prompts(v):
    """Direct-mode messages (MSGFLG bit 7): with no key down LOAD asks for
    PLAY and waits; after PLAY it says OK, SEARCHING FOR <name>, FOUND for
    each program header, then LOADING."""
    v.poke(0x009D, [0x80])  # MSGFLG: messages on, as in direct mode
    start_stub(v, load_stub("SECOND", sa=1, dev=1))
    v.resume(2.0)
    s = v.screen()
    assert _find(s, "PRESS PLAY ON TAPE") >= 0, "no PLAY prompt:\n" + "\n".join(s)
    assert v.mem(0xC100, 0xC100)[0] != 0xAA, "LOAD did not wait for PLAY"
    v.cmd("tapectrl 1")
    res = wait_stub(v, 180)
    assert not _carry(res), _regs(res)  # LOAD went on after PLAY
    s = v.screen()
    for text in ("OK", "SEARCHING FOR SECOND", "FOUND TESTFILE", "FOUND SECOND", "LOADING"):
        assert _find(s, text) >= 0, "no %r on screen:\n%s" % (text, "\n".join(s))
    assert v.mem(0x2000, 0x2000 + len(SECOND) - 1) == SECOND, "payload differs"


# data files: OPEN 1,1,sa,"DATA" / CHROUT or GETIN / CLOSE
FILE_DATA = bytes((i * 11 + 1) % 255 + 1 for i in range(382))   # no 0 bytes; 2 full blocks

# SETLFS, SETNAM and OPEN for the data file DATA. The flags after OPEN go to
# $C10D (and $C10C).
TAPE_OPEN = """
    lda #1
    ldx #1
    ldy #{sa}
    jsr $FFBA
    lda #{nlen}
    ldx #<fname
    ldy #>fname
    jsr $FFBD
    jsr $FFC0
    php
    pla
    sta $C10D
    sta $C10C
"""


def tape_write_stub(n, sa):
    """OPEN, CHKOUT, CHROUT n bytes from $C400, CLRCHN, CLOSE."""
    # $FB/$FC counts the bytes; the address of each is that plus $C400.
    return (TAPE_OPEN.format(sa=sa, nlen=4) +
            "    ldx #1\n    jsr $FFC9\n    lda #0\n    sta $FB\n    sta $FC\n"
            "tw_loop:\n    lda $FB\n    clc\n    adc #$00\n    sta $FD\n    lda $FC\n    adc #$C4\n"
            "    sta $FE\n    ldy #0\n    lda ($FD),y\n    jsr $FFD2\n"
            "    inc $FB\n    bne tw_hi\n    inc $FC\ntw_hi:\n"
            "    lda $FB\n    cmp #$%02X\n    bne tw_loop\n    lda $FC\n    cmp #$%02X\n    bne tw_loop\n"
            "    jsr $FFCC\n    lda #1\n    jsr $FFC3\n    lda $90\n    sta $C101\n"
            "    jmp tw_end\nfname:\n    .text \"DATA\"\ntw_end:" % (n & 0xFF, n >> 8))


def tape_read_stub(limit=600):
    """OPEN, CHKIN, GETIN into $C400.. until ST is not 0; ST of each byte at
    $5000..; count at $C102/$C103."""
    return (TAPE_OPEN.format(sa=0, nlen=4) +
            # Stop at once when OPEN failed. Else each byte goes to $C400 +
            # count and its ST to $5000 + count ($C4 + $8C is $50, past the
            # byte's end).
            "    lda $C10D\n    lsr a\n    bcs tr_end\n"
            "    ldx #1\n    jsr $FFC6\n    lda #0\n    sta $FB\n    sta $FC\n"
            "tr_loop:\n    jsr $FFE4\n    pha\n    lda $FB\n    sta $FD\n    lda $FC\n    clc\n    adc #$C4\n"
            "    sta $FE\n    ldy #0\n    pla\n    sta ($FD),y\n    lda $FE\n    clc\n    adc #$8C\n    sta $FE\n"
            "    lda $90\n    sta ($FD),y\n"
            "    inc $FB\n    bne tr_hi\n    inc $FC\ntr_hi:\n"
            "    lda $90\n    bne tr_done\n    lda $FC\n    cmp #$%02X\n    bne tr_loop\n"
            "tr_done:\n    jsr $FFCC\n    lda #1\n    jsr $FFC3\n"
            "    lda $FB\n    sta $C102\n    lda $FC\n    sta $C103\n"
            "tr_end:\n    jmp tr_out\nfname:\n    .text \"DATA\"\ntr_out:" % ((limit >> 8) + 1))


def tape_read_back(v, want):
    res = run_stub(v, tape_read_stub(), timeout_s=240)
    assert not v.mem(0xC10D, 0xC10D)[0] & 1, "OPEN for reading failed: A=$%02X" % res[0]
    n = res[1] | res[2] << 8  # the count
    got = v.mem(0xC400, 0xC400 + n - 1)
    st = v.mem(0x5000, 0x5000 + n - 1)
    assert got == want, "read %d bytes, want %d; first difference at %s" % (
        n, len(want), next((i for i in range(min(n, len(want))) if got[i] != want[i]), "end"))
    # Only the last byte may come with EOI.
    assert st[-1] == 0x40 and not any(st[:-1]), "ST per byte: last $%02X, others %s" % (
        st[-1], sorted(set(st[:-1])))


def case_tape_file_read(v):
    """A data file after a program on the tape (tools/tape.py, two full
    blocks so the terminator has a block of its own): OPEN 1,1,0 finds it,
    GETIN returns every byte, ST bit 6 comes with the last one."""
    import tape
    p = tape.block_pulses(tape.header(tape.T_PRG, 0x2000, 0x2000 + len(SECOND), "PROG"), leader=0x6A00)
    p += tape.block_pulses(SECOND, leader=0x1500)
    p += tape.data_file_pulses("DATA", FILE_DATA, eot=True)
    tape_reload(v, tape_file("vice-data.tap", p))
    tape_read_back(v, FILE_DATA)


def case_tape_file_write(v):
    """OPEN 1,1,2 + CHROUT 300 bytes + CLOSE: VICE records a type-4 header
    named DATA, type-2 blocks with the bytes and the 0 terminator, then an
    end-of-tape header; then our ROM reads the file back."""
    import tape
    data = FILE_DATA[:300]
    poke_block(v, 0xC400, data)
    v.cmd("tapectrl 4")  # press RECORD
    res = run_stub(v, tape_write_stub(len(data), sa=2), timeout_s=240)
    v.cmd("tapectrl 0")  # press STOP
    assert not v.mem(0xC10D, 0xC10D)[0] & 1, "OPEN for writing failed: A=$%02X" % res[0]
    flush_tape(v)
    path = os.path.join(BUILD, "vice-rec.tap")
    blocks = tape.decode_blocks(tape.read_tap(path))  # what is on the tape, read by the Python model
    assert all(ok for _, _, ok in blocks), "bad checksum on tape"
    firsts = [d for cd, d, ok in blocks if cd == 0x89]  # the first copies
    # every block has its repeat
    assert [cd for cd, _, _ in blocks] == [0x89, 0x09] * len(firsts), "copies %r" % blocks
    assert firsts[0][0] == 4 and firsts[0][5:21] == b"DATA" + b" " * 12, "header %s" % firsts[0][:21].hex()
    assert firsts[-1][0] == 5, "no end-of-tape header"  # 5: end of tape
    assert tape.data_file_bytes(firsts[1:-1]) == data, "data blocks differ"
    tape_reload(v, path)
    tape_read_back(v, data)


# The monitor's cycle counter ("sw"), which counts emulated cycles.
def _stopwatch(v):
    import re
    m = re.search(r"Stopwatch:\s*(\d+)", v.cmd("sw").replace(",", ""))
    assert m, "no stopwatch reading"
    return int(m.group(1))


def case_tape_found_pause(v):
    """In direct mode (MSGFLG bit 7) the motor stops after FOUND until the
    C= key or a timeout of about 10 s, then LOADING (stock: 11.7 s from FOUND
    to LOADING on screen, of which 9.9 s is the pause).
    Timed in emulated cycles at real speed, polling the screen."""
    v.poke(0x009D, [0x80])
    v.cmd("warp off")  # real speed: the pause is about time
    v.cmd("tapectrl 1")
    start_stub(v, load_stub("TESTFILE", sa=1, dev=1))
    v.cmd("sw reset")
    found = None
    deadline = time.time() + 180
    while time.time() < deadline:
        v.resume(0.05)
        s = v.screen()
        if found is None and _find(s, "FOUND TESTFILE") >= 0:
            found = _stopwatch(v)
            motor = v.mem(0x0001, 0x0001)[0]
            # $01 bit 5 set: motor off
            assert motor & 0x20, "motor still on after FOUND ($01=$%02X)" % motor
        if found is not None and _find(s, "LOADING") >= 0:
            pause = (_stopwatch(v) - found) / 985248.0  # cycles to seconds (PAL: 985,248 a second)
            v.cmd("warp on")
            print("    FOUND to LOADING: %.1f s" % pause)
            assert 8.5 < pause < 12.5, "FOUND pause %.1f s" % pause
            wait_stub(v, 120)
            return
    raise AssertionError("no FOUND / LOADING:\n" + "\n".join(v.screen()))


# data files: OPEN 1,1,sa,"DATA" / CHROUT or GETIN / CLOSE
# From here to case_tape_file_write the code repeats the block above word for
# word. Python uses the later definition; the two are the same, so which one
# runs makes no difference.
FILE_DATA = bytes((i * 11 + 1) % 255 + 1 for i in range(382))   # no 0 bytes; 2 full blocks

TAPE_OPEN = """
    lda #1
    ldx #1
    ldy #{sa}
    jsr $FFBA
    lda #{nlen}
    ldx #<fname
    ldy #>fname
    jsr $FFBD
    jsr $FFC0
    php
    pla
    sta $C10D
    sta $C10C
"""


def tape_write_stub(n, sa):
    """OPEN, CHKOUT, CHROUT n bytes from $C400, CLRCHN, CLOSE."""
    return (TAPE_OPEN.format(sa=sa, nlen=4) +
            "    ldx #1\n    jsr $FFC9\n    lda #0\n    sta $FB\n    sta $FC\n"
            "tw_loop:\n    lda $FB\n    clc\n    adc #$00\n    sta $FD\n    lda $FC\n    adc #$C4\n"
            "    sta $FE\n    ldy #0\n    lda ($FD),y\n    jsr $FFD2\n"
            "    inc $FB\n    bne tw_hi\n    inc $FC\ntw_hi:\n"
            "    lda $FB\n    cmp #$%02X\n    bne tw_loop\n    lda $FC\n    cmp #$%02X\n    bne tw_loop\n"
            "    jsr $FFCC\n    lda #1\n    jsr $FFC3\n    lda $90\n    sta $C101\n"
            "    jmp tw_end\nfname:\n    .text \"DATA\"\ntw_end:" % (n & 0xFF, n >> 8))


def tape_read_stub(limit=600):
    """OPEN, CHKIN, GETIN into $C400.. until ST is not 0; ST of each byte at
    $5000..; count at $C102/$C103."""
    return (TAPE_OPEN.format(sa=0, nlen=4) +
            "    lda $C10D\n    lsr a\n    bcs tr_end\n"
            "    ldx #1\n    jsr $FFC6\n    lda #0\n    sta $FB\n    sta $FC\n"
            "tr_loop:\n    jsr $FFE4\n    pha\n    lda $FB\n    sta $FD\n    lda $FC\n    clc\n    adc #$C4\n"
            "    sta $FE\n    ldy #0\n    pla\n    sta ($FD),y\n    lda $FE\n    clc\n    adc #$8C\n    sta $FE\n"
            "    lda $90\n    sta ($FD),y\n"
            "    inc $FB\n    bne tr_hi\n    inc $FC\ntr_hi:\n"
            "    lda $90\n    bne tr_done\n    lda $FC\n    cmp #$%02X\n    bne tr_loop\n"
            "tr_done:\n    jsr $FFCC\n    lda #1\n    jsr $FFC3\n"
            "    lda $FB\n    sta $C102\n    lda $FC\n    sta $C103\n"
            "tr_end:\n    jmp tr_out\nfname:\n    .text \"DATA\"\ntr_out:" % ((limit >> 8) + 1))


def tape_read_back(v, want):
    res = run_stub(v, tape_read_stub(), timeout_s=240)
    assert not v.mem(0xC10D, 0xC10D)[0] & 1, "OPEN for reading failed: A=$%02X" % res[0]
    n = res[1] | res[2] << 8
    got = v.mem(0xC400, 0xC400 + n - 1)
    st = v.mem(0x5000, 0x5000 + n - 1)
    assert got == want, "read %d bytes, want %d; first difference at %s" % (
        n, len(want), next((i for i in range(min(n, len(want))) if got[i] != want[i]), "end"))
    assert st[-1] == 0x40 and not any(st[:-1]), "ST per byte: last $%02X, others %s" % (
        st[-1], sorted(set(st[:-1])))


def case_tape_file_read(v):
    """A data file after a program on the tape (tools/tape.py, two full
    blocks so the terminator has a block of its own): OPEN 1,1,0 finds it,
    GETIN returns every byte, ST bit 6 comes with the last one."""
    import tape
    p = tape.block_pulses(tape.header(tape.T_PRG, 0x2000, 0x2000 + len(SECOND), "PROG"), leader=0x6A00)
    p += tape.block_pulses(SECOND, leader=0x1500)
    p += tape.data_file_pulses("DATA", FILE_DATA, eot=True)
    tape_reload(v, tape_file("vice-data.tap", p))
    tape_read_back(v, FILE_DATA)


def case_tape_file_write(v):
    """OPEN 1,1,2 + CHROUT 300 bytes + CLOSE: VICE records a type-4 header
    named DATA, type-2 blocks with the bytes and the 0 terminator, then an
    end-of-tape header; then our ROM reads the file back."""
    import tape
    data = FILE_DATA[:300]
    poke_block(v, 0xC400, data)
    v.cmd("tapectrl 4")
    res = run_stub(v, tape_write_stub(len(data), sa=2), timeout_s=240)
    v.cmd("tapectrl 0")
    assert not v.mem(0xC10D, 0xC10D)[0] & 1, "OPEN for writing failed: A=$%02X" % res[0]
    flush_tape(v)
    path = os.path.join(BUILD, "vice-rec.tap")
    blocks = tape.decode_blocks(tape.read_tap(path))
    assert all(ok for _, _, ok in blocks), "bad checksum on tape"
    firsts = [d for cd, d, ok in blocks if cd == 0x89]
    assert [cd for cd, _, _ in blocks] == [0x89, 0x09] * len(firsts), "copies %r" % blocks
    assert firsts[0][0] == 4 and firsts[0][5:21] == b"DATA" + b" " * 12, "header %s" % firsts[0][:21].hex()
    assert firsts[-1][0] == 5, "no end-of-tape header"
    assert tape.data_file_bytes(firsts[1:-1]) == data, "data blocks differ"
    tape_reload(v, path)
    tape_read_back(v, data)


# A stub that calls SAVE for start..end-1.
def save_stub(name, start, end, sa=0, dev=1):
    return (SETUP.format(lfn=1, dev=dev, sa=sa, nlen=len(name)) +
            "    lda #$%02X\n    sta $FB\n    lda #$%02X\n    sta $FC\n" % (start & 0xFF, start >> 8) +
            "    lda #$FB\n    ldx #$%02X\n    ldy #$%02X\n    jsr $FFD8\n" % (end & 0xFF, end >> 8) +
            SAVE_RESULTS + "    jmp stub_end\nname:\n    .text \"%s\"\nstub_end:" % name)


SAVE_DATA = bytes((i * 13 + 5) & 0xFF for i in range(300))


def tape_save(v, sa=0):
    """SAVE"SAVED" $3000-$312B with RECORD pressed; returns the stub's results."""
    poke_block(v, 0x3000, SAVE_DATA)
    v.cmd("tapectrl 4")
    res = run_stub(v, save_stub("SAVED", 0x3000, 0x3000 + len(SAVE_DATA), sa=sa), timeout_s=180)
    v.cmd("tapectrl 0")  # STOP, or the recording would go on
    return res


def flush_tape(v):
    """VICE writes a recording out when the image is detached."""
    v.resume(0.3)
    v.cmd("detach 1", quiet_s=1.0)


def case_tape_save_format(v):
    """SAVE with SA 3: VICE records the pulses; tools/tape.py decodes a type-3
    header (name, addresses), the data block and an end-of-tape header, each
    block in two good copies with the $89/$09 countdowns."""
    import tape
    res = tape_save(v, sa=3)
    assert not _carry(res), "SAVE carry set, A=%d ST=$%02X" % (res[0], res[4])
    flush_tape(v)
    pulses = tape.read_tap(os.path.join(BUILD, "vice-rec.tap"))  # look at the file VICE wrote
    blocks = tape.decode_blocks(pulses)
    # what each block should be: countdown, length, checksum
    kinds = [(cd, len(d), ok) for cd, d, ok in blocks]
    want = [(0x89, 192, True), (0x09, 192, True), (0x89, 300, True), (0x09, 300, True),
            (0x89, 192, True), (0x09, 192, True)]
    assert kinds == want, "blocks on tape: %r" % kinds
    hdr = blocks[0][1]
    # Type 3, start $3000, end $312C (one past the last byte).
    assert hdr[:5] == bytes([3, 0x00, 0x30, 0x2C, 0x31]), "header %s" % hdr[:5].hex()
    assert hdr[5:21] == b"SAVED" + b" " * 11, "name field %r" % hdr[5:21]
    assert blocks[2][1] == SAVE_DATA, "data block differs"
    assert blocks[4][1][0] == 5, "no end-of-tape header"


def case_tape_save_then_load(v):
    """SAVE (SA 0, type 1), rewind, LOAD it back at $5000 with SA 0, then
    the jiffy clock still runs (the IRQ timer is ours again)."""
    res = tape_save(v)
    assert not _carry(res), "SAVE carry set, A=%d ST=$%02X" % (res[0], res[4])
    flush_tape(v)
    tape_reload(v, os.path.join(BUILD, "vice-rec.tap"))
    res = tape_load(v, "SAVED", sa=0, xy=0x5000)
    assert not _carry(res) and (res[1] | res[2] << 8) == 0x5000 + len(SAVE_DATA), res[:5].hex()
    assert v.mem(0x5000, 0x5000 + len(SAVE_DATA) - 1) == SAVE_DATA, "saved file reads back different"
    case_jiffy_clock_advances(v)


def case_tape_stock_recorded(v):
    """A tape recorded by the stock ROM, as preserved tapes were: in a second
    VICE the stock KERNAL SAVEs SAVED (SA 0) and writes a data file DATA
    (OPEN 1,1,2, 300 bytes); ours LOADs the program and reads the file."""
    if not ORACLE:
        raise Skip("no stock ROMs to record with (set SYNTH_ORACLE_ROMS)")
    # The stock ROM records in a VICE of its own ...
    import tape
    path = tape_file("vice-stockrec.tap", [tape.SHORT] * 8)
    data = FILE_DATA[:300]
    with Vice(extra_args=tape_args(path), kernal=os.path.join(ORACLE, "kernal-901227-03.bin"),
              basic=os.path.join(ORACLE, "basic-901226-01.bin")) as s:
        res = tape_save(s)
        assert not _carry(res), "stock SAVE failed"
        poke_block(s, 0xC400, data)
        s.cmd("tapectrl 4")
        run_stub(s, tape_write_stub(len(data), sa=2), timeout_s=240)
        s.cmd("tapectrl 0")
        flush_tape(s)
    # ... and ours reads that tape.
    tape_reload(v, path)
    res = tape_load(v, "SAVED", sa=0, xy=0x5000)
    assert not _carry(res) and (res[1] | res[2] << 8) == 0x5000 + len(SAVE_DATA), _regs(res)
    assert v.mem(0x5000, 0x5000 + len(SAVE_DATA) - 1) == SAVE_DATA, "program differs"
    tape_read_back(v, data)


# Tape images from the wild, fetched at test time into build/wild (never
# committed) and pinned by SHA-256; without network the case prints SKIP.
# DRAX CAUGHT: PSID64 (Roland Hermans) wrapping "Caught in the Middle" by
# Drax, in standard KERNAL format, from an open ESP8266 datasette project.
WILD_DRAX = ("draxcaught.tap",
             "https://raw.githubusercontent.com/jamarju/esp8266-c64-tape-emulator/"
             "ce65a561fd73f656431c8f2d9b6ea12d703bca3c/firmware/data/draxcaught.tap",
             "d5ff0ca480ba2bd4088fa027ffd50669eb169fcbbee6f12f99950e89311fc4af")


# Fetch a file once and keep it; its SHA-256 has to be the pinned one, whether
# it was just fetched or found in build/wild.
def fetch_wild(entry):
    import hashlib
    import urllib.request
    name, url, sha = entry
    d = os.path.join(BUILD, "wild")
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, name)
    if not os.path.exists(path):
        try:
            with urllib.request.urlopen(url, timeout=60) as r:
                data = r.read()
        except Exception as e:
            raise Skip("cannot fetch %s: %s" % (name, e))
        with open(path, "wb") as f:
            f.write(data)
    data = open(path, "rb").read()
    if hashlib.sha256(data).hexdigest() != sha:
        os.unlink(path)
        raise AssertionError("%s: SHA-256 differs from the pinned one" % name)
    return path


# A disk game from the wild: the example game of Lasse Oorni's C64 game
# framework (MIT licence), built as published in the repository. It boots
# with LOAD"*",8,1 (autostart through the CLALL vector), unpacks its loader
# through CHRIN and then uploads fast-loader code to the drive with M-W.
WILD_GAMEFW = ("gameframework-example.d64",
               "https://raw.githubusercontent.com/cadaver/c64gameframework/"
               "c634f6fa7004cc5bfb14df14dee6f9fa3fe20b1b/example.d64",
               "8e462065a0d537647ef0191df811316a49525427339aea5b7cf3d70fe7fa90d4")


# Boot a disk as a user would, let it run for `seconds` and return the
# picture.
def _boot_disk(v, disk, seconds, shot):
    v.cmd("attach \"%s\" 8" % disk, quiet_s=1.0)
    v.type_keys('LOAD"*",8,1\r', run_s=1.0)
    v.resume(seconds)
    if os.path.exists(shot):
        os.unlink(shot)
    v.screenshot(shot)
    return read_png_rgb(shot)


def case_disk_wild_game(v):
    """The framework's example game loads from disk with its own fast
    loader and shows its first screen (the player on the ground, the status
    line); with stock ROMs at hand, at least 95% of the pixels match the
    same game booted on the stock ROMs."""
    disk = fetch_wild(WILD_GAMEFW)
    ours = _boot_disk(v, disk, 25, os.path.join(BUILD, "vice-wild-game.png"))
    colours = {px for row in ours for px in row}  # all colours in the picture
    assert len(colours) >= 4, "screen looks blank: %d colours" % len(colours)
    if ORACLE:
        with Vice(extra_args=drive_args(disk=False), kernal=os.path.join(ORACLE, "kernal-901227-03.bin"),
                  basic=os.path.join(ORACLE, "basic-901226-01.bin")) as s:
            stock = _boot_disk(s, disk, 25, os.path.join(BUILD, "vice-wild-game-stock.png"))
        total = same = 0
        for ra, rb in zip(ours, stock):
            for a, b in zip(ra, rb):
                total += 1
                same += a == b
        assert total and same >= 0.95 * total, "only %.1f%% of pixels match stock" % (100.0 * same / total)


def case_tape_wild_drax(v):
    """A tape image from the wild: as published, LOAD typed into BASIC loads
    it; worn (0.9x speed, 3% flutter, +-24 cycles jitter) it loads
    byte-exact too; and SYS 2059 (run here from the monitor: our BASIC has no
    SYS yet) starts the PSID64 player, whose screen shows the tune's title."""
    import tape
    path = fetch_wild(WILD_DRAX)
    pulses = tape.read_tap(path)
    blocks = tape.decode_blocks(pulses)  # first copy of the header is block 0; its data is block 2
    hdr, prg = blocks[0][1], blocks[2][1]
    start = hdr[1] | hdr[2] << 8  # the load address from the header
    v.cmd("tapectrl 0")
    v.cmd('attach "%s" 1' % path, quiet_s=1.0)
    s = _basic(v, "LOAD", press=1)
    assert _find(s, "FOUND DRAX CAUGHT") >= 0 and _find(s, "ERROR") < 0, "\n".join(s)
    assert v.mem(start, start + len(prg) - 1) == prg, "program differs"
    end = v.mem(0x2D, 0x2E)  # VARTAB: BASIC knows where the program ends
    assert end[0] | end[1] << 8 == start + len(prg), "VARTAB $%02X%02X" % (end[1], end[0])
    v.poke(start, [0, 0])  # spoil the program before the second load
    tape_reload(v, tape_file("vice-wild-worn.tap", tape.worn(pulses, speed=0.9, flutter=0.03,
                                                                   jitter=24)))
    res = tape_load(v, "DRAX", sa=1)
    assert not _carry(res) and not res[4] & 0xBF, "worn: " + _regs(res)
    assert v.mem(start, start + len(prg) - 1) == prg, "worn: program differs"
    v.cmd("g 080b")  # (SYS 2059)
    v.resume(4.0)
    s = v.screen()
    # The first letter of the title is a graphics character on the screen.
    assert _find(s, "AUGHT IN THE") >= 0 and _find(s, "$1000-$2412") >= 0, "\n".join(s)


def case_basic_saved_loads_on_stock(v):
    """A program SAVEd from our BASIC carries stock-style line links: in a
    second VICE the stock ROMs LOAD it, LIST it and RUN it."""
    if not ORACLE:
        raise Skip("no stock ROMs to load with (set SYNTH_ORACLE_ROMS)")
    v.type_keys("10 PRINT \"HELLO\"\r20 PRINT 2+3\r", run_s=1.0)
    _basic(v, 'SAVE"PROG"', press=4)  # 4: RECORD
    v.cmd("tapectrl 0")
    flush_tape(v)
    rec = os.path.join(BUILD, "vice-rec.tap")
    with Vice(extra_args=tape_args(rec), kernal=os.path.join(ORACLE, "kernal-901227-03.bin"),
              basic=os.path.join(ORACLE, "basic-901226-01.bin")) as s:
        s.cmd("tapectrl 0")
        _basic(s, 'LOAD"PROG"', press=1)
        out = _basic(s, "LIST", 10)
        assert _find(out, '10 PRINT "HELLO"') >= 0 and _find(out, "20 PRINT 2+3") >= 0, "\n".join(out)
        out = _basic(s, "RUN", 10)
        assert out[1].strip() == "HELLO" and out[2].strip() == "5", "\n".join(out)


def _basic(v, line, timeout_s=180, press=None):
    """Type a direct-mode line and run until READY. shows below it; returns
    the screen from the typed line on. press is the tape button to press
    once the prompt is up (pressed earlier, the KERNAL's motor interlock
    would run the tape past the file while the line is still being typed)."""
    v.type_keys(line + "\r", run_s=1.0)
    if press:
        s = v.screen()
        want = "PRESS RECORD & PLAY ON TAPE" if press == 4 else "PRESS PLAY ON TAPE"
        assert _find(s, want) >= 0, "no %r:\n%s" % (want, "\n".join(s))
        v.cmd("tapectrl %d" % press)
    deadline = time.time() + timeout_s
    while time.time() < deadline:
        s = v.screen()
        # the line as typed; the last one counts
        at = [j for j, ln in enumerate(s) if ln.strip() == line]
        if at and any(ln.strip() == "READY." for ln in s[at[-1]:]):
            return s[at[-1]:]
        v.resume(0.5)
    raise AssertionError("no READY. after %s:\n%s" % (line, "\n".join(v.screen())))


def case_basic_save_load(v):
    """The CSAVE/CLOAD round trip typed at the keyboard: SAVE"PROG" (RECORD
    pressed at the prompt), wipe the program, LOAD"PROG" from the
    recording, LIST and RUN it, then VERIFY"PROG" says OK, and ?VERIFY
    ERROR once a line is added."""
    v.type_keys("10 PRINT \"HELLO\"\r20 PRINT 2+3\r", run_s=1.0)
    s = _basic(v, 'SAVE"PROG"', press=4)
    assert _find(s, "SAVING PROG") >= 0, "no SAVING:\n" + "\n".join(s)
    v.cmd("tapectrl 0")
    flush_tape(v)
    v.poke(0x0801, [0, 0])          # forget the program (a null first link)
    rec = os.path.join(BUILD, "vice-rec.tap")
    v.cmd('attach "%s" 1' % rec, quiet_s=1.0)
    s = _basic(v, 'LOAD"PROG"', press=1)
    for text in ("SEARCHING FOR PROG", "FOUND PROG", "LOADING"):
        assert _find(s, text) >= 0, "no %r:\n%s" % (text, "\n".join(s))
    assert _find(s, "ERROR") < 0, "\n".join(s)
    s = _basic(v, "LIST", 10)
    assert _find(s, '10 PRINT "HELLO"') >= 0 and _find(s, "20 PRINT 2+3") >= 0, "\n".join(s)
    s = _basic(v, "RUN", 10)
    assert s[1].strip() == "HELLO" and s[2].strip() == "5", "\n".join(s)
    v.cmd("tapectrl 0")
    v.cmd('attach "%s" 1' % rec, quiet_s=1.0)
    s = _basic(v, 'VERIFY"PROG"', press=1)
    tail = [ln.strip() for ln in s]
    # (the OK after PLAY does not count, so look only behind SEARCHING)
    assert "OK" in tail[tail.index("SEARCHING FOR PROG"):] and \
        not any("ERROR" in ln for ln in tail), "\n".join(s)
    v.type_keys("30 PRINT 1\r", run_s=1.0)       # now memory differs from the tape
    v.cmd("tapectrl 0")
    v.cmd('attach "%s" 1' % rec, quiet_s=1.0)
    s = _basic(v, 'VERIFY"PROG"', press=1)
    assert any(ln.startswith("?VERIFY") and "ERROR" in ln for ln in s), "\n".join(s)


# --- cases ---------------------------------------------------------------

# The first row that contains the text, or -1.
def _find(lines, text):
    for i, ln in enumerate(lines):
        if text in ln:
            return i
    return -1


# The first five rows of the screen after power-on.
def case_boot_banner_ready(v):
    s = v.screen()
    rows = [ln.strip() for ln in s[:5]]
    assert rows == ["** C64 SYNTHETIC ROM **", "COPYRIGHT 2026 DEAD SILICON", "MIT LICENSE", "",
                    "READY."], "\n".join(s)
    assert _find(s, "READY.") >= 0, "\n".join(s)


# The clock at $A0-$A2 has the high byte first.
def case_jiffy_clock_advances(v):
    a = v.mem(0xA0, 0xA2)
    v.resume(1.0)
    b = v.mem(0xA0, 0xA2)
    ta = (a[0] << 16) | (a[1] << 8) | a[2]
    tb = (b[0] << 16) | (b[1] << 8) | b[2]
    assert tb > ta, "jiffy clock frozen at %06x" % ta
    assert tb - ta > 10, "jiffy clock advanced only %d" % (tb - ta)


# A number typed in direct mode; the answer has its sign column first.
def case_print_expression(v):
    v.type_keys("PRINT 2+3\r")
    s = v.screen()
    i = _find(s, "PRINT 2+3")
    assert i >= 0, "\n".join(s)
    assert s[i + 1].strip() == "5", "line after PRINT is %r\n%s" % (s[i + 1], "\n".join(s))
    # as stock: READY. starts with a carriage return, so a blank line
    assert s[i + 2].strip() == "" and "READY." in s[i + 3], "\n".join(s)


# A stored line is listed and run.
def case_program_list_run(v):
    v.type_keys("10 PRINT 7\r")
    v.type_keys("LIST\r")
    s = v.screen()
    i = _find(s, "LIST")
    # as stock: LIST starts each line with a carriage return
    assert i >= 0 and s[i + 1].strip() == "" and s[i + 2].strip() == "10 PRINT 7", "\n".join(s)
    assert s[i + 3].strip() == "READY.", "\n".join(s)
    v.type_keys("RUN\r")
    s = v.screen()
    i = _find(s, "RUN")
    assert i >= 0 and s[i + 1].strip() == "7", "\n".join(s)
    assert s[i + 2].strip() == "" and "READY." in s[i + 3], "\n".join(s)


# Multiplication, and a line number above 99.
def case_multiply_and_line_numbers(v):
    v.type_keys("PRINT 12*11\r")
    s = v.screen()
    i = _find(s, "PRINT 12*11")
    assert i >= 0 and s[i + 1].strip() == "132", "\n".join(s)
    v.type_keys("100 PRINT 1\r")
    v.type_keys("LIST\r")
    s = v.screen()
    i = _find(s, "LIST")
    assert i >= 0 and s[i + 2].strip() == "100 PRINT 1", "\n".join(s)


def case_insert_line_between(v):
    """RAM above the program is not zero in VICE: entering lines out of
    order must keep the end marker and the links right."""
    for line in ('10 PRINT "HELLO"\r', "30 PRINT 3\r", "20 PRINT 2\r", "LIST\r"):
        v.type_keys(line)
    s = v.screen()
    i = _find(s, "LIST")
    got = [x.strip() for x in s[i + 1:i + 6]]
    assert got == ["", '10 PRINT "HELLO"', "20 PRINT 2", "30 PRINT 3", "READY."], "\n".join(s)
    v.type_keys("RUN\r")
    s = v.screen()
    i = _find(s, "RUN")
    got = [x.strip() for x in s[i + 1:i + 6]]
    assert got == ["HELLO", "2", "3", "", "READY."], "\n".join(s)


# Fourteen PRINTs are more than the screen holds.
def case_screen_scrolls(v):
    for n in range(14):
        v.type_keys("PRINT %d\r" % (n + 1), run_s=0.6)
    s = v.screen()
    # 42 lines of output plus banner: the top must have scrolled away
    assert _find(s, "** C64 SYNTHETIC") < 0, "\n".join(s)
    assert s[-1].strip() == "", "\n".join(s)
    assert s[-2].strip() == "READY." and s[-4].strip() == "14", "\n".join(s)


def case_screen_is_40_columns(v):
    """Screenshot: the background (blank font, so no glyph pixels) must be
    320 pixels wide and 200 high: 40 x 25 cells, not the 38-column window."""
    path = os.path.join(BUILD, "vice-40col.png")
    if os.path.exists(path):
        os.unlink(path)
    v.cmd('screenshot "%s" 2' % path, quiet_s=1.5)
    # Take the colour in the middle of the picture as the background and
    # measure how far it reaches both ways.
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
    v.poke(0x028A, [0x40])      # no key repeats: in warp a tap lasts seconds
    v.press_keys(["p", "r", "i", "n", "t", "space", "5", "0", "minus", "8", "Return"])
    s = v.screen()
    i = _find(s, "PRINT 50-8")
    assert i >= 0, "typed line not echoed:\n" + "\n".join(s)
    assert s[i + 1].strip() == "42", "\n".join(s)
    assert "READY." in s[i + 3], "\n".join(s)
    v.press_keys(["1", "0", "space", "p", "r", "i", "n", "t", "space", "quotedbl",
                  "o", "k", "quotedbl", "Return", "r", "u", "n", "Return"])
    s = v.screen()
    i = _find(s, 'PRINT "OK"')
    assert i >= 0, "shifted quote not typed:\n" + "\n".join(s)
    j = _find(s, "RUN")
    assert j > i and s[j + 1].strip() == "OK", "\n".join(s)


def case_key_repeat(v):
    """A held SPACE repeats; a held letter does not (RPTFLG 0, the start-up
    value). In warp a tap here lasts seconds of the C64's time."""
    v.press_keys(["a", "space", "b"])
    # what is on the screen after the last READY.
    text = " ".join(v.screen()).rsplit("READY.", 1)[1].strip()
    assert text.count("A") == text.count("B") == 1, text  # the letters came once
    assert text.index("B") - text.index("A") > 2, text  # more than one space between them


# The rows that are not blank, with their numbers.
def _rows(v):
    return [(i, ln.strip()) for i, ln in enumerate(v.screen()) if ln.strip()]


def case_stop_restore_warm_start(v):
    """RESTORE alone changes nothing; RUN/STOP + RESTORE (VICE keys Escape,
    Page Up) warm starts: vectors, VIC and screen set up again, READY. on
    row 1; the program and its variables stay; it also breaks a RUN."""
    v.type_keys("10 PRINT 1\r20 GOTO 20\rA=5\r", run_s=1.0)
    irq = v.mem(0x0314, 0x0315)
    v.poke(0xD020, [2])  # a red border, to see whether it is reset
    v.poke(0x0314, [0x81, 0xEA])    # IRQ through the exit only (published $EA81)
    v.press_keys(["Prior"])  # Page Up is the RESTORE key
    assert v.mem(0xD020, 0xD020)[0] & 15 == 2, "RESTORE alone reset the border"
    assert v.mem(0x0314, 0x0315) == bytes([0x81, 0xEA]), "RESTORE alone reset $0314"
    v.press_keys(["Escape+Prior"])  # Escape is RUN/STOP; held together
    assert v.mem(0xD020, 0xD020)[0] & 15 == 3, "border not reset"
    assert v.mem(0x0314, 0x0315) == irq, "$0314 is %s" % v.mem(0x0314, 0x0315).hex()
    # the screen was cleared
    assert _rows(v) == [(1, "READY.")], "screen after warm start: %r" % _rows(v)
    v.type_keys("PRINT A\r", run_s=1.0)
    r = _rows(v)
    assert [t for _, t in r[1:3]] == ["PRINT A", "5"], "variables lost: %r" % r
    v.type_keys("RUN\r", run_s=1.0)
    v.press_keys(["Escape+Prior"])
    assert _rows(v) == [(1, "READY.")], "RUN not broken: %r" % _rows(v)
    v.type_keys("LIST\r", run_s=1.0)
    r = [t for _, t in _rows(v)]
    assert r[2:4] == ["10 PRINT 1", "20 GOTO 20"], "program lost: %r" % r


def case_brk_warm_start(v):
    """BRK warm starts like RUN/STOP + RESTORE."""
    v.poke(0xD020, [2])
    start_stub(v, "    .byte $00, $EA\n")          # BRK, NOP
    v.resume(1.0)
    assert v.mem(0xC100, 0xC100)[0] != 0xAA, "BRK returned into the program"
    assert v.mem(0xD020, 0xD020)[0] & 15 == 3, "border not reset"
    assert _rows(v) == [(1, "READY.")], "screen after BRK: %r" % _rows(v)


def _out(v, line):
    """Run a direct-mode line; the non-blank rows it printed, stripped
    (stock prints a sign column before a number, this dialect does not)."""
    s = _basic(v, line, 30)
    return [ln.strip() for ln in s[1:] if ln.strip() and ln.strip() != "READY."]


ILLQ = "?ILLEGAL QUANTITY  ERROR"       # two spaces, as stock prints it


def case_basic_break_in(v):
    """RUN/STOP stops a running program between lines: a blank line, BREAK
    IN <line>, READY.; the program is still there."""
    v.type_keys('10 PRINT "A"\r20 GOTO 10\rRUN\r', run_s=1.0)
    v.resume(1.0)
    v.press_keys(["Escape"])  # RUN/STOP
    v.resume(1.0)
    s = [ln.strip() for ln in v.screen()]
    at = max(i for i, ln in enumerate(s) if ln.startswith("BREAK IN "))
    assert s[at] in ("BREAK IN 10", "BREAK IN 20"), "\n".join(s)
    assert s[at - 1] == "" and s[at - 2] == "A" and s[at + 1] == "READY.", "\n".join(s)
    assert _out(v, "LIST") == ['10 PRINT "A"', "20 GOTO 10"]


def case_basic_poke_peek(v):
    """POKE writes a byte, PEEK reads one; a value over 255 is an illegal
    quantity."""
    assert _out(v, "POKE 49152,123") == []
    assert v.mem(0xC000, 0xC000)[0] == 123
    v.poke(0xC001, [0xA5])
    assert _out(v, "PRINT PEEK(49153)") == ["165"]
    assert _out(v, "PRINT PEEK(49152)+1") == ["124"]
    assert _out(v, "POKE 49152,256") == [ILLQ]


def case_basic_sys_registers(v):
    """SYS loads A, X, Y and P from 780-783 and stores them back there
    when the routine returns."""
    v.poke(0xC000, [0xE8, 0xC8, 0x18, 0x69, 0x10, 0x38, 0x60])   # inx iny clc adc #$10 sec rts
    for line in ("POKE 780,1", "POKE 781,2", "POKE 782,3", "POKE 783,0", "SYS 49152"):
        assert _out(v, line) == [], line
    # A = 1 + $10, X and Y one more; P has carry set, and bits 4 and 5 as PHP
    # writes them.
    assert list(v.mem(0x030C, 0x030F)) == [0x11, 3, 4, 0x31], v.mem(0x030C, 0x030F).hex()
    assert _out(v, "PRINT PEEK(781)") == ["3"]


def case_basic_usr(v):
    """USR(x) is ?ILLEGAL QUANTITY until 785/786 point at a routine; the
    routine gets x in the floating accumulator ($61-$66) and leaves the
    result there."""
    assert _out(v, "PRINT USR(3)") == [ILLQ]
    # Adding 1 to the exponent doubles the number.
    v.poke(0xC010, [0xE6, 0x61, 0x60])                           # inc $61 (x2); rts
    assert _out(v, "POKE 785,16") == [] and _out(v, "POKE 786,192") == []  # $C010, low byte first
    assert _out(v, "PRINT USR(21)") == ["42"]
    assert _out(v, "PRINT USR(-5)+1") == ["-9"]


def case_basic_wait(v):
    """WAIT address,mask,xor holds until (PEEK EOR xor) AND mask is not 0."""
    # 49408 is $C100. PEEK is 2 and xor is 2, so bit 1 reads as 0: WAIT has to
    # go on waiting. With 4 it ends.
    v.poke(0xC100, [2])
    v.type_keys("WAIT 49408,6,2\r", run_s=1.0)
    v.resume(1.0)
    s = [ln.strip() for ln in v.screen()]
    assert "READY." not in s[s.index("WAIT 49408,6,2"):], "WAIT did not wait:\n" + "\n".join(s)
    v.poke(0xC100, [4])
    v.resume(1.0)
    s = [ln.strip() for ln in v.screen()]
    assert "READY." in s[s.index("WAIT 49408,6,2"):], "WAIT did not end:\n" + "\n".join(s)


# The jiffy clock as one number.
def _jiffies(v):
    a = v.mem(0xA0, 0xA2)
    return a[0] << 16 | a[1] << 8 | a[2]


def case_basic_ti_string(v):
    """TI$ reads the jiffy clock as hhmmss and sets it from a 6-character
    string; another length is an illegal quantity. Like stock only the
    length is checked, so 24:00:00 wraps to 0."""
    assert _out(v, 'TI$="123456"') == []
    set_at = (12 * 3600 + 34 * 60 + 56) * 60  # 12:34:56 in sixtieths of a second
    assert 0 <= _jiffies(v) - set_at < 3600, hex(_jiffies(v))  # less than a minute has gone by since
    out = _out(v, "PRINT TI$")
    assert len(out) == 1 and len(out[0]) == 6 and out[0].startswith("123"), out
    assert _out(v, 'A$=TI$') == [] and _out(v, "PRINT LEN(A$)") == ["6"]
    assert _out(v, 'TI$="12345"') == [ILLQ]
    assert _out(v, 'TI$="240000"') == []
    assert _jiffies(v) < 3600, hex(_jiffies(v))


# --- the float package through its entry points ---------------------------
# The stock ROM's documented addresses (memory maps); ours from the label
# file. Both are checked against tools/cbm_float.py, the reference model.
FP_STOCK_EP = dict(MOVFM=0xBBA2, MOVMF=0xBBD4, FADD=0xB867, FSUB=0xB850, FMULT=0xBA28,
                   FDIV=0xBB0F, FOUT=0xBDDD, FIN=0xBCF3)


# Our own routines from the label file, under the documented names.
def _fp_ours_ep():
    lbl = {}
    for ln in open(os.path.join(BUILD, "synth-basic.lbl")):
        a, n = ln.split()[:2]
        lbl[n] = int(a, 16)
    return dict(MOVFM=lbl["fp_ldfac"], MOVMF=lbl["fp_stfac"], FADD=lbl["fp_addmem"],
                FSUB=lbl["fp_submem"], FMULT=lbl["fp_mulmem"], FDIV=lbl["fp_divmem"],
                FOUT=lbl["fp_fout"], FIN=lbl["fp_fin"])


def _fp_go(v, code, blobs, res, n):
    """Load code at $2000 and data blobs with the monitor's bload, run to
    the end marker, return n bytes from res."""
    code = list(code) + [0xA9, 0xAA, 0x8D, 0x00, 0xC1]  # lda #$AA, sta $C100: the finished mark
    end = 0x2000 + len(code)
    code += [0x4C, end & 0xFF, end >> 8]  # jmp to itself
    for name, addr, data in [("code", 0x2000, bytes(code))] + blobs:
        path = os.path.join(BUILD, "fp-%s-%d.bin" % (name, v.port))
        with open(path, "wb") as f:
            f.write(data)
        v.cmd('bload "%s" 0 %04x' % (path, addr), quiet_s=0.5)
    v.poke(0xC100, [0])
    v.cmd("g 2000", quiet_s=0.2)
    wait_stub(v, 90)
    return v.mem(res, res + n - 1)


def _jsr(a):  # JSR a
    return [0x20, a & 0xFF, a >> 8]


def _ld(p):  # LDA #<p, LDY #>p: the pointer most entries take
    return [0xA9, p & 0xFF, 0xA0, p >> 8]


# 80 pairs of numbers, always the same: exponents within 32 powers of two of
# 1. In about a third of the pairs the second number is nearly the first with
# the other sign, so that adding them cancels most digits.
def _fp_vectors():
    import random
    r = random.Random(64)
    out = []
    for _ in range(80):
        a = bytes([r.randint(0x60, 0xA0)] + [r.randint(0, 255) for _ in range(4)])
        b = bytes([r.randint(0x60, 0xA0)] + [r.randint(0, 255) for _ in range(4)])
        if r.random() < 0.3:
            b = bytes([a[0], a[1] ^ 0x80]) + a[2:4] + bytes([r.randint(0, 255)])
        out.append((a, b))
    return out


# Hold one ROM (its entries in ep) to the Python model: 80 pairs for each of
# the four operations, then FOUT, then FIN.
def _fp_check(v, ep, who):
    from cbm_float import CbmFloat, fout, fin
    vecs = _fp_vectors()
    model = {"FADD": lambda a, b: a.add(b), "FSUB": lambda a, b: a.sub(b),
             "FMULT": lambda a, b: a.mul(b), "FDIV": lambda a, b: a.div(b)}
    data = b"".join(a + b for a, b in vecs)
    for op, fn in model.items():
        code = []
        for i in range(len(vecs)):
            p, q = 0x5000 + 10 * i, 0x6000 + 5 * i
            # FAC = b, FAC = a op FAC, store FAC at q (LDX #<q, LDY #>q).
            code += _ld(p + 5) + _jsr(ep["MOVFM"]) + _ld(p) + _jsr(ep[op]) + \
                [0xA2, q & 0xFF, 0xA0, q >> 8] + _jsr(ep["MOVMF"])
        raw = _fp_go(v, code, [("data", 0x5000, data)], 0x6000, 5 * len(vecs))
        for i, (a, b) in enumerate(vecs):
            want = fn(CbmFloat.from_bytes(a), CbmFloat.from_bytes(b)).to_bytes()
            got = raw[5 * i:5 * i + 5]
            assert got == want, "%s %s %s %s: model %s, got %s" % (who, op, a.hex(), b.hex(), want.hex(), got.hex())
    # FOUT: the text at $0100 after each number
    nums = [b for _, b in vecs] + [CbmFloat.from_float(x).to_bytes() for x in
                                   (0.1, 1 / 3.0, 99999999.9, 1e9, 0.001, 0.01, 123.456, -32768.0)]
    code = []
    for i in range(len(nums)):
        q = 0x6000 + 16 * i
        # Copy 16 bytes from $0100 to q: LDX #15; LDA $0100,X; STA q,X; DEX;
        # BPL.
        code += _ld(0x5000 + 5 * i) + _jsr(ep["MOVFM"]) + _jsr(ep["FOUT"]) + \
            [0xA2, 15, 0xBD, 0x00, 0x01, 0x9D, q & 0xFF, q >> 8, 0xCA, 0x10, 0xF7]
    raw = _fp_go(v, code, [("data", 0x5000, b"".join(nums))], 0x6000, 16 * len(nums))
    for i, b in enumerate(nums):
        got = raw[16 * i:16 * i + 16].split(b"\0")[0].decode("latin1")
        want = fout(CbmFloat.from_bytes(b))
        assert got == want, "%s FOUT %s: model %r, got %r" % (who, b.hex(), want, got)
    # FIN: TXTPTR at each text, CHRGOT, FIN, store
    texts = ["1", ".5", "123", "1E3", "1.5E-3", "999999999", "9999999999", "3.14159265358979",
             ".1", "1E38", "1E-38", "65535", "1 2 3", "12E-2", "49322.308209", "1.23456789E+20"]
    blob = b""
    at = []
    for t in texts:
        at.append(0x4000 + len(blob))
        blob += t.encode("latin1") + b"\0"
    code = []
    for i, p in enumerate(at):
        q = 0x6000 + 5 * i
        # Point TXTPTR ($7A) at the text; $0079 (CHRGOT) reads its first
        # character into A, as FIN expects.
        code += [0xA9, p & 0xFF, 0x85, 0x7A, 0xA9, p >> 8, 0x85, 0x7B] + _jsr(0x0079) + \
            _jsr(ep["FIN"]) + [0xA2, q & 0xFF, 0xA0, q >> 8] + _jsr(ep["MOVMF"])
    raw = _fp_go(v, code, [("text", 0x4000, blob)], 0x6000, 5 * len(texts))
    for i, t in enumerate(texts):
        want = fin(t)[0].to_bytes()
        got = raw[5 * i:5 * i + 5]
        assert got == want, "%s FIN %r: model %s, got %s" % (who, t, want.hex(), got.hex())


def case_fp_package(v):
    """The float package through its entry points (load, add, subtract,
    multiply, divide, store, print, parse) gives the reference model's
    bytes and text. With SYNTH_ORACLE_ROMS the stock ROM, at its documented
    addresses in a second VICE, is held to the same model."""
    _fp_check(v, FP_STOCK_EP if STOCK else _fp_ours_ep(), "stock" if STOCK else "ours")
    if ORACLE and not STOCK:
        with Vice(kernal=os.path.join(ORACLE, "kernal-901227-03.bin"),
                  basic=os.path.join(ORACLE, "basic-901226-01.bin")) as s:
            _fp_check(s, FP_STOCK_EP, "stock")


def _cart_start(v, body):
    """Dirty zero page and pages 2-7, run a cartridge's start-up calls with
    interrupts off, and return zero page and pages 2-7 as they left them."""
    start_stub(v, """
    sei
    ldx #$FF
    txs
    ldx #2
cs_zp:
    lda #$5A
    sta $0000,x
    inx
    bne cs_zp
cs_pages:
    lda #$5A
    sta $0200,x
    sta $0300,x
    sta $0400,x
    sta $0500,x
    sta $0600,x
    sta $0700,x
    sta $D800,x
    inx
    bne cs_pages
""" + body)
    wait_stub(v)
    return v.mem(0x0000, 0x07FF)


# What the start-up calls must have set up.
def _check_cart_start(m):
    word = lambda a: m[a] | m[a + 1] << 8  # two bytes, low byte first
    assert word(0x0314) == 0xEA31, "IRQ vector $%04X" % word(0x0314)
    # memory from $0800 to $A000, screen at $0400
    assert m[0x0282] == 0x08 and word(0x0283) == 0xA000 and m[0x0288] == 0x04, m[0x0281:0x0289].hex()
    assert m[0x02A6] == 1, "PAL machine not seen ($02A6 = %d)" % m[0x02A6]
    assert m[0x0400:0x07E8] == b" " * 1000, "screen not cleared"
    assert m[0x0286] == 0x0E and m[0x0289] == 10, "text colour, keyboard buffer size"
    assert m[0x00CC] != 0, "the cursor would flash over the cartridge's screen"
    assert word(0x00D1) == 0x0400 and word(0x00F3) == 0xD800 and m[0xD3] == m[0xD6] == 0, "cursor not home"
    # the BASIC vectors point into the BASIC or KERNAL ROM
    assert all(0xA0 <= hi < 0xC0 or hi >= 0xE0 for hi in m[0x0301:0x030C:2]), m[0x0300:0x030C].hex()
    assert m[0x0310] == 0x4C, "USR jump"  # a JMP
    assert word(0x2B) == 0x0801 and word(0x37) == word(0x33) == 0xA000, "BASIC memory bounds"
    # INC $7A, its first instruction
    assert m[0x73:0x75] == bytes([0xE6, 0x7A]), "CHRGET not in zero page"


def case_cart_start_entries(v):
    """An autostart cartridge sets the machine up itself, and many call the
    ROM's start-up routines at their published internal addresses, not the
    jump table: first the calls Impossible Mission's cartridge release makes
    (entering RAMTAS and CINT part way), then the usual whole-routine
    sequence, which ends in a working BASIC."""
    m = _cart_start(v, """
    jsr $FDA3
    lda #0
    sta $0281
    ldx #$00
    ldy #$A0
    jsr $FD8C
    jsr $FD15
    jsr $E51B
    jsr $FF5E
    jsr $E453
    jsr $E3BF
""")
    # The parts one by one, as Impossible Mission does.
    _check_cart_start(m)
    m = _cart_start(v, """
    jsr $FDA3
    jsr $FD50
    jsr $FD15
    jsr $FF5B
    jsr $E453
    jsr $E3BF
""")
    # The whole routines.
    _check_cart_start(m)
    # And from there into BASIC, through its warm start vector.
    start_stub(v, "    jsr $E518\n    jsr $E422\n    lda #$AA\n    sta $C100\n    jmp ($A002)")
    v.resume(1.5)
    v.type_keys("PRINT 6*7\r")
    scr = v.screen()
    assert any("SYNTHETIC ROM" in ln for ln in scr), "no banner\n" + "\n".join(scr)
    assert " 42" in scr, "BASIC does not answer\n" + "\n".join(scr)


def case_restore_cartridge(v):
    """With an autostart cartridge signature (CBM80 at $8004) RESTORE goes
    through the cartridge's NMI vector $8002."""
    stub = [0xEE, 0xF0, 0xC1, 0x68, 0xA8, 0x68, 0xAA, 0x68, 0x40]  # inc $C1F0, restore, RTI
    v.poke(0xC200, stub)
    v.poke(0xC1F0, [0])
    v.poke(0x8002, [0x00, 0xC2, 0xC3, 0xC2, 0xCD, 0x38, 0x30])  # $C200, "CBM80"
    v.press_keys(["Prior"])
    v.poke(0x8004, [0])  # take the signature away again
    assert v.mem(0xC1F0, 0xC1F0)[0] == 1, "cartridge NMI vector not used"  # the handler counted once


def case_reset_cartridge(v):
    """RESET with CBM80 at $8004 ($C3 $C2 $CD $38 $30, as cartridges carry
    it) jumps through $8000 before any setup."""
    v.poke(0xC200, [0xEE, 0xF0, 0xC1, 0x4C, 0x03, 0xC2])     # inc $C1F0; jmp *
    v.poke(0xC1F0, [0])
    v.poke(0x8000, [0x00, 0xC2, 0x00, 0xC2, 0xC3, 0xC2, 0xCD, 0x38, 0x30])
    v.cmd("reset 0", quiet_s=1.0)
    v.resume(1.0)
    v.poke(0x8004, [0])
    assert v.mem(0xC1F0, 0xC1F0)[0] == 1, "cartridge start vector not used"


def font_args():
    # a later -chargen overrides the blank one
    return ["-chargen", SYNTH_CHARGEN]


def _screen_cells(path):
    """Screenshot -> {(row, col): 8 bytes} for the 40x25 text window.
    A pixel is ink when it differs from the background colour."""
    rows = read_png_rgb(path)
    border = rows[0][0]
    # The text window is all that is not border colour.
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
                # One byte for each pixel row, the left pixel in bit 7.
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
            # Codes 0-255 in reading order, then spaces.
            v.poke(0x0400 + base, [base + i if base + i < 256 else 0x20 for i in range(n)])
            v.poke(0xD800 + base, [1] * n)
        v.resume(0.5)                       # let the VIC draw a frame
        cur = v.mem(0x00D1, 0x00D6)  # (only for the message)
        path = os.path.join(BUILD, "vice-font-set%d.png" % set_no)
        if os.path.exists(path):
            os.unlink(path)
        v.screenshot(path)
        cells = _screen_cells(path)
        bad = []
        for code in range(256):
            want = bytes(glyphs[(set_no, code & 0x7F)])
            if code & 0x80:
                want = bytes(b ^ 0xFF for b in want)  # the upper half is the reversed lower half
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
    row = v.mem(0x00D6, 0x00D6)[0]  # the row the cursor is in
    line = list(raw[row * 40:row * 40 + 40])
    assert line[:2] == [0x61, 0x81], "cursor line: %s" % " ".join("%02X" % b for b in line[:8])
    before = v.mem(0xD018, 0xD018)[0]  # $D018 bit 1 picks the character set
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


# One case for each probe in tools/m0_survey.py.
def _entry_point_cases():
    sys.path.insert(0, os.path.join(ROOT, "tools"))
    import m0_survey
    cases = []
    for i, p in enumerate(m0_survey.PROBES):
        c = _entry_point_case(i)
        c.__name__ = "case_entry_point_%s" % p[0][1:]
        cases.append(c)
    return cases


def case_basic_vs_stock(v):
    """Lines and short programs (floats, strings, relations, FOR/NEXT,
    GOSUB, IF, LIST ranges, CONT, errors) print what the stock ROM printed
    for them (tests/basic_stock.json, see tools/basic_vs_stock.py). Starts
    its own VICE sessions; v is not used."""
    import basic_vs_stock
    bad = [b for b in basic_vs_stock.check() if b[0] not in basic_vs_stock.NEAR]
    assert not bad, "\n".join("%r\n  stock %r\n  ours  %r" % b for b in bad)


def case_entry_vs_stock(v):
    """The BASIC ROM entry points compiled BASIC programs call directly
    (MOVFM, CONUPK, FCOMP, FOUT, GIVAYF, ...) give the same registers, flags,
    zero page and screen as the stock ROM's (tools/entry_vs_stock.py; the
    stock ROM runs locally as a black box). Starts its own VICE sessions."""
    if not ORACLE:
        raise Skip("no stock ROMs to compare with (set SYNTH_ORACLE_ROMS)")
    import entry_vs_stock
    lines = []
    assert not entry_vs_stock.check(ORACLE, out=lines.append), "\n".join(lines)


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
    out = []  # the lines after RUN
    for ln in s[start + 1:]:
        t = ln.strip()
        if t == "READY.":
            break
        if t.startswith("?") and t[1:].strip() in inputs:
            continue
        if t:
            out.append(t)
    return out, s


# A case that compares the output of one program with its .expected file.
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


# The cases that need no drive, tape or modem.
CASES = [
    case_boot_banner_ready,
    case_jiffy_clock_advances,
    case_print_expression,
    case_program_list_run,
    case_multiply_and_line_numbers,
    case_insert_line_between,
    case_screen_scrolls,
    case_screen_is_40_columns,
    case_keyboard_matrix, case_key_repeat,
    case_keyboard_cbm_ctrl_keys,
    case_stop_restore_warm_start,
    case_brk_warm_start,
    case_restore_cartridge,
    case_reset_cartridge,
    case_cart_start_entries,
    case_basic_break_in,
    case_basic_poke_peek,
    case_basic_sys_registers,
    case_basic_usr,
    case_basic_wait,
    case_basic_ti_string,
    case_fp_package,
    case_basic_vs_stock,
    case_entry_vs_stock,
] + ACCEPTANCE_CASES

# cases that need the 1541 drive: name -> VICE arguments factory
DISK_CASES = [
    (case_disk_load_byte_exact, drive_args),
    (case_disk_load_to_xy_and_verify, drive_args),
    (case_disk_file_not_found, drive_args),
    (case_disk_save_then_load, drive_args),
    (case_disk_command_channel, drive_args),
    (case_disk_directory, drive_args),
    (case_disk_basic_save_load, drive_args),
    (case_disk_input_long_line, drive_args),
    (case_disk_wild_game, lambda: drive_args(disk=False)),
    (case_disk_device_not_present, lambda: []),
]

# The tape cases; the play arguments attach the test tape, the rec ones an
# empty tape to record on.
TAPE_CASES = [
    (case_tape_load_own_address, tape_play_args),
    (case_tape_load_by_name, tape_play_args),
    (case_tape_load_relocated, tape_play_args),
    (case_tape_load_low_memory, tape_play_args),
    (case_tape_verify, tape_play_args),
    (case_tape_end_of_tape, tape_play_args),
    (case_tape_prompts, tape_play_args),
    (case_tape_worn, tape_play_args),
    (case_tape_found_pause, tape_play_args),
    (case_tape_file_read, tape_play_args),
    (case_tape_file_write, tape_rec_args),
    (case_tape_save_format, tape_rec_args),
    (case_tape_save_then_load, tape_rec_args),
    (case_basic_save_load, tape_rec_args),
    (case_tape_stock_recorded, tape_play_args),
    (case_basic_saved_loads_on_stock, tape_rec_args),
    (case_tape_wild_drax, tape_play_args),
]


# --- RS-232 (VICE's user-port RS-232 talking to a TCP socket here) ---------

class Modem:
    """The far end of the serial line: VICE's RS-232 device connects to this
    socket; bytes the C64 sends arrive here, bytes we send reach its RXD."""

    def __init__(self):
        import threading
        self.srv = socket.socket()
        self.srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.srv.bind(("127.0.0.1", 0))
        self.srv.listen(1)
        self.port = self.srv.getsockname()[1]
        self.conn = None
        self.got = bytearray()
        self.lock = threading.Lock()
        self.thread = threading.Thread(target=self._run, daemon=True)
        self.thread.start()

    def _run(self):  # take one connection and collect all that comes in
        self.srv.settimeout(120)
        try:
            self.conn, _ = self.srv.accept()
        except OSError:
            return
        while True:
            try:
                d = self.conn.recv(4096)
            except OSError:
                return
            if not d:
                return
            with self.lock:  # the main thread reads it at the same time
                self.got += d

    def send(self, data, gap_s=0.0):
        deadline = time.time() + 30
        while self.conn is None:
            if time.time() > deadline:
                raise AssertionError("VICE never connected to the modem socket")
            time.sleep(0.1)
        for b in data:
            self.conn.sendall(bytes([b]))
            if gap_s:  # leave time between the bytes
                time.sleep(gap_s)

    def received(self):
        with self.lock:
            return bytes(self.got)

    def close(self):
        for s in (self.conn, self.srv):
            try:
                if s:
                    s.close()
            except OSError:
                pass


MODEM = None  # the modem of the case that is running


# A new modem for each case, and the VICE options that connect the user port
# to it at this speed.
def rs232_args(baud):
    def args():
        global MODEM
        if MODEM:
            MODEM.close()
        MODEM = Modem()
        return ["-userportdevice", "2", "-rsuserdev", "0", "-rsuserbaud", str(baud),
                "-rsdev1", "127.0.0.1:%d" % MODEM.port, "+rsdev1ip232"]
    return args


# control register: baud index in bits 3-0 (6 = 300, 8 = 1200, 10 = 2400)
BAUD_CODE = {300: 6, 1200: 8, 2400: 10}

# OPEN 2,2,0 with a two-byte name: control and command register.
RS_OPEN = """
    lda #2
    ldx #2
    ldy #0
    jsr $FFBA
    lda #{nlen}
    ldx #<rsname
    ldy #>rsname
    jsr $FFBD
    jsr $FFC0
    php
    pla
    sta $C10D
"""


def rs_open(ctrl, cmd=0x00):
    return RS_OPEN.format(nlen=2), "rsname:\n    .byte $%02X,$%02X\n" % (ctrl, cmd)


def case_rs232_open_state(v):
    """OPEN 2,2,0,CHR$(8)+CHR$(0): parameters at $0293/$0294, 256-byte
    receive and transmit buffers taken from the top of memory ($F7, $F9,
    MEMSIZ $0283/$0284 down by 512); CLOSE gives the memory back."""
    before = v.mem(0x0283, 0x0284)
    code, data = rs_open(0x08)
    body = (code + "    lda $F7\n    sta $C101\n    lda $F8\n    sta $C102\n"
            "    lda $F9\n    sta $C103\n    lda $FA\n    sta $C104\n"
            "    lda $0283\n    sta $C105\n    lda $0284\n    sta $C106\n"
            "    lda $0293\n    sta $C107\n    lda $0294\n    sta $C108\n"
            "    lda #2\n    jsr $FFC3\n"
            "    lda $0283\n    sta $C109\n    lda $0284\n    sta $C10A\n"
            "    jmp rs_end\n" + data + "rs_end:")
    r = run_stub(v, body)
    # top: the end of memory before OPEN.
    top = before[0] | before[1] << 8
    if not STOCK:
        # (the stock ROM returns from this OPEN with carry set and A = 0,
        # which BASIC's OPEN does not treat as an error; ours clears it)
        assert not v.mem(0xC10D, 0xC10D)[0] & 1, "OPEN returned carry set"
    rib, rob = r[0] | r[1] << 8, r[2] | r[3] << 8
    assert r[6:8] == bytes([0x08, 0x00]), "control/command %s" % r[6:8].hex()
    assert (r[4] | r[5] << 8) == top - 512, "MEMSIZ $%04X after OPEN (was $%04X)" % (
        r[4] | r[5] << 8, top)
    assert {rib, rob} == {top - 256, top - 512}, "buffers at $%04X / $%04X" % (rib, rob)
    assert (r[8] | r[9] << 8) == top, "MEMSIZ $%04X after CLOSE" % (r[8] | r[9] << 8)


def case_rs232_keeps_jiffy_clock(v):
    """With RS-232 open (and sending), the jiffy clock still counts 60 a
    second of emulated time: OPEN must leave CIA 1 timer A alone."""
    code, data = rs_open(BAUD_CODE[1200])
    body = (code + "    ldx #2\n    jsr $FFC9\n    lda #$55\n    jsr $FFD2\n    jsr $FFCC\n"
            "    jmp rs_end\n" + data + "rs_end:")
    run_stub(v, body)
    a = v.mem(0xA0, 0xA2)
    v.cmd("sw reset")  # count cycles from here
    v.resume(1.5)
    out = v.cmd("sw")
    b = v.mem(0xA0, 0xA2)
    import re
    m = re.search(r"(\d+)\s*cycles|(\d{4,})", out.replace(",", ""))
    assert m, "no stopwatch reading: %r" % out
    cycles = int(m.group(1) or m.group(2))
    jiffies = ((b[0] << 16) | (b[1] << 8) | b[2]) - ((a[0] << 16) | (a[1] << 8) | a[2])
    rate = jiffies / (cycles / 985248.0)  # jiffies a second of the C64's time
    assert 55 < rate < 65, "jiffy clock at %.1f Hz (%d jiffies in %d cycles)" % (rate, jiffies, cycles)


# Send a text at this speed and see it arrive. The stub waits until the
# transmit buffer is empty ($029D has caught up with $029E).
def _rs_send_case(baud):
    msg = b"HELLO, MODEM 0123456789\r"

    def case(v):
        code, data = rs_open(BAUD_CODE[baud])
        body = (code + "    ldx #2\n    jsr $FFC9\n    ldy #0\n"
                "rs_tx:\n    lda rsmsg,y\n    beq rs_txd\n    jsr $FFD2\n    iny\n    bne rs_tx\n"
                "rs_txd:\n    jsr $FFCC\n"
                "rs_drain:\n    lda $029D\n    cmp $029E\n    bne rs_drain\n"
                "    jmp rs_end\n" + data +
                "rsmsg:\n    .text \"%s\"\n    .byte 13,0\nrs_end:" % msg[:-1].decode())
        run_stub(v, body, timeout_s=60)
        deadline = time.time() + 20  # the last byte may still be on its way
        while time.time() < deadline and len(MODEM.received()) < len(msg):
            v.resume(0.5)
        got = MODEM.received()
        assert got == msg, "modem got %r, want %r" % (got, msg)
    case.__name__ = "case_rs232_send_%d" % baud
    return case


# Receive a text at this speed. The stub sets $C10F to $55 when it is ready,
# so that nothing is sent too early.
def _rs_receive_case(baud):
    msg = b"ABC xyz 789!"

    def case(v):
        code, data = rs_open(BAUD_CODE[baud])
        body = (code + "    ldx #2\n    jsr $FFC6\n    lda #0\n    sta $C10E\n"
                "    lda #$55\n    sta $C10F\n"
                "rs_rx:\n    jsr $FFE4\n    cmp #0\n    beq rs_rx\n    ldy $C10E\n    sta $C140,y\n"
                "    inc $C10E\n    lda $C10E\n    cmp #%d\n    bne rs_rx\n"
                "    jsr $FFCC\n    jsr $FFB7\n    sta $C101\n"
                "    jmp rs_end\n" % len(msg) + data + "rs_end:")
        start_stub(v, body)
        wait_stub(v, 20, flag=0xC10F, value=0x55)
        MODEM.send(msg, gap_s=0.02)
        try:
            wait_stub(v, 60)
        finally:
            n = v.mem(0xC10E, 0xC10E)[0]
            got = v.mem(0xC140, 0xC140 + max(n, 1) - 1)[:n]
        if STOCK:
            # the stock ROM, in VICE, takes the first byte after CHKIN one
            # bit early ($82 for $41); its other bytes are right
            got, want = got[1:], msg[1:]
        else:
            want = msg
        assert got == want, "C64 got %r, want %r" % (got, want)
    case.__name__ = "case_rs232_receive_%d" % baud
    return case


# Open with command register `cmd`, send `text` and wait a little. Results:
# status after OPEN, status after sending, and the transmit buffer's read and
# write index.
def _rs_xline_send(v, cmd, text):
    code, data = rs_open(BAUD_CODE[1200], cmd)
    body = (code + "    lda $0297\n    sta $C101\n    ldx #2\n    jsr $FFC9\n")
    for ch in text:
        body += "    lda #$%02X\n    jsr $FFD2\n" % ord(ch)
    body += ("    jsr $FFCC\n    ldx #120\nxl_w1:\n    ldy #0\nxl_w2:\n    dey\n    bne xl_w2\n"
             "    dex\n    bne xl_w1\n    lda $0297\n    sta $C102\n    lda $029D\n    sta $C103\n"
             "    lda $029E\n    sta $C104\n    jmp rs_end\n" + data + "rs_end:")
    r = run_stub(v, body, timeout_s=30)
    v.resume(0.5)
    return r


def case_rs232_xline_cts(v):
    """x-line handshake (command bit 0) with CTS off (VICE -rsuserctsinv):
    the bytes wait in the buffer and status bit 4 says why; once CTS is on,
    the next CHROUT sends them all. 3-line ignores CTS."""
    r = _rs_xline_send(v, 0x01, "AB")
    assert MODEM.received() == b"", "sent without CTS: %r" % MODEM.received()
    assert r[1] & 0x10, "status $%02X, want bit 4 (CTS missing)" % r[1]
    assert (r[3] - r[2]) & 0xFF == 2, "transmit buffer %d..%d, want 2 bytes waiting" % (r[2], r[3])
    v.cmd('resourceset "RsUserCTSInv" "0"')  # switch CTS on
    run_stub(v, "    ldx #2\n    jsr $FFC9\n    lda #$43\n    jsr $FFD2\n    jsr $FFCC\n")
    deadline = time.time() + 20
    while time.time() < deadline and len(MODEM.received()) < 3:
        v.resume(0.5)
    assert MODEM.received() == b"ABC", "after CTS on: %r" % MODEM.received()
    v.cmd('resourceset "RsUserCTSInv" "1"')
    run_stub(v, "    lda #2\n    jsr $FFC3\n")  # CLOSE, before the next OPEN
    _rs_xline_send(v, 0x00, "D")
    deadline = time.time() + 20
    while time.time() < deadline and len(MODEM.received()) < 4:
        v.resume(0.5)
    assert MODEM.received() == b"ABCD", "3-line without CTS: %r" % MODEM.received()


def case_rs232_xline_dsr(v):
    """x-line with DSR off (VICE -rsuserdsrinv): OPEN sets status bit 6 and
    nothing is sent; RTS and DTR are on, as outputs (port B bits 1, 2)."""
    r = _rs_xline_send(v, 0x01, "AB")
    assert r[0] & 0x40, "status after OPEN $%02X, want bit 6 (DSR missing)" % r[0]
    assert MODEM.received() == b"", "sent without DSR: %r" % MODEM.received()
    ddr, port = v.mem(0xDD03, 0xDD03)[0], v.mem(0xDD01, 0xDD01)[0]
    assert ddr & 0x06 == 0x06 and port & 0x06 == 0x06, "port B $%02X, DDR $%02X" % (port, ddr)


# The line at 1200 baud with one of the handshake lines inverted.
def rs232_line_args(flag):
    base = rs232_args(1200)
    return lambda: base() + [flag]


def case_rs232_empty_status(v):
    """GETIN with nothing received: A = 0 and status bit 3 (buffer empty);
    READST on device 2 returns that status and clears it."""
    code, data = rs_open(BAUD_CODE[1200])
    body = (code + "    ldx #2\n    jsr $FFC6\n    jsr $FFE4\n    sta $C101\n"
            "    jsr $FFB7\n    sta $C102\n    jsr $FFB7\n    sta $C103\n    jsr $FFCC\n"
            "    lda #2\n    jsr $FFC3\n"
            "    jmp rs_end\n" + data + "rs_end:")
    r = run_stub(v, body)
    assert r[0] == 0 and r[1] & 0x08 and not r[2] & 0x08, "GETIN %02X, ST %02X then %02X" % (
        r[0], r[1], r[2])


RS232_CASES = [
    (case_rs232_open_state, rs232_args(1200)),
    (case_rs232_keeps_jiffy_clock, rs232_args(1200)),
    (case_rs232_empty_status, rs232_args(1200)),
    (_rs_send_case(300), rs232_args(300)),
    (_rs_send_case(1200), rs232_args(1200)),
    (_rs_send_case(2400), rs232_args(2400)),
    (_rs_receive_case(300), rs232_args(300)),
    (_rs_receive_case(1200), rs232_args(1200)),
    (case_rs232_xline_cts, rs232_line_args("-rsuserctsinv")),
    (case_rs232_xline_dsr, rs232_line_args("-rsuserdsrinv")),
]


# Check that the tools and the images are there, choose the cases whose name
# contains one of the arguments (all of them without any), and run each in a
# VICE of its own.
def main(argv):
    for tool in ("x64sc", "Xvfb", "xdpyinfo", "xdotool"):
        if subprocess.run(["which", tool], stdout=subprocess.DEVNULL).returncode:
            print("vice-test: %s not found (apt-get install vice xvfb x11-utils xdotool)" % tool)
            return 2
    for img in (KERNAL, BASIC, SYNTH_CHARGEN):
        if not os.path.exists(img):
            print("vice-test: %s missing; run make build" % img)
            return 2
    # Each entry is a case and a function that gives its VICE options (list()
    # is no options). The function is called just before the case runs,
    # because some make the disk or tape image.
    plan = [(c, list) for c in CASES + _entry_point_cases()] + FONT_CASES + DISK_CASES + TAPE_CASES + RS232_CASES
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
