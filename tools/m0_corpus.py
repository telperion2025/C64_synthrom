#!/usr/bin/env python3
"""M0 contract probe over a corpus of openly licensed C64 programs.

For each program in docs/c64/m0-corpus.txt (fetched at run time from its
repository and pinned by SHA-256; never committed):

1. Call sites: every JSR/JMP absolute with an operand in $A000-$BFFF or
   $E000-$FFFF, found in the file as loaded and in RAM dumps taken while
   the program runs on the stock ROMs (packed programs unpack first).
2. Calls: the program is autostarted again on the stock ROMs (local
   black-box oracle) with a breakpoint on each site. A site that executes
   with its JSR/JMP intact and the target ROM banked in counts as the
   program calling that ROM address (data that only looks like code never
   executes).
3. Outcome: the program runs for the same number of cycles on the stock
   ROMs and on ours; the two exit screenshots are compared pixel by pixel.

Writes a JSON result file; --report turns it into docs/c64/m0-corpus-report.md.
"""

import hashlib
import json
import os
import re
import subprocess
import sys
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
sys.path.insert(0, HERE)
import vice_test as vt  # noqa: E402

CORPUS = os.path.join(ROOT, "docs", "c64", "m0-corpus.txt")
CACHE = os.path.join(ROOT, "build", "corpus")
JUMP_TABLE = [0xFF81 + 3 * i for i in range(39)]  # $FF81..$FFF3
CYCLES = 40_000_000          # about 40 s of C64 time


# The programs in the list: repository, branch, path, licence and SHA-256 on
# each line.
def corpus():
    out = []
    for ln in open(CORPUS):
        ln = ln.strip()
        if not ln or ln.startswith("#"):
            continue
        repo, branch, path, lic, sha = ln.split()
        out.append(dict(repo=repo, branch=branch, path=path, lic=lic, sha=sha))
    return out


# The file from the cache, or from GitHub the first time. The hash is checked
# both times, so a program that was changed upstream is never run.
def fetch(e):
    os.makedirs(CACHE, exist_ok=True)
    name = (e["repo"] + "__" + e["path"]).replace("/", "_")
    dst = os.path.join(CACHE, name)
    if not os.path.exists(dst):
        url = "https://raw.githubusercontent.com/%s/%s/%s" % (e["repo"], e["branch"], e["path"])
        with urllib.request.urlopen(url, timeout=60) as r:
            open(dst, "wb").write(r.read())
    if hashlib.sha256(open(dst, "rb").read()).hexdigest() != e["sha"]:
        raise RuntimeError("%s: SHA-256 differs from the pinned one" % name)
    return dst


# Does an address lie in the BASIC or KERNAL ROM?
def in_rom(a):
    return 0xA000 <= a <= 0xBFFF or a >= 0xE000


def call_sites(data, base):
    """{address: (opcode, target)} for every JSR/JMP absolute in data (loaded
    at base) whose operand is a ROM address, and that sits below $A000 or
    in $C000-$CFFF (RAM that is never under ROM). Zero page is left out:
    BASIC itself runs a JMP at $54 for each function call."""
    t = {}
    for i in range(len(data) - 2):
        if data[i] in (0x20, 0x4C):  # JSR or JMP absolute
            a = data[i + 1] | data[i + 2] << 8
            at = base + i
            if in_rom(a) and (0x100 <= at < 0xA000 or 0xC000 <= at < 0xD000):
                t[at] = (data[i], a)
    return t


# The stock ROMs: from the directory vice_test found, else /tmp/oracle.
def stock_roms():
    o = vt.ORACLE or "/tmp/oracle"
    return os.path.join(o, "kernal-901227-03.bin"), os.path.join(o, "basic-901226-01.bin")


# What the monitor prints when a breakpoint stops the program, and the cycle
# counter at the end of the register line.
_STOP = re.compile(r"\(Stop on\s+exec ([0-9a-f]{4})\)")
_CYC = re.compile(r"^\.;[0-9a-f]{4} .* (\d+)\s*$", re.M)


# The machine's cycle counter (reading it stops the machine).
def cycles(v):
    m = _CYC.search(v.cmd("r", quiet_s=0.2))
    return int(m.group(1)) if m else 0


