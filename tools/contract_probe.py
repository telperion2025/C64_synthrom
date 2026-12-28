"""M0 contract probe: rank what real software actually calls on the ROM contract."""

import argparse
import csv
import os
import re
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from vice_headless import ViceSession

# The 39 documented KERNAL entries; each gets a breakpoint.
JUMP_TABLE = [
    ("CINT", 0xFF81), ("IOINIT", 0xFF84), ("RAMTAS", 0xFF87), ("RESTOR", 0xFF8A),
    ("VECTOR", 0xFF8D), ("SETMSG", 0xFF90), ("SECOND", 0xFF93), ("TKSA", 0xFF96),
    ("MEMTOP", 0xFF99), ("MEMBOT", 0xFF9C), ("SCNKEY", 0xFF9F), ("SETTMO", 0xFFA2),
    ("ACPTR", 0xFFA5), ("CIOUT", 0xFFA8), ("UNTLK", 0xFFAB), ("UNLSN", 0xFFAE),
    ("LISTEN", 0xFFB1), ("TALK", 0xFFB4), ("READST", 0xFFB7), ("SETLFS", 0xFFBA),
    ("SETNAM", 0xFFBD), ("OPEN", 0xFFC0), ("CLOSE", 0xFFC3), ("CHKIN", 0xFFC6),
    ("CHKOUT", 0xFFC9), ("CLRCHN", 0xFFCC), ("CHRIN", 0xFFCF), ("CHROUT", 0xFFD2),
    ("LOAD", 0xFFD5), ("SAVE", 0xFFD8), ("SETTIM", 0xFFDB), ("RDTIM", 0xFFDE),
    ("STOP", 0xFFE1), ("GETIN", 0xFFE4), ("CLALL", 0xFFE7), ("UDTIM", 0xFFEA),
    ("SCREEN", 0xFFED), ("PLOT", 0xFFF0), ("IOBASE", 0xFFF3),
]

# The system variables programs like to touch; each range gets a watchpoint
# for stores.
ZP_RANGES = [
    ("KERNAL I/O area", 0x0090, 0x00A3),
    ("BASIC pointers", 0x002B, 0x003A),
    ("editor/keyboard", 0x00C0, 0x00D0),
    ("screen line links", 0x00D9, 0x00F1),
    ("misc system vars", 0x0277, 0x0288),
]

# What VICE's list of breakpoints looks like: an address and, further on in
# the line, its hit count; or just an address.
_HIT_RE = re.compile(r"\$([0-9A-Fa-f]{4,6}).*?hit\s*count\D*(\d+)", re.IGNORECASE)
_ADDR_ONLY_RE = re.compile(r"\$([0-9A-Fa-f]{4,6})")


# The monitor commands that set all of the above.
def probe_commands():
    cmds = []
    for name, addr in JUMP_TABLE:
        cmds.append("break exec $%04X" % addr)
    for name, lo, hi in ZP_RANGES:
        cmds.append("watch store $%04X $%04X" % (lo, hi))
    return cmds


# {address: hits} from the monitor's listing. A line without a count is taken
# as one hit.
def parse_hits(monitor_listing):
    hits = defaultdict(int)
    for line in monitor_listing.splitlines():
        m = _HIT_RE.search(line)
        if m:
            hits[int(m.group(1), 16)] += int(m.group(2))  # hex address, decimal count
            continue
        m = _ADDR_ONLY_RE.search(line)
        if m and "break" in line.lower() or (m and "watch" in line.lower()):
            hits[int(m.group(1), 16)] += 1
    return hits


# The rows of the tab-separated manifest, without comments.
def load_manifest(path):
    rows = []
    with open(path, newline="") as f:
        for row in csv.DictReader(f, delimiter="\t"):
            if row.get("name") and not row["name"].startswith("#"):
                rows.append(row)
    return rows


# Run one program on the ROMs in rom_dir with every probe set, for the given
# time, and return (name, hits). VICE is stopped whatever happens.
def run_probe(row, corpus_dir, rom_dir, run_seconds, vice_bin, port):
    name = row["name"]
    kind = row.get("type", "prg")
    rel = row["file"]
    path = os.path.join(corpus_dir, rel)
    kwargs = dict(vice_bin=vice_bin, port=port,
                  basic=os.path.join(rom_dir, "basic.bin"),
                  kernal=os.path.join(rom_dir, "kernal.bin"),
                  chargen=os.path.join(rom_dir, "chargen.bin"))
    if kind == "d64":  # a disk goes in drive 8; anything else is autostarted
        kwargs["disk8"] = path
    else:
        kwargs["autostart"] = path
    session = ViceSession(**kwargs)
    session.start()
    try:
        for c in probe_commands():
            session.mon.cmd(c)
        session.run_for(run_seconds)
        listing = session.mon.cmd("break") + session.mon.cmd("watch")
        return name, parse_hits(listing)
    finally:
        session.quit()


# The report in Markdown: all programs added up, then the eight most used
# addresses of each.
def render_report(results):
    total = defaultdict(int)
    for name, hits in results:
        for addr, n in hits.items():
            total[addr] += n
    lines = ["# M0 contract-probe coverage report", "",
             "Ranked hit counts across the corpus (higher = more load-bearing).", ""]
    rows = sorted(total.items(), key=lambda kv: -kv[1])
    lines.append("| Address | Hits | Entry |")
    lines.append("|--------|------|-------|")
    name_by_addr = {addr: n for n, addr in JUMP_TABLE}
    for addr, n in rows:
        lines.append("| $%04X | %d | %s |" % (addr, n, name_by_addr.get(addr, "")))
    lines.append("")
    lines.append("## Per-item results")
    for name, hits in results:
        top = sorted(hits.items(), key=lambda kv: -kv[1])[:8]
        lines.append("### %s" % name)
        lines.append(", ".join("$%04X×%d" % (a, n) for a, n in top) or "(no hits)")
        lines.append("")
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description="M0 contract-probe survey runner")
    ap.add_argument("--corpus-dir", required=True, help="directory of preserved software")
    ap.add_argument("--manifest", required=True, help="TSV manifest (name, type, file, run_seconds)")
    ap.add_argument("--rom-dir", required=True, help="dir with oracle basic/kernal/chargen .bin")
    ap.add_argument("--vice", default="x64")
    ap.add_argument("--run-seconds", type=float, default=20.0)
    ap.add_argument("--port", type=int, default=6510)
    ap.add_argument("--out", default="docs/c64/m0-coverage-report.md")
    args = ap.parse_args()

    results = []
    for i, row in enumerate(load_manifest(args.manifest)):
        secs = float(row.get("run_seconds") or args.run_seconds)
        # a port each, in case one is slow to close
        name, hits = run_probe(row, args.corpus_dir, args.rom_dir, secs, args.vice, args.port + i)
        print("%s: %d probed addresses hit" % (name, len(hits)))
        results.append((name, hits))

    report = render_report(results)
    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, "w") as f:
        f.write(report + "\n")
    print("wrote %s" % args.out)


if __name__ == "__main__":
    main()
