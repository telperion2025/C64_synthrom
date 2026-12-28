"""Golden-trace harness: run a program under two ROM sets, hash observable state, diff."""

import argparse
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from petscii import ram_hash, screen_grid, screen_hash
from vice_headless import ViceSession

# The parts of memory that are hashed, both addresses included.
RAM_REGIONS = [
    ("zero_page", 0x0000, 0x00FF),
    ("buffers", 0x0200, 0x03FF),
    ("screen", 0x0400, 0x07FF),
    ("color", 0xD800, 0xDBFF),
    ("full_ram", 0x0000, 0xFFFF),
]


# Run the program for some seconds on one ROM set and take the hashes and the
# screen text.
def capture_trace(vice_bin, rom_dir, program, run_seconds, port):
    session = ViceSession(vice_bin=vice_bin, port=port,
                          basic=os.path.join(rom_dir, "basic.bin"),
                          kernal=os.path.join(rom_dir, "kernal.bin"),
                          chargen=os.path.join(rom_dir, "chargen.bin"),
                          autostart=program)
    session.start()
    try:
        session.run_for(run_seconds)
        trace = {"program": os.path.basename(program), "run_seconds": run_seconds}
        for name, lo, hi in RAM_REGIONS:
            data = session.read_mem(lo, hi + 1)
            trace[name + "_sha256"] = ram_hash(data)
        trace["screen_sha256"] = screen_hash(session.screen_ram())
        trace["screen_text"] = screen_grid(session.screen_ram())
        return trace
    finally:
        session.quit()


# The report in Markdown: a table of the regions, and the screen lines that
# differ. Only the hashes are compared, so the ROMs' own work space shows up
# as well.
def diff_traces(oracle, synth):
    lines = ["# Golden-trace diff: %s" % oracle.get("program", "?"), ""]
    keys = [k for k in oracle if k.endswith("_sha256")]
    mismatches = 0
    lines.append("| Region | Oracle | Synthetic | Match |")
    lines.append("|--------|--------|-----------|-------|")
    for k in keys:
        match = oracle.get(k) == synth.get(k)
        mismatches += 0 if match else 1
        lines.append("| %s | %.12s | %.12s | %s |" % (k, oracle.get(k, ""), synth.get(k, ""), "yes" if match else "NO"))
    lines.append("")
    if oracle.get("screen_text") != synth.get("screen_text"):
        mismatches += 1
        lines.append("## Screen text differs")
        o = oracle.get("screen_text", "").splitlines()
        s = synth.get("screen_text", "").splitlines()
        for i in range(max(len(o), len(s))):
            ol = o[i] if i < len(o) else ""
            sl = s[i] if i < len(s) else ""
            if ol != sl:
                lines.append("- line %d oracle:   %r" % (i + 1, ol))
                lines.append("+ line %d synthetic: %r" % (i + 1, sl))
    lines.append("")
    lines.append("Result: %s (%d mismatched regions)" % ("PASS" if mismatches == 0 else "FAIL", mismatches))
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description="Run a program under two ROM sets and diff observable state")
    ap.add_argument("--vice", default="x64")
    ap.add_argument("--oracle-rom-dir", required=True)
    ap.add_argument("--synth-rom-dir", required=True)
    ap.add_argument("--program", required=True)
    ap.add_argument("--run-seconds", type=float, default=10.0)
    ap.add_argument("--out", required=True, help="report path (.md) or prefix for .json traces")
    args = ap.parse_args()

    # Two runs, one after the other, on different ports.
    oracle = capture_trace(args.vice, args.oracle_rom_dir, args.program, args.run_seconds, 6510)
    synth = capture_trace(args.vice, args.synth_rom_dir, args.program, args.run_seconds, 6511)

    base = args.out[:-3] if args.out.endswith(".md") else args.out
    with open(base + ".oracle.json", "w") as f:
        json.dump(oracle, f, indent=2)
    with open(base + ".synth.json", "w") as f:
        json.dump(synth, f, indent=2)
    with open(base + ".md", "w") as f:
        f.write(diff_traces(oracle, synth) + "\n")
    print("wrote %s.md" % base)


if __name__ == "__main__":
    main()