# VICE options: a disk needs a drive with a 1541 ROM, a program is put
# straight into memory.
def _args(path):
    if path.lower().endswith(".d64"):
        return ["-chargen", vt.SYNTH_CHARGEN] + vt.drive_args(disk=False)
    return ["-chargen", vt.SYNTH_CHARGEN, "-autostartprgmode", "1"]


def _start(v, path, before_run=None):
    """Start the program (stopped, about to run); returns the cycle count it
    starts at. A .PRG is
    autostarted (injected, then RUN); a .D64 is attached to the true-drive
    1541 and started as a user would: LOAD"*",8,1 then RUN (VICE's own disk
    autostart patches stock-ROM addresses, so it cannot drive other ROMs)."""
    if not path.lower().endswith(".d64"):
        if before_run:
            before_run()
        v.cmd('autostart "%s"' % path, quiet_s=1.0)
        return 0                 # autostart resets the machine and its clock
    v.cmd('attach "%s" 8' % path, quiet_s=1.0)
    v.type_keys('LOAD"*",8,1\r', run_s=1.0)
    t_end = time.time() + 120
    while time.time() < t_end:
        # one READY. from the start, one after LOAD
        if sum(ln.startswith("READY.") for ln in v.screen()) >= 2:
            break
        v.resume(1.0)
    if before_run:
        before_run()             # (breakpoints set now are not hit by LOAD)
    v.poke(0x0277, [0x52, 0x55, 0x4E, 0x0D])     # RUN
    v.poke(0x00C6, [4])
    return cycles(v)             # the run is timed from RUN, not from LOAD


# Let it run until a breakpoint stops it, or for `secs` seconds.
def _wait_stop(v, secs):
    out, t_end = "", time.time() + secs
    while time.time() < t_end:
        out += v._drain(0.3)
        if _STOP.search(out):
            return out
    return out + v.cmd("r", quiet_s=0.2)  # still running: stop it


def ram_sites(path, dumps=5):
    """Call sites in RAM as the program leaves it (packed programs only
    show their calls once unpacked): RAM is dumped every CYCLES/dumps."""
    kern, basic = stock_roms()
    t = {}
    dump = os.path.join(CACHE, "ram-%d.bin" % os.getpid())
    with vt.Vice(extra_args=_args(path), kernal=kern, basic=basic, boot_s=2) as v:
        # Dump RAM a few times during the run: some programs unpack in stages.
        # "bank ram" makes the monitor see the RAM under the ROMs.
        start = _start(v, path)
        for i in range(1, dumps + 1):
            goal = start + CYCLES * i // dumps
            while cycles(v) < goal:
                v.resume(0.5)
            v.cmd("bank ram", quiet_s=0.05)
            if os.path.exists(dump):
                os.unlink(dump)
            v.cmd('s "%s" 0 0000 ffff' % dump, quiet_s=1.0)
            v.cmd("bank cpu", quiet_s=0.05)
            if os.path.exists(dump):  # [2:]: the dump starts with its load address
                t.update(call_sites(open(dump, "rb").read()[2:], 0))
    return t


def survey_calls(path, sites, wall_s=300):
    """Break on each call site (never inside the ROM, so the ROM's own
    calls cost nothing); a stop where the instruction is still the JSR/JMP
    to a ROM address that is banked in counts as a call."""
    kern, basic = stock_roms()
    calls = {}
    with vt.Vice(extra_args=_args(path), kernal=kern, basic=basic, boot_s=2) as v:
        num = {}  # call site to its breakpoint number

        def set_breaks():
            for at in sorted(sites):
                out = v.cmd("break exec %04x" % at, quiet_s=0.03)
                m = re.search(r"BREAK: (\d+)", out)
                if m:
                    num[at] = int(m.group(1))
        start = _start(v, path, set_breaks)
        v.sock.sendall(b"x\n")  # x: leave the monitor and run on
        out = _wait_stop(v, 20)
        deadline = time.time() + wall_s
        while time.time() < deadline and num:
            # Only the last stop in the output counts.
            m = None
            for m in _STOP.finditer(out):
                pass
            if m:
                at = int(m.group(1), 16)
                code = v.mem(at, at + 2)  # what is at the site now
                port = v.mem(1, 1)[0]
                tgt = code[1] | code[2] << 8  # the address it calls
                # $01 bits 0 and 1 bank the BASIC ROM in, bit 1 the KERNAL.
                visible = (0xA000 <= tgt < 0xC000 and port & 3 == 3) or (tgt >= 0xE000 and port & 2)
                if code[0] in (0x20, 0x4C) and in_rom(tgt) and visible:
                    kind = "JSR" if code[0] == 0x20 else "JMP"
                    calls.setdefault(tgt, set()).add(kind)
                # One hit is enough: without the breakpoint the program goes
                # on at full speed.
                if at in num:
                    v.cmd("delete %d" % num.pop(at), quiet_s=0.03)
            if cycles(v) - start > CYCLES:
                break
            v.sock.sendall(b"x\n")
            out = _wait_stop(v, 20)
    return {a: "/".join(sorted(k)) for a, k in calls.items()}


