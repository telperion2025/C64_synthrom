#!/usr/bin/env python3
"""M0 contract-probe survey: boot the stock ROMs (the private oracle, from a
local VICE install; never committed) and our built ROMs in the same VICE, run
the same probes on both, and print a markdown table of what each one did.

Probes observe behaviour only (memory after boot, screen and registers after
calling an entry point). No ROM bytes are read or printed beyond the
documented version byte at $FF80.

Usage: python3 tools/m0_survey.py ORACLE_DIR [> docs/c64/m0-survey.md]
       ORACLE_DIR holds kernal-901227-03.bin, basic-901226-01.bin,
       chargen-901225-01.bin (VICE's data/C64).
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vice_test as vt

JUMP_TABLE = [0xFF81 + 3 * i for i in range(39)]  # $FF81-$FFF3

# documented values after a cold boot (PRG memory map)
BOOT_VALUES = [
    ("$00 / $01 processor port", 0x0000, 2),
    ("$2B/$2C TXTTAB start of BASIC", 0x002B, 2),
    ("$37/$38 MEMSIZ top of BASIC", 0x0037, 2),
    ("$0281-$0284 MEMSTR / MEMSIZ (KERNAL)", 0x0281, 4),
    ("$0286 text colour", 0x0286, 1),
    ("$0288 HIBASE screen page", 0x0288, 1),
    ("$0289 XMAX key buffer size", 0x0289, 1),
    ("$028A RPTFLG key repeat", 0x028A, 1),
    ("$0291 MODE (SHIFT+C= lock)", 0x0291, 1),
    ("$D018 VIC memory setup", 0xD018, 1),
    ("$D020/$D021 border / background", 0xD020, 2),
    ("$D016 VIC control 2", 0xD016, 1),
    ("$DD00 CIA 2 port A", 0xDD00, 1),
    ("$FF80 KERNAL version byte", 0xFF80, 1),
]

# Internal (undocumented-in-the-jump-table) entry points that programs are
# known to call, with a probe each. Body runs at $C000; results at $C101..
PROBES = [
    ("$E544", "clear screen (CLS)",
     """
    lda #$18
    sta $0400
    sta $07E7
    jsr $E544
    lda $0400
    sta $C101
    lda $07E7
    sta $C102
    lda $D6
    sta $C103
    lda $D3
    sta $C104
""", lambda r: r[0] == 0x20 and r[1] == 0x20 and r[2] == 0 and r[3] == 0,
     "screen blank, cursor home"),
    ("$E566", "cursor home",
     """
    lda #5
    sta $D6
    lda #7
    sta $D3
    jsr $E566
    lda $D6
    sta $C101
    lda $D3
    sta $C102
""", lambda r: r[0] == 0 and r[1] == 0, "cursor at row 0, column 0"),
    ("$AB1E", "STROUT: print the zero-terminated string at A/Y",
     """
    jsr $E544
    lda #<msg
    ldy #>msg
    jsr $AB1E
    lda $0400
    sta $C101
    lda $0401
    sta $C102
    lda $0402
    sta $C103
    jmp msg_end
msg:
    .byte $48,$49,$21,0
msg_end:
""", lambda r: list(r[:3]) == [0x08, 0x09, 0x21], "\"HI!\" on screen"),
    ("$BDCD", "print the unsigned integer in A (high) / X (low)",
     """
    jsr $E544
    lda #$12
    ldx #$34
    jsr $BDCD
    ldx #0
copy:
    lda $0400,x
    sta $C101,x
    inx
    cpx #5
    bne copy
""", lambda r: list(r[:4]) == [0x34, 0x36, 0x36, 0x30], "\"4660\" on screen"),
    ("$E716", "screen editor: output the character in A",
     """
    jsr $E544
    lda #$41
    jsr $E716
    lda $0400
    sta $C101
""", lambda r: r[0] == 0x01, "\"A\" on screen"),
    ("$EA31", "standard IRQ handler (programs chain to it from $0314)",
     """
    sei
    lda #<irq
    sta $0314
    lda #>irq
    sta $0315
    lda #0
    sta $C10A
    lda $A2
    sta $C102
    cli
wait:
    lda $C10A
    cmp #30
    bcc wait
    lda $A2
    sta $C103
    lda $C10A
    sta $C101
    jmp done
irq:
    inc $C10A
    jmp $EA31
done:
""", lambda r: r[0] >= 30 and ((r[2] - r[1]) & 0xFF) >= 20,
     "own handler runs, jiffy clock still advances"),
    ("$EA81", "IRQ exit: restore Y, X, A and RTI",
     """
    sei
    lda #<irq
    sta $0314
    lda #>irq
    sta $0315
    lda #0
    sta $C10A
    lda $A2
    sta $C102
    cli
wait:
    lda $C10A
    cmp #30
    bcc wait
    lda $A2
    sta $C103
    lda $C10A
    sta $C101
    jmp done
irq:
    inc $C10A
    lda $DC0D
    jmp $EA81
