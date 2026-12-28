# tools/

Oracle-side harness. Everything here runs **outside** the repo's clean-room boundary:
it drives a local VICE install and the privately-held oracle ROMs (never committed,
see NOTICE). Nothing in `tools/` is part of the shipped ROM image.

- `vice_test.py` — `make vice-test`: boots `build/synth-*.bin` in headless x64sc
  (own Xvfb display, remote monitor on a free port, own process group killed after
  every case) and checks screen RAM / zero page. Keys go in through the
  documented buffer `$0277`/`$C6`. Uses a generated all-zero character ROM;
  no stand-in font is ever committed. Needs `apt-get install vice xvfb x11-utils xdotool`. The keyboard case types through VICE's emulated matrix with xdotool.
  Disk cases (`case_disk_*`) run the real 1541 DOS with true drive emulation
  and virtual-device traps off; point `SYNTH_DOS1541` at a 1541 ROM from a
  VICE install (never committed). Without it they print SKIP, not ok.
  Tape cases (`case_tape_*`) attach .TAP images written by `tools/tape.py`
  (the documented pulse format) with tape traps off (`+virtualdev1`), press
  the datasette keys with the monitor's `tapectrl`, and decode what VICE
  records on SAVE. `case_basic_save_load` types SAVE/LOAD/VERIFY into BASIC and
  presses the datasette keys at the prompt (pressed earlier, the motor
  interlock would run the tape on while the line is typed). `case_tape_worn`
  plays a tape fast and slow with flutter and jitter (`tape.worn`).
  `SYNTH_ORACLE_ROMS=<dir with the stock ROMs>` lets `case_tape_stock_recorded`
  have the stock ROM record a program and a data file in a second VICE for
  ours to read, and `case_basic_saved_loads_on_stock` the other way round;
  without it those cases print SKIP. `case_tape_wild_drax` fetches a
  published tape image into `build/wild/` (pinned by SHA-256, never
  committed; SKIP without network) and loads and runs it. (The RS-232 cases left with the RS-232 driver; see git history.) `case_disk_wild_game` fetches the MIT-licensed example game of an
  open-source C64 game framework the same way (pinned by commit and
  SHA-256), boots it from disk with its own fast loader and, with
  `SYNTH_ORACLE_ROMS`, compares its screen with the same game on stock. RUN/STOP + RESTORE is
  Escape + Page Up on VICE's keyboard. The M5 BASIC cases (`case_basic_break_in`,
  `_poke_peek`, `_sys_registers`, `_usr`, `_wait`, `_ti_string`) type direct-mode
  lines and pass on ours and on the stock ROMs; they compare printed numbers
  without the sign column stock puts before them.
  `SYNTH_STOCK_ROMS=<VICE data/C64>` runs the cases on the stock ROMs instead,
  to check that a case asks only for real behaviour (local oracle, never
  committed). All tape cases pass there except `case_tape_worn`
  (the stock ROM loads 0.88x..1.06x speed; that case asks for 0.85x..1.15x).
- `cbm_float.py` — reference model of the CBM float format and arithmetic
  (packed and accumulator layouts, add/sub/mul/div, compare, times/over ten,
  `fout` for printed text, `fin` for parsing). Its rules were measured on the
  stock ROM in VICE as a black box, through the documented entry points
  ($BBA2 MOVFM, $BBD4 MOVMF, $B867 FADD, $B850 FSUB, $BA28 FMULT, $BB0F FDIV,
  $BC5B FCOMP, $BC9B QINT, $BCCC INT, $BDDD FOUT, $BCF3 FIN), including the
  quirks it keeps: the multiply loses one more place for each further zero
  byte in a row of the accumulator's mantissa, the quotient has 33 or 34
  significant bits, a compare adds the rounding bit to the last byte only,
  FOUT multiplies numbers below 1 by 10^9 first. `tests/test_fp.py` holds the
  ROM's package to it in the 6502 simulator; `case_fp_package` does the same
  in VICE, and with `SYNTH_ORACLE_ROMS` also holds the stock ROM to it.
- `basic_vs_stock.py` — lines and short BASIC programs typed into VICE;
  `check` compares what our ROM prints with `tests/basic_stock.json`, which
  `record` takes from the stock ROM (`SYNTH_STOCK_ROMS`, a local black-box
  oracle; only the printed output is kept). `make vice-test` runs the check
  as `case_basic_vs_stock`. `tests/test_basic_rom.py` runs a subset in the
  6502 simulator for `make test`.