# Run a program without the monitor for CYCLES cycles and return the last
# picture. VICE needs an X server, so a virtual one is started for it.
def exit_shot(path, kernal, basic, png):
    if os.path.exists(png):
        os.unlink(png)
    if path.lower().endswith(".d64"):
        args = vt.drive_args(disk=False) + ["-8", path, "-keybuf", 'load"*",8,1\nrun\n']
    else:
        args = ["-autostartprgmode", "1", "-drive8type", "0", "-autostart", path]
    disp = ":%d" % (150 + os.getpid() % 100)  # a display number that others are not likely to use
    x = subprocess.Popen(["Xvfb", disp, "-screen", "0", "800x600x24", "-nolisten", "tcp"],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        time.sleep(1.0)
        subprocess.run(["x64sc", "-default", "-config", "/dev/null", "-kernal", kernal,
                        "-basic", basic, "-chargen", vt.SYNTH_CHARGEN, "-sounddev", "dummy",
                        "-warp", "-limitcycles", str(CYCLES), "-exitscreenshot", png]
                       + args,
                       env=dict(os.environ, DISPLAY=disp), stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, timeout=300)
    finally:
        x.kill()
    return vt.read_png_rgb(png) if os.path.exists(png) else None


# The share of equal pixels in two pictures; 0 when one is missing.
def same_pixels(a, b):
    if a is None or b is None:
        return 0.0
    tot = same = 0
    for ra, rb in zip(a, b):
        for p, q in zip(ra, rb):
            tot += 1
            same += p == q
    return same / tot if tot else 0.0


# Both survey steps for one program, with up to three tries; None if VICE
# never came up.
def survey(path, data, key):
    for attempt in range(3):     # VICE rigs sometimes fail to come up
        try:
            sites = ram_sites(path)
            if path.lower().endswith(".prg"):
                # a .PRG starts with its load address
                sites.update(call_sites(data[2:], data[0] | data[1] << 8))
            return survey_calls(path, sites)
        except (OSError, RuntimeError) as e:
            print("retry %s: %r" % (key, e), flush=True)
            time.sleep(5)
    return None


# Go through the list and add each program's result to the JSON file after it
# has run, so that a stopped survey goes on where it was. With names in
# `only`, just those are run, again if need be.
def run(results_path, only=()):
    res = json.load(open(results_path)) if os.path.exists(results_path) else {}
    kern, basic = stock_roms()
    for e in corpus():
        key = e["repo"] + "/" + e["path"]
        if only and not any(o in key for o in only):
            continue
        if key in res and not only:
            continue
        path = fetch(e)
        data = open(path, "rb").read()
        t0 = time.time()
        if os.environ.get("M0_SHOTS_ONLY") and key in res:  # pictures only: keep the calls found before
            calls = {int(a, 16): k for a, k in res[key]["calls"].items()}
        else:
            calls = survey(path, data, key)
            if calls is None:
                continue
        shot = os.path.join(CACHE, "shot-%d" % os.getpid())
        st = exit_shot(path, kern, basic, shot + "-stock.png")
        ours = exit_shot(path, vt.KERNAL, vt.BASIC, shot + "-ours.png")
        if st is not None and ours is not None and st == ours:
            match = 1.0
        else:
            match = same_pixels(st, ours)
            # Keep both pictures of a program that looks different.
            if match < 0.999:
                for s in ("stock", "ours"):
                    os.replace(shot + "-%s.png" % s,
                               os.path.join(CACHE, "%s-%s.png" % (os.path.basename(path), s)))
        res[key] = {"lic": e["lic"], "calls": {"%04X" % a: k for a, k in sorted(calls.items())},
                    "match": round(match, 4), "secs": round(time.time() - t0)}
        print("%-70s %3d calls  %.1f%% same" % (key[:70], len(calls), 100 * match), flush=True)
        json.dump(res, open(results_path, "w"), indent=1, sort_keys=True)
    return res




# --- report -------------------------------------------------------------------
# Documented names (memory maps; KERNAL jump table from the Programmer's
# Reference Guide).
NAMES = {
    0xFF81: "CINT", 0xFF84: "IOINIT", 0xFF87: "RAMTAS", 0xFF8A: "RESTOR", 0xFF8D: "VECTOR",
    0xFF90: "SETMSG", 0xFF93: "SECOND", 0xFF96: "TKSA", 0xFF99: "MEMTOP", 0xFF9C: "MEMBOT",
    0xFF9F: "SCNKEY", 0xFFA2: "SETTMO", 0xFFA5: "ACPTR", 0xFFA8: "CIOUT", 0xFFAB: "UNTLK",
    0xFFAE: "UNLSN", 0xFFB1: "LISTEN", 0xFFB4: "TALK", 0xFFB7: "READST", 0xFFBA: "SETLFS",
    0xFFBD: "SETNAM", 0xFFC0: "OPEN", 0xFFC3: "CLOSE", 0xFFC6: "CHKIN", 0xFFC9: "CHKOUT",
    0xFFCC: "CLRCHN", 0xFFCF: "CHRIN", 0xFFD2: "CHROUT", 0xFFD5: "LOAD", 0xFFD8: "SAVE",
    0xFFDB: "SETTIM", 0xFFDE: "RDTIM", 0xFFE1: "STOP", 0xFFE4: "GETIN", 0xFFE7: "CLALL",
    0xFFEA: "UDTIM", 0xFFED: "SCREEN", 0xFFF0: "PLOT", 0xFFF3: "IOBASE",
    0xE544: "clear screen", 0xE566: "cursor home", 0xE716: "screen CHROUT",
    0xEA31: "IRQ handler", 0xEA7E: "IRQ: acknowledge CIA 1 and exit", 0xEA81: "IRQ exit",
    0xEA87: "SCNKEY (internal)", 0xAB1E: "STROUT", 0xBDCD: "print A/X as integer",
    0xA533: "LINKPRG (relink lines)", 0xA659: "TXTPTR to start + CLR",
    0xA68E: "STXTPT (TXTPTR to start)", 0xA7AE: "NEWSTT (next statement)",
    0xE56C: "set screen line pointers", 0xEA24: "colour pointer from screen pointer", 0xE097: "RND", 0xA7E7: "execute a statement",
    0xBBA2: "MOVFM (FAC = mem)", 0xBBD7: "MOVMF (mem = FAC)", 0xBBFC: "MOVFA (FAC = ARG)",
    0xBA8C: "CONUPK (ARG = mem)", 0xBC1B: "ROUND", 0xBC2B: "SIGN", 0xBC5B: "FCOMP",
    0xBC9B: "QINT", 0xBCCC: "INT", 0xB391: "GIVAYF (FAC = A/Y)", 0xB395: "GIVAYF (later entry)",
    0xB3A2: "SNGFLT (FAC = Y)", 0xB1AA: "FAC to integer in A/Y", 0xB7F7: "GETADR (FAC to address)",
    0xB867: "FADD (FAC += mem)", 0xBDDF: "FOUT (number to text)",
    0xAB25: "print X characters from ($22)", 0xAB3B: "cursor right (PRINT spacing)",
    0xAF7E: "TI to FAC (normalise)", 0xAF87: "copy TI into FAC", 0xAFE9: "AND (FAC, ARG)",
    0xA9E7: "TI$ = (set the clock)",
    0xAED4: "NOT (FAC)", 0xB850: "FSUB (FAC = mem - FAC)", 0xB853: "FSUBT (FAC = ARG - FAC)",
    0xB86A: "FADDT (FAC = ARG + FAC)", 0xBA28: "FMULT (FAC *= mem)", 0xBC0C: "MOVAF (ARG = FAC)",
    0xBC39: "SGN", 0xB9EA: "LOG", 0xBF71: "SQR", 0xBF7B: "FPWRT (FAC = ARG ^ FAC)",
    0xBFED: "EXP", 0xB7B5: "VAL of a string", 0xA560: "INLIN (input a line)",
    0xACF4: "?EXTRA IGNORED", 0xAF84: "TI to FAC (read the clock)", 0xE264: "COS",
    0xE26B: "SIN", 0xE2B4: "TAN", 0xE30E: "ATN", 0xBE68: "TI$ digits (GETTI)",
}
# BASIC entry points compiled programs call, pinned in src/basic/entries*.asm
# (the same list as the pins)
COMPILED = {0xA437, 0xA9E7, 0xAB25, 0xAB3B, 0xAF08, 0xAF7E, 0xAF87, 0xAFE6, 0xAFE9, 0xB1AA,
            0xB248, 0xB391, 0xB395, 0xB3A2, 0xB7F7, 0xB867, 0xBA30, 0xBA8C, 0xBB0F, 0xBB14,
            0xBBA2, 0xBBD4, 0xBBD7, 0xBBFC, 0xBC1B, 0xBC2B, 0xBC58, 0xBC5B, 0xBC9B, 0xBCCC,
            0xBDDF, 0xE097, 0xAED4, 0xB850, 0xB853, 0xB86A, 0xBA28, 0xBC0C, 0xBC39, 0xB9EA,
            0xBF71, 0xBF7B, 0xBFED, 0xB7B5, 0xA560, 0xACF4, 0xAF84, 0xE264, 0xE26B, 0xE2B4,
            0xE30E, 0xBE68}
# Our ROMs: the jump table plus the internal entry points pinned at the stock
# address (.org or .pin).
OURS = set(JUMP_TABLE) | {0xE544, 0xE566, 0xE716, 0xEA24, 0xEA31, 0xEA7E, 0xEA81, 0xEA87,
                          0xAB1E, 0xBDCD, 0xA533, 0xA659, 0xA68E, 0xA7AE,
                          0xFDA3, 0xFD50, 0xFD8C, 0xFD15, 0xFF5B, 0xFF5E, 0xE518, 0xE51B, 0xE453,
                          0xE3BF, 0xE422} | COMPILED


# Write the report: the addresses by how many programs use them, then the
# programs.
def report(res, out):
    from collections import defaultdict
    by = defaultdict(list)
    # Turn it round: address to the programs that call it.
    for key, r in res.items():
        for a, k in r["calls"].items():
            by[int(a, 16)].append((key, k))
    L = ["# M0 corpus survey: what real programs call in the ROM", "",
         "Generated by `tools/m0_corpus.py` from `docs/c64/m0-corpus.txt`: %d openly licensed"
         " C64 programs (games, demos, utilities, BASIC extensions and compiled BASIC) from"
         " GitHub, fetched at run time and pinned by SHA-256, never committed." % len(res), "",
         "Method: every JSR/JMP absolute into $A000-$BFFF or $E000-$FFFF found in the file"
         " and in RAM dumps taken while the program runs (so packed programs count once"
         " unpacked) gets a breakpoint; on the stock ROMs (local black-box oracle) a site that"
         " executes with the target ROM banked in is a call. Calls through vectors or RTS"
         " tricks are not seen, and a site in a RAM dump can be missed in one run, so the calls"
         " listed are the union of the last three runs. Then each program runs 40 million cycles on the stock ROMs"
         " and on ours and the final screens are compared pixel by pixel.", "",
         "## ROM addresses called, most used first", "",
         "| Address | What | Programs | How | Ours |", "|---|---|---|---|---|"]
    for a in sorted(by, key=lambda a: (-len(by[a]), a)):
        hows = sorted({h for _, k in by[a] for h in k.split("/")})
        L.append("| $%04X | %s | %d | %s | %s |" % (a, NAMES.get(a, ""), len(by[a]), "/".join(hows),
                                                   "yes" if a in OURS else "**no**"))
    L += ["", "## Programs", "",
          "| Program | Licence | ROM calls | Same pixels as stock |", "|---|---|---|---|"]
    for key in sorted(res, key=str.lower):
        r = res[key]
        L.append("| %s | %s | %d | %.1f%% |" % (key, r["lic"], len(r["calls"]), 100 * r["match"]))
    open(out, "w").write("\n".join(L) + "\n")


if __name__ == "__main__":
    out = os.environ.get("M0_RESULTS", os.path.join(ROOT, "build", "m0-corpus.json"))
    if sys.argv[1:2] == ["--report"]:
        report(json.load(open(out)), sys.argv[2] if len(sys.argv) > 2 else
               os.path.join(ROOT, "docs", "c64", "m0-corpus-report.md"))
    else:
        run(out, sys.argv[1:])