done:
""", lambda r: r[0] >= 30 and r[1] == r[2],
     "own handler runs, returns cleanly, clock not advanced"),
    ("$EA7E", "IRQ tail: acknowledge CIA 1, then restore and RTI",
     """
    sei
    lda #<irq
    sta $0314
    lda #>irq
    sta $0315
    lda #0
    sta $C10A
    cli
wait:
    lda $C10A
    cmp #30
    bcc wait
    sta $C101
    jmp done
irq:
    inc $C10A
    jmp $EA7E
done:
""", lambda r: r[0] >= 30, "own handler runs and returns"),
]


# vice_test starts VICE with the paths in these three names.
def use_roms(kernal, basic, chargen):
    vt.KERNAL, vt.BASIC, vt.CHARGEN = kernal, basic, chargen


# One ROM set: read memory after boot from one machine, then run every probe
# in a new one, so that one that crashes does not spoil the rest.
def survey(label):
    res = {}
    with vt.Vice() as v:
        res["boot"] = {name: v.mem(a, a + n - 1) for name, a, n in BOOT_VALUES}
        jt = v.mem(0xFF81, 0xFFF5)
        res["jt"] = sum(1 for i in range(39) if jt[3 * i] in (0x4C, 0x6C))  # JMP $nnnn or JMP ($nnnn)
        vec = v.mem(0x0314, 0x0333)
        # the 16 vectors, low byte first
        res["vec"] = [vec[i] | vec[i + 1] << 8 for i in range(0, 32, 2)]
        hw = v.mem(0xFFFA, 0xFFFF)  # NMI, RESET, IRQ
        res["hw"] = [hw[i] | hw[i + 1] << 8 for i in range(0, 6, 2)]
    res["probes"] = {}
    for addr, what, body, ok, want in PROBES:
        try:
            with vt.Vice() as v:
                r = vt.run_stub(v, body + "\n", timeout_s=12)
            res["probes"][addr] = ("yes" if ok(r) else "no", " ".join("%02X" % b for b in r[:5]))
        # A probe that hangs or crashes is a "no", not the end of the survey.
        except Exception as e:
            res["probes"][addr] = ("no", "did not return" if "stub did not finish" in str(e) else repr(e)[:40])
        # progress, kept apart from the report on stdout
        print("%s %s %s" % (label, addr, res["probes"][addr]), file=sys.stderr)
    return res


# Run the survey on both sets and print the Markdown tables.
def main(argv):
    if not argv:
        print(__doc__)
        return 2
    o = argv[0]
    use_roms(os.path.join(o, "kernal-901227-03.bin"), os.path.join(o, "basic-901226-01.bin"),
             os.path.join(o, "chargen-901225-01.bin"))
    stock = survey("stock")
    use_roms(os.path.join(vt.BUILD, "synth-kernal.bin"), os.path.join(vt.BUILD, "synth-basic.bin"),
             os.path.join(vt.BUILD, "synth-chargen.bin"))
    synth = survey("synth")
    # Bytes as hex text.
    hx = lambda b: " ".join("%02X" % x for x in b)
    out = ["# M0 contract-probe survey", "",
           "Same probes, same VICE 3.7.1 x64sc, stock ROMs (KERNAL 901227-03, BASIC 901226-01;",
           "local oracle, not committed) vs our built ROMs. Generated by `tools/m0_survey.py`.", "",
           "## Values after cold boot", "", "| Location | Stock | Synth | Same |", "|---|---|---|---|"]
    for name, _, _ in BOOT_VALUES:
        a, b = stock["boot"][name], synth["boot"][name]
        out.append("| %s | %s | %s | %s |" % (name, hx(a), hx(b), "yes" if a == b else "**no**"))
    out += ["", "## Jump table and vectors", "",
            "- KERNAL jump table entries that are JMP/JMP(): stock %d/39, synth %d/39." % (stock["jt"], synth["jt"]),
            "- RAM vectors $0314-$0333 pointing into ROM ($A000-$BFFF or $E000-$FFFF): stock %d/16, synth %d/16." % (
                sum(1 for x in stock["vec"] if x >= 0xE000 or 0xA000 <= x < 0xC000),
                sum(1 for x in synth["vec"] if x >= 0xE000 or 0xA000 <= x < 0xC000)),
            "- Hardware vectors NMI/RESET/IRQ in ROM: stock %s, synth %s." % (
                all(x >= 0xE000 for x in stock["hw"]), all(x >= 0xE000 for x in synth["hw"])),
            "", "## Internal entry points programs call", "",
            "Called with JSR (IRQ ones by chaining from a handler installed at $0314).", "",
            "| Address | Behaviour | Pass when | Stock | Synth |", "|---|---|---|---|---|"]
    for addr, what, _, _, want in PROBES:
        s, y = stock["probes"][addr], synth["probes"][addr]
        out.append("| %s | %s | %s | %s | %s |" % (addr, what, want, s[0],
                                                   y[0] if y[0] == "yes" else "**no** (%s)" % y[1]))
    print("\n".join(out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