- `asm6502.py` — the house assembler. `.zp on` (used by the BASIC ROM) makes
  operands below $100 that are known where they are used (literals and
  earlier constants) zero-page; `$0000`-style four-digit literals stay
  absolute. Without it everything is absolute, as before (the KERNAL, whose
  timing loops were tuned that way). `.import "other.asm" PFX` makes another image's
  labels visible as PFX<label>; with a trailing `*` (`.import "x.asm" B_ *`)
  a name this image does not define also resolves to that image's label or
  constant. The images that import each other are assembled together until
  their labels settle. A label defined twice is an error. `.pin $ADDR, label`
  (src/basic/entries.asm) puts a stock entry point at its stock address.
  Layout: the code right after each `.org` stays there (and a run of single
  JMPs after it, a jump table); every other routine (code ending in
  rts/rti/jmp, or a table nothing falls into, together with the routines
  its branches reach) is a block the assembler may place anywhere. A pinned
  label's routine is placed at the pin when it fits (with any other pin it
  covers at its own label); otherwise a `JMP label` sits there. The rest
  fills the space between the fixed points in source order, later blocks
  fill gaps the next block does not fit, and what a region cannot hold goes
  wherever room is left. Each build says how many routines went out of source
  order and how many page crossings they pay (a taken branch to another page
  costs a cycle, so does an indexed read past a page in a table). `.timing`
  marks a file of cycle-counted code (the IEC, tape and RS-232 drivers): a
  moved routine from it with a page crossing is a WARNING. `.above $ADDR`
  keeps a file's routines above an address as far as they fit (the KERNAL's
  above $E500: programs that run a copy of the KERNAL in RAM copy it from
  there, and leave out BASIC's part of the image below). `.table` starts a
  table that may be laid out apart from the one before it. `ASM_LAYOUT=1`
  lists every moved routine and the bytes left free.
- `entry_vs_stock.py` — the BASIC ROM entry points compiled BASIC (MOSpeed)
  calls directly, probed on our ROM and on the stock ROM in VICE (local black
  box; its results are cached in `build/`, never committed). `check` compares
  A, X, Y, flags, FAC/ARG, the zero page each probe names and the screen;
  `EVS_KEEP=1` also compares ARG and $22/$23, which compiled code keeps
  values in. Runs in `make vice-test` as `case_entry_vs_stock`.
- `vice_mon.py` — minimal VICE remote-monitor socket client (Python stdlib only).
- `vice_headless.py` — launches `x64` headless with ROM-replacement flags, exposes memory reads.
- `petscii.py` — screen-RAM → text grid + hashing helpers.
- `tape.py` — the CBM tape format as pulses: .TAP writer/reader, block decoder,
  data files, and `worn()` for speed drift, flutter and jitter.
- `contract_probe.py` — **M0**: breakpoints/watches on the KERNAL jump table and zero-page
  ranges across a corpus, producing a ranked coverage report.
- `golden_trace.py` — runs one program under oracle ROMs vs synthetic ROMs, hashes
  screen grid + RAM regions, emits a diff report (the M1–M6 acceptance harness).

## M0 runbook

```sh
cp tests/corpus.tsv.example corpus.tsv   # fill in your corpus
python3 tools/contract_probe.py \
  --corpus-dir /path/to/corpus --manifest corpus.tsv \
  --rom-dir /path/to/oracle-roms \
  --vice x64 --run-seconds 30 \
  --out docs/c64/m0-coverage-report.md
```

Requires VICE 3.x with remote monitor enabled (`-remotemonitor`, default port 6510).
The settled headless-automation law (spec TBD #1): drive VICE through the remote-monitor
socket; never scrape GUI screenshots.

## Golden trace

```sh
python3 tools/golden_trace.py \
  --oracle-rom-dir /path/to/oracle-roms --synth-rom-dir build/ \
  --program /path/to/test.prg --run-seconds 10 --out build/trace
```

## Games collection run

`oltrace/` runs every program of a games collection on the stock ROMs and on ours in a VICE that
records the run, and compares them. See [oltrace/README.md](oltrace/README.md).
