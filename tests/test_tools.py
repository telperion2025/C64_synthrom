"""Pure-Python unit tests for tools/ (no VICE required). Run: python3 tests/test_tools.py"""

import os
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

import petscii
from contract_probe import JUMP_TABLE, parse_hits, probe_commands, render_report
from golden_trace import diff_traces


# One character for each screen code.
def test_screen_table_size():
    assert len(petscii.SCREEN_TO_CHAR) == 128


# Screen codes for READY. come out as text.
def test_screen_grid_basic():
    ram = bytearray(40 * 25)
    text = "READY."  # letters are 1-26 as screen codes
    for i, ch in enumerate(text):
        ram[i] = ord(ch) - 0x40 if "A" <= ch <= "Z" else ord(ch)
    grid = petscii.screen_grid(bytes(ram))
    first = grid.splitlines()[0]
    assert first.startswith("READY."), first


# The same screen has the same hash, another one does not.
def test_screen_hash_stable():
    ram = bytes(i % 256 for i in range(40 * 25))
    assert petscii.screen_hash(ram) == petscii.screen_hash(ram)
    assert petscii.screen_hash(ram) != petscii.screen_hash(bytes(40 * 25))


# The table has no address twice and none outside the jump table.
def test_jump_table_addresses():
    addrs = [a for _, a in JUMP_TABLE]
    assert len(addrs) == len(set(addrs))
    assert 0xFF81 in addrs and 0xFFE1 in addrs
    assert all(0xFF80 <= a <= 0xFFF3 for a in addrs)


# Every entry gets its breakpoint.
def test_probe_commands_cover_table():
    cmds = probe_commands()
    for _, addr in JUMP_TABLE:
        assert "break exec $%04X" % addr in cmds


# Read a listing like the one VICE prints.
def test_parse_hits_fixture():
    listing = (
        "breakpoints:\n"
        "  #1  exec $FF81            (enabled, hit count = 12)\n"
        "  #2  exec $FFA8            (enabled, hit count = 3)\n"
        "watchpoints:\n"
        "  #3  store $0090-$00A3     (enabled, hit count = 40)\n"
    )
    hits = parse_hits(listing)
    assert hits[0xFF81] == 12
    assert hits[0xFFA8] == 3
    assert hits[0x0090] == 40


# Hits are added up over the programs, and the most used address comes first.
def test_render_report_sorted():
    results = [("a", {0xFF81: 5, 0xFFA8: 9}), ("b", {0xFF81: 1})]
    report = render_report(results)
    assert report.index("$FFA8") < report.index("$FF81")
    assert "$FFA8 | 9" in report and "$FF81 | 6" in report


# Two equal traces pass; a changed hash and a changed screen line are both
# named.
def test_diff_traces_pass_and_fail():
    base = {"program": "t", "screen_sha256": "x", "full_ram_sha256": "y", "screen_text": "A\nB"}
    assert "PASS" in diff_traces(base, dict(base))
    other = dict(base, full_ram_sha256="z", screen_text="A\nC")
    out = diff_traces(base, other)
    assert "FAIL" in out and "full_ram_sha256" in out and "line 2" in out


def _asm(files, main="main.asm", env=None):
    """Assemble files {name: text} with tools/asm6502.py; (image, stderr)."""
    import subprocess
    import tempfile
    d = tempfile.mkdtemp()
    for name, text in files.items():
        with open(os.path.join(d, name), "w") as f:
            f.write(text)
    r = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "asm6502.py"),
                        os.path.join(d, main), "-o", os.path.join(d, "out.bin")],
                       capture_output=True, text=True, env=dict(os.environ, **(env or {})))
    assert r.returncode == 0, r.stderr
    return open(os.path.join(d, "out.bin"), "rb").read(), r.stderr


# a big routine that does not fit before the pin at $1102, a small timed one
# that the layout moves into the gap (its branch then crosses into $1100)
LAYOUT_SRC = {
    "main.asm": ".org $10F8\n    jmp big\nbig:\n" + "    nop\n" * 200 + "    rts\n"
                '.include "t.asm"\n.pin $1102, pinned\npinned: rts\n',
    "t.asm": ".timing\nwait: ldx #5\nwl: dex\n    bne wl\n    rts\n",
}


# The timed routine lies in the gap before the pin, and BIG after it.
def test_asm_layout_fills_gap_before_pin():
    img, _ = _asm(LAYOUT_SRC)
    at = lambda a: img[a - 0x10F8]
    assert bytes(img[3:9]) == bytes([0xA2, 5, 0xCA, 0xD0, 0xFD, 0x60]), img[:16].hex()
    assert at(0x1102) == 0x60 and at(0x1103) == 0xEA, img[8:16].hex()


# The report warns of the page crossing only when the file is marked .timing.
def test_asm_warns_timed_routine_page_crossing():
    _, err = _asm(LAYOUT_SRC)
    assert "WARNING" in err and "wait" in err and "bne at $10FE to $10FD" in err, err
    _, err = _asm(dict(LAYOUT_SRC, **{"t.asm": LAYOUT_SRC["t.asm"].replace(".timing\n", "")}))
    assert "WARNING" not in err and "1 page crossings" in err, err


# Without .above the file k.asm comes first, as in the source; with it, it is
# put behind the pin.
def test_asm_above_keeps_a_file_high():
    src = {"main.asm": ".org $1000\n    jmp a\n.include \"k.asm\"\n"
                       "a:\n" + "    nop\n" * 9 + "    rts\n.pin $1010, p\np: rts\n",
           "k.asm": "k:\n" + "    dex\n" * 9 + "    rts\n"}
    low, _ = _asm(src)
    assert low[3] == 0xCA, low[:32].hex()
    high, _ = _asm(dict(src, **{"k.asm": ".above $1010\n" + src["k.asm"]}))
    assert high[3] == 0xEA and high[0x11] == 0xCA, high[:32].hex()


# Run every function here whose name starts with test_, in the order of the
# names, and count the failures. The exit code is 1 when one failed, which
# stops make.
def main():
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    failed = 0
    for t in tests:
        try:
            t()
            print("ok   %s" % t.__name__)
        except AssertionError as e:
            failed += 1
            print("FAIL %s: %s" % (t.__name__, e))
    print("%d/%d passed" % (len(tests) - failed, len(tests)))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
