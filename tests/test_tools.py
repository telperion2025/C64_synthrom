"""Pure-Python unit tests for tools/ (no VICE required). Run: python3 tests/test_tools.py"""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

import petscii
from contract_probe import JUMP_TABLE, parse_hits, probe_commands, render_report
from golden_trace import diff_traces


def test_screen_table_size():
    assert len(petscii.SCREEN_TO_CHAR) == 128


def test_screen_grid_basic():
    ram = bytearray(40 * 25)
    text = "READY."
    for i, ch in enumerate(text):
        ram[i] = ord(ch) - 0x40 if "A" <= ch <= "Z" else ord(ch)
    grid = petscii.screen_grid(bytes(ram))
    first = grid.splitlines()[0]
    assert first.startswith("READY."), first


def test_screen_hash_stable():
    ram = bytes(i % 256 for i in range(40 * 25))
    assert petscii.screen_hash(ram) == petscii.screen_hash(ram)
    assert petscii.screen_hash(ram) != petscii.screen_hash(bytes(40 * 25))


def test_jump_table_addresses():
    addrs = [a for _, a in JUMP_TABLE]
    assert len(addrs) == len(set(addrs))
    assert 0xFF81 in addrs and 0xFFE1 in addrs
    assert all(0xFF80 <= a <= 0xFFF3 for a in addrs)


def test_probe_commands_cover_table():
    cmds = probe_commands()
    for _, addr in JUMP_TABLE:
        assert "break exec $%04X" % addr in cmds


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


def test_render_report_sorted():
    results = [("a", {0xFF81: 5, 0xFFA8: 9}), ("b", {0xFF81: 1})]
    report = render_report(results)
    assert report.index("$FFA8") < report.index("$FF81")
    assert "$FFA8 | 9" in report and "$FF81 | 6" in report


def test_diff_traces_pass_and_fail():
    base = {"program": "t", "screen_sha256": "x", "full_ram_sha256": "y", "screen_text": "A\nB"}
    assert "PASS" in diff_traces(base, dict(base))
    other = dict(base, full_ram_sha256="z", screen_text="A\nC")
    out = diff_traces(base, other)
    assert "FAIL" in out and "full_ram_sha256" in out and "line 2" in out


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
