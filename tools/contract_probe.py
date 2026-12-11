"""M0 contract probe: rank what real software actually calls on the ROM contract."""

import argparse
import csv
import os
import re
import sys
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from vice_headless import ViceSession

JUMP_TABLE = [
    ("SCINIT", 0xFF81), ("IOINIT", 0xFF84), ("RAMTAS", 0xFF87), ("RESTOR", 0xFF8A),
    ("VECTOR", 0xFF8D), ("SETMSG", 0xFF90), ("SECOND", 0xFF93), ("TKSA", 0xFF96),
    ("MEMTOP", 0xFF99), ("MEMBOT", 0xFF9C), ("KEY", 0xFF9F), ("SETNAM", 0xFFA2),
    ("SETLFS", 0xFFA5), ("OPEN", 0xFFA8), ("CLOSE", 0xFFAB), ("CHKIN", 0xFFAE),
    ("CHKOUT", 0xFFB1), ("CLRCHN", 0xFFB4), ("BASIN", 0xFFB7), ("BSOUT", 0xFFBA),
    ("LOAD", 0xFFBD), ("SAVE", 0xFFC0), ("SETTIM", 0xFFC3), ("RDTIM", 0xFFC6),
    ("STOP", 0xFFC9), ("GETIN", 0xFFCC), ("CLALL", 0xFFCF), ("UDTIM", 0xFFD2),
    ("SCREEN", 0xFFD5), ("PLOT", 0xFFD8), ("IOBASE", 0xFFDB), ("CINT", 0xFFE1),
]

ZP_RANGES = [
    ("KERNAL I/O area", 0x0090, 0x00A3),
    ("BASIC pointers", 0x002B, 0x003A),
    ("editor/keyboard", 0x00C0, 0x00D0),
    ("screen line links", 0x00D9, 0x00F1),
    ("misc system vars", 0x0277, 0x0288),
]

_HIT_RE = re.compile(r"\$([0-9A-Fa-f]{4,6}).*?hit\s*count\D*(\d+)", re.IGNORECASE)
_ADDR_ONLY_RE = re.compile(r"\$([0-9A-Fa-f]{4,6})")


def probe_commands():
    cmds = []
    for name, addr in JUMP_TABLE:
        cmds.append("break exec $%04X" % addr)
    for name, lo, hi in ZP_RANGES:
        cmds.append("watch store $%04X $%04X" % (lo, hi))
    return cmds


def parse_hits(monitor_listing):
    hits = defaultdict(int)
    for line in monitor_listing.splitlines():
        m = _HIT_RE.search(line)
        if m:
            hits[int(m.group(1), 16)] += int(m.group(2))
            continue
        m = _ADDR_ONLY_RE.search(line)
        if m and "break" in line.lower() or (m and "watch" in line.lower()):
            hits[int(m.group(1), 16)] += 1
    return hits


def load_manifest(path):
    rows = []
    with open(path, newline="") as f:
        for row in csv.DictReader(f, delimiter="\t"):
            if row.get("name") and not row["name"].startswith("#"):
                rows.append(row)
    return rows


def run_probe(row, corpus_dir, rom_dir, run_seconds, vice_bin, port):
    name = row["name"]
    kind = row.get("type", "prg")
    rel = row["file"]
    path = os.path.join(corpus_dir, rel)
    kwargs = dict(vice_bin=vice_bin, port=port,
                  basic=os.path.join(rom_dir, "basic.bin"),
                  kernal=os.path.join(rom_dir, "kernal.bin"),
                  chargen=os.path.join(rom_dir, "chargen.bin"))
    if kind == "d64":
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
