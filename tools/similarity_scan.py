#!/usr/bin/env python3
"""Byte-run similarity scan: report every run of identical bytes that a
built image shares with a reference ROM (the privately held oracle dump, or
any stock image), at any offset in either.

The clean-room promise (NOTICE, spec) is that no Commodore or Microsoft code
is in our images. Long shared runs are how copied code shows up, so every
run of MIN_RUN bytes or more is reported. Runs the documented contract
forces to be identical (for example the keyboard decode tables: the matrix
wiring and PETSCII are facts) can be listed in an allowlist after a human
has looked at them; anything else fails the scan.

Usage:
  python3 tools/similarity_scan.py BUILT.bin REF.bin [REF2.bin ...]
          [--refdir DIR] [--labels LBL] [--min-run 12]
          [--allow tools/similarity_allow.txt]

Exit 0: no unexplained run. Exit 1: at least one. Output lists offsets and
lengths only, never reference bytes, so the report itself copies nothing.

Allowlist lines name a label of the built image (pass the assembler's
--labels output with --labels); a run is allowed when it lies inside that
label's span (up to the next label):
  synth-kernal.bin keytab  keyboard matrix -> PETSCII, a fixed contract table
"FIRST..LAST" covers consecutive labels.
"""

import argparse
import os
import sys

K = 8  # seed length for the index


def runs(a, b, min_run):
    """All maximal runs a[i:i+n] == b[j:j+n] with n >= min_run, reported once
    per (i - j) diagonal stretch. Seeds are K-grams of b."""
    # Index every K-byte piece of b by its contents, so that the places in b
    # that can match a[i:] are found at once instead of by trying them all.
    index = {}
    for j in range(len(b) - K + 1):
        index.setdefault(b[j:j + K], []).append(j)
    seen = set()  # (diagonal, position in a) already inside a run
    found = []
    for i in range(len(a) - K + 1):
        js = index.get(a[i:i + K])
        if not js:
            continue
        for j in js:
            d = i - j  # equal i - j: the same run, a few bytes on
            if (d, i) in seen:
                continue
            # walk back to the start of this diagonal run
            s_i, s_j = i, j
            while s_i > 0 and s_j > 0 and a[s_i - 1] == b[s_j - 1]:
                s_i -= 1
                s_j -= 1
            # ... and forward to its end, marking every byte as seen so that
            # the later seeds of this run are not reported again.
            n = 0
            while s_i + n < len(a) and s_j + n < len(b) and a[s_i + n] == b[s_j + n]:
                seen.add((d, s_i + n))
                n += 1
            if n >= min_run:
                found.append((s_i, s_j, n))
    return sorted(set(found))


def trivial(chunk):
    """Fill and padding (one or two distinct byte values) prove nothing."""
    return len(set(chunk)) <= 2


# The allowlist as (image name, label or FIRST..LAST, reason); # starts a
# comment line. A missing file is an empty list.
def load_allow(path):
    allow = []
    if path and os.path.exists(path):
        for ln in open(path):
            ln = ln.strip()
            if not ln or ln.startswith("#"):
                continue
            name, label, *reason = ln.split()
            allow.append((name, label, " ".join(reason)))
    return allow


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("built")
    ap.add_argument("refs", nargs="*")
    ap.add_argument("--refdir", help="scan against every *.bin / *.rom in this directory")
    ap.add_argument("--min-run", type=int, default=12)
    ap.add_argument("--base", type=lambda s: int(s, 16), default=None,
                    help="load address of BUILT for the report (default: guess from name)")
    ap.add_argument("--labels", help="label file from asm6502.py --labels")
    ap.add_argument("--allow", default=os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                                    "similarity_allow.txt"))
    args = ap.parse_args(argv)
    refs = list(args.refs)
    if args.refdir:
        if os.path.isdir(args.refdir):
            refs += sorted(os.path.join(args.refdir, f) for f in os.listdir(args.refdir)
                           if f.lower().endswith((".bin", ".rom")))
    if not refs:
        print("similarity: no reference ROMs given (put them in roms-oracle/ or set ORACLE=dir)")
        return 2  # 2: nothing was checked, which is not a pass
    args.refs = refs
    a = open(args.built, "rb").read()
    name = os.path.basename(args.built)
    base = args.base
    # The usual load address, for showing CPU addresses instead of offsets.
    if base is None:
        base = 0xE000 if "kernal" in name else 0xA000 if "basic" in name else \
            0xD000 if "char" in name else 0
    spans = {}
    # Each label spans from its own address up to the next label's.
    if args.labels:
        lb = sorted((int(l.split()[0], 16), l.split()[1]) for l in open(args.labels) if l.strip())
        for k, (addr, label) in enumerate(lb):
            end = lb[k + 1][0] if k + 1 < len(lb) else 0x10000
            spans[label] = (addr, end)
    allow = []
    for nm, label, reason in load_allow(args.allow):
        first, _, last = label.partition("..")
        last = last or first  # a single label is a range of one
        # a label that no longer exists allows nothing
        if nm == name and first in spans and last in spans:
            allow.append((nm, spans[first][0], spans[last][1], reason))
    bad = 0  # runs that nothing explains
    for ref in args.refs:
        b = open(ref, "rb").read()
        for i, j, n in runs(a, b, args.min_run):
            addr = base + i
            if trivial(a[i:i + n]):
                continue
            why = next((r for nm, st, end, r in allow  # the run has to lie wholly inside
                        if st <= addr and addr + n <= end), None)
            tag = "allowed (%s)" % why if why else "UNEXPLAINED"
            if not why:
                bad += 1
            print("%s $%04X +%d  = %s offset $%04X   %s" % (name, addr, n,
                                                          os.path.basename(ref), j, tag))
    print("%s: %d unexplained run(s) of >= %d bytes against %d reference(s)"
          % (name, bad, args.min_run, len(args.refs)))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
