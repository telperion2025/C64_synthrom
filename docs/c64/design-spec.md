# Commodore 64 Synthetic ROM — Design Specification v0.1

**Project:** Commodore 64 Synthetic ROM (Commodore Emulation project)
**Status:** v0.2, 2026-12-11. Spec before code. (House context referenced below: the 2026-11-28 ROM/disk-image policy, and the Mac SE synthetic ROM / trs80gp golden-trace precedents this project follows.)
**Confidence marks:** [C] confirmed (documented/verified), [S] settled from source/oracle, [TBD] open item.

---

## 1. Purpose and goal

A **clean-room synthetic ROM for the Commodore 64**: a from-scratch 6502 reimplementation of the C64 system ROMs (BASIC V2 region + KERNAL + character generator) that is a **full behavioural clone at the machine's interfaces**, so that real, unmodified commercial software — games, demos, disk and tape software — runs against it, with **no Commodore or Microsoft code copied**.

Decisions fixed at spec time (2026-12-11):

| # | Decision | Choice |
|---|----------|--------|
| D1 | Goal posture | **Full clean-room behavioural clone** — real games/demos run unmodified |
| D2 | Hardware-real constraint | **Nice-to-have**, not a hard gate: the image should in theory be burnable (2364/27C256 + adapter) and usable by real 64/64C silicon, but emulator fidelity is the acceptance surface |
| D3 | Development rig / oracle | **VICE** as the oracle and dev host (same posture as Mini vMac in the Mac SE synthetic ROM project); a from-scratch Python C64 emulator is *not* a prerequisite |
| D4 | BASIC posture | **Own from-scratch, token-compatible BASIC 2.0 dialect** — Microsoft BASIC V2 is Microsoft-licensed Commodore code, so the synthetic BASIC is written from scratch but speaks the identical dialect: same tokens, same listing format, same syntax, same error strings |

### 1.1 Why

- The house ROM/disk-image policy (2026-11-28) permits in-repo ROM images for development, but a **publishable, fully-clean synthetic ROM removes all provenance questions permanently** — the same motivation as the Mac SE synthetic ROM and SYNTON projects.
- The C64 itself is "done to death" as an emulation target (2026-12-05), so the *from-scratch* effort here is spent on the **system software**, not yet another C64 emulator — hence VICE as the rig (D3). The fresh, publishable artifact is the ROM.
- GEOS note: C64 GEOS is proprietary and cannot be a publishable target; a GEOS 2.0 disk image may be used **privately as an oracle test only**. (pcgeos on GitHub is the x86 PC/GEOS, not C64 GEOS.) Note GEOS replaces much of the KERNAL with its own turbo once booted, so it is a weaker KERNAL-contract test than a stock-KERNAL program. Publishable headline targets are preserved commercial disk/tape software.

### 1.2 Legal posture

- Clean-room reimplementation of ROM behaviour is legal (17 USC 102(b); *Sega v. Accolade*, *Sony v. Connectix* precedent from the Mac SE project).
- **Strict discipline (Mac SE rule adapted):** the synthetic ROM is written from (a) the *Commodore 64 Programmer's Reference Guide* and other period documentation, (b) published interface specifications (jump tables, zero-page maps, memory map), and (c) observed behaviour against VICE and a privately-held dumped ROM used only as a behavioural oracle. **No code is transcribed from the dumped ROM or from published disassembly listings**; annotated listings may be consulted to *locate* behaviours but every instruction is written fresh from behavioural intent.
- The synthetic BASIC is **not** a Microsoft BASIC port; it is an original interpreter emitting and consuming Microsoft-compatible tokens and messages.
- The character generator font is redrawn from scratch (bitmap glyphs as data, judged by eye against screen output), since the stock chargen is also Commodore's.
- Result: a ROM image with zero Commodore/Microsoft provenance, fully publishable under a permissive licence (MIT for our code).

---

## 2. Target machine and ROM footprint

The standard C64, 1982: MOS 6510 @ ~1 MHz (PAL), 64K RAM, VIC-II 6569 (PAL), SID 6581/8580, two CIA 6526, 6510 on-chip I/O port, IEC serial bus, datasette port, RS232/user port. [C]

The synthetic ROM occupies the same three image regions as the real machine [C]:

| Region | Address (CPU view) | Size | Real image | Synthetic deliverable |
|--------|--------------------|------|-----------|----------------------|
| BASIC ROM | $A000–$BFFF | 8K | BASIC V2 interpreter | Our own token-compatible BASIC 2.0 dialect |
| CHAR ROM | $D000–$DFFF (visible under I/O) | 4K | Character generator (2×2K character sets) | Redrawn clean-room font, same layout/involution (uppercase/graphics + lowercase sets, bit-9 flipped-char rule) |
| KERNAL ROM | $E000–$FFFF | 8K | KERNAL + jump table + vectors | Our clean-room KERNAL, identical jump table at $FF80–$FFF3, identical 6502 vectors |

Total image: 20K, delivered as three `.bin` files plus a combined build for burner use. Hardware-real nicety (D2): burnable as two 8K (2364-emulating 27C256 + adapter) parts for BASIC/KERNAL and a 4K-equivalent for chargen; the image must contain **no emulator-only escape hatches** (no host-call trap stubs in the shipped artifact — hybrid host dispatch is a development stage only, as decided for the Mac SE ROM).

---

## 3. Contract surface (what the clone must reproduce exactly)

These are the interfaces software actually touches; they are the **fixed contract** and pin the acceptance tests.

### 3.1 KERNAL jump table ($FF81–$FFF3) [C — from the PRG]

All 39 documented entries at their canonical addresses, identical ABIs: argument conventions, register results, carry/error conventions, STATUS/ST kernel variable semantics. Notables: SETLFS/SETNAM/SETMSG/OPEN/CLOSE/CHKIN/CHKOUT/CLRCHN/CHRIN/GETIN (I/O), LOAD/SAVE/VERIFY, READST, PLOT/SCNKEY, SCREEN (returns X=40, Y=25), SETTIM/RDTIM/UDTIM (the IRQ-driven jiffy clock at $A0–$A2 — the KERNAL does not use the CIA TOD), STOP (RUN/STOP check), IOBASE (returns $DC00, CIA1). NMI/IRQ are **not** jump-table entries; they are the hardware vectors at $FFFA–$FFFF.

- Address-for-address identical; code behind them is ours. **[C]**
- **$FF80 is the KERNAL version byte**, which some software reads; choose and pin a value. [TBD value, M1]
- Beyond the table: the **undocumented-but-load-bearing conventions** real software uses — RESTOR/CBINV vector indirection, the indirect vectors at $0314–$0333, CINT cold/warm entries. **[S]**

### 3.1a Pinned internal entry points [S — from the M0 survey]

The jump table alone is not the contract: much real software JSRs/JMPs straight into internal ROM addresses (e.g. the IRQ chain, clear-screen, string/number print helpers), and wedges patch the CHRGET routine copied to $0073. The M0 hit-count survey therefore instruments **every JSR/JMP target in $A000–$FFFF**, not only jump-table hits, and the top-N internal entry points become a second pinned tier with identical ABI.

### 3.2 Zero-page and system-variable allocation [C]

- BASIC pointers (TXTTAB $2B/2C, VARTAB $2D/2E, ARYTAB $2F/30, STREND $31/32, FRETOP $33/34, MEMSIZ $37/38, CURLIN $39/3A, etc.), KERNAL I/O areas (FNLEN $B7, LA $B8, SA $B9, FA $BA, FNADR $BB/$BC, STATUS $90...), PNTR $D3, NDX $C6 ($C5 = LSTX, $C0 = tape motor interlock), screen editor line ($0200 buffer), tape buffer **$033C**, and **$01 = 6510 port DDR/value law** (CASS WRT/MOTOR, CHRIN/CHROUT banking).
- The **BASIC vectors at $0300–$030B** (IERROR, IMAIN, ICRNCH, IQPLOP, IGONE, IEVAL) are load-bearing for software that hooks BASIC. **[C]**
- Every address that software PEEKs, POKEs, or expects is at the canonical location. **[C]** Note: BASIC owns most of $00–$8F and programs poke those addresses; only a few bytes ($02, $FB–$FE) are conventionally free, and those belong to user programs — there is no "free scratch below $80".

### 3.3 Screen editor and keyboard [C]

Full-screen editor behaviour: 40×25, logical line linking ($D9 screen line-link table), INSERT count $D8, quote mode $D4, RVS, colour RAM conventions ($0286 = COLOR, $0288 = HIBASE), INST/DEL/HOME/CLR/CRSR, STOP key, SHIFT+C= charset switch, SCNKEY scan matrix, key repeat law ($028A–$028C counters), RESTORE, RUN/STOP+RESTORE recovery. Messages: the boot banner and READY./BREAK flow. **[TBD]** the boot banner: byte-identical text keeps full clone fidelity but embeds a Commodore trademark; candidate resolutions: (a) ship the identical string (behavioural clone; the ROM already clones everything else), (b) a synthetic variant with a build-time switch. Decide at M2. The startup colours differ from stock on purpose: blue text on white with a cyan border, as on the VIC-20 (Andrew, 2026-12-27).

### 3.4 BASIC 2.0 dialect (own implementation) [C on the dialect]

- Identical token set: the 76 tokens ($80 END ... $CB GO) plus π at $FF, abbreviations (? = PRINT), LIST/token-listing byte format, SYS, USR, POKE/PEEK/WAIT, floating-point format (5-byte CBM float, same exponent bias), integer % variables, RND law (seed conventions incl. RND(0) clock-derived), string descriptors, INPUT/GET/GET#, PRINT PETSCII conventions (BASIC V2 has **no** PRINT AT), error messages byte-identical (?SYNTAX ERROR, ?UNDEF'D STATEMENT ERROR, with READY./BREAK flow), error-vector hooks, LOAD/SAVE/VERIFY revectoring.
- SYS and USR jump contract preserved. **[C]**
- Implementation entirely ours: no Microsoft code. The dialect is judged by the acceptance corpus (§6).

### 3.5 IEC serial bus and 1541 expectations [C]

TALK/LISTEN/UNLSN/UNTLK/CIOUT/ACPTR with correct timing handshake (ATN, CLK, DATA lines); SETLFS device-number conventions; device 8 LOAD of PRG/D64 images; TALK/LISTEN secondary-address laws; LOAD,"$",8 directory-listing behaviour; JiffyDOS **not** required (third-party ROM replacement, out of scope — [TBD] note as future fork point).

### 3.6 Datasette (tape) [C]

Tape bit law: short/long pulse families, 192-byte header + filename + start/end addresses, tape buffer $033C contents written by SAVE, motor control via $01, cassette write/read line, tape-sense line, TEND/C1 handshakes. Tape fastloaders bypass the ROM entirely (their own code) and so need nothing from us — that is a *hardware* behaviour, out of ROM scope. **[S]**

### 3.7 RS-232 / user port [TBD]

OPEN 2,2 + CHKIN/CHKOUT UART-in-CIA2 software serial, buffers, baud table. Low priority: almost no commercial software depends on it. Target M5, likely the last thing done.

### 3.8 Character generator [C]

4K image: 2K uppercase/graphics set + 2K lowercase set, 8×8 glyphs. Reverse video is **not** a VIC bit-9 law: each 2K set stores 128 normal plus 128 pre-inverted glyphs, so the redrawn font must include the inverted set. The 64 graphics glyphs span screen codes **$40–$7F** and must be **visually equivalent** (heart, club, cross, crosshatch, arrows, lines) since screen software draws pictures with them.

### 3.9 Timing (the hard part of "behavioural clone")

Two regimes:

1. **Interface-timing-correct** (required): IEC handshake timing, tape pulse timing, CIA timer behaviour, UDTIM (jiffy clock) — anything the *software* can observe through documented channels. **[C]**
2. **Raster-cycle-identical** (aspirational, [TBD]): demos that time against exact KERNAL ROM routine cycle counts. Doctrine: **we do not chase cycle-exactness of internal ROM code**; acceptance targets are chosen among software that observes the ROM only through its documented interfaces. If a beloved acceptance target later proves to count cycles within a ROM routine, that routine gets cycle-tuned as a specific, testable fix — not as a blanket mandate (Mac SE ROM stance: cycle-faithful *where proven necessary*).

---

## 4. Clean-room method and oracle rig

### 4.1 VICE as oracle (D3)

- VICE runs the synthetic ROM image via its ROM-replacement config (replace basic, kernal, chargen images — supported without patching; a pure drop-in, *simpler than the Mac SE/Mini vMac trap-stub surgery*). **Disable VICE's virtual device traps and use true drive emulation**: the traps patch or recognise stock KERNAL code, so with a custom KERNAL they misbehave or hide bugs. This settles part of TBD #1.
- **Oracle method:** the real dumped ROM (privately held, per the 2026-11-28 policy) runs the same test program in the same VICE build; comparison is by **observable behaviour** — screen text (PETSCII grid), memory diffs (RAM snapshot after test), IEC bus traces, drive image contents after SAVE — never by internal state or by instruction streams.
- **Golden trace harness (trs80gp/TRS-80 precedent):** scripted programs run under both ROMs headless, outputs hashed (screen grid, ZP/RAM map, bus log) and diffed; mismatches = bug ledger entries. [S] VICE headless automation: remote-monitor socket harness (`tools/vice_mon.py`, `tools/vice_headless.py`), settled at M0 tooling.

### 4.2 Provenance discipline

- Source corpus: C64 Programmer's Reference Guide, the PRG's published jump-table/zero-page appendices, period magazine documentation, published behavioural lore (e.g. tape format descriptions), VICE source (GPL — *read for behaviour, write nothing copied*; same one-way reading posture as xtrs/trs80gp in the TRS-80 project).
- Never committed: dumped ROM bytes, disassembly-derived source text. The oracle ROM stays local-only. **Mechanical guard (similarity scan planned, not yet built; the hash hook is active):** a local-only CI step will scan each built image for long matching byte runs against the oracle ROM once the dump is available locally (defensible threshold, recorded in NOTICE), and a pre-commit hook rejects files matching known Commodore ROM hashes — turning "we promise" into "we check". Annotated listings may be consulted to *locate* behaviours only; no instruction is written from them.
- Build: ROM assembled with **vasm 6502** (or a house Python 6502 assembler if we want the from-scratch purist route — [TBD] vasm default, revisit only if provenance tooling needs it).
- Implementation mode: **vibe-coded** (per Mac SE ROM doctrine): the AI writes the 6502; the human role is spec, review, and oracle-diff acceptance. Fits the coding-fleet round loop.

---

## 5. Architecture and repo plan

- Layout: src/kernal/*.asm, src/basic/*.asm, src/chargen/*.asm (font data), build/ (images + md5s), tools/ (oracle harness, golden-trace differ, contract-probe generator), tests/ (acceptance corpus scripts), docs/c64/design-spec.md (this document), NOTICE (provenance and clean-room statement).
- Internals are free (our own structure below the pinned surface): modular KERNAL (editor, keyboard, IEC, tape, RS232, time, IRQ/NMI front ends), BASIC interpreter written as tokenizer/parser/evaluator/FP-package modules. **One hard rule: no external references across the $BFFF/$E000 boundaries except through the pinned contract surface** — the two 8K halves link only via jump table entries and documented vectors, so the pieces are independently buildable. [S] *Amended at M2 step 3 (2026-12-16):* BASIC's full feature set does not fit in 8K with our code density, so BASIC's overflow is placed in free KERNAL space (as the stock ROM also does). The two images now link against each other's labels (`.import ... *` in tools/asm6502.py) and must be built from the same tree; the RS-232 driver was dropped to make the room.
- Floating point: implement CBM float format from scratch (the hardest single component; a Python reference model of the FP package lives in tools/ as the test oracle for corner cases — [TBD] whether the ROM's FP can be validated exhaustively against VICE's).

### Milestones

| Phase | Deliverable | Acceptance |
|-------|-------------|-----------|
| **M0 — Contract probe** | Tools + survey: run a corpus of 50+ preserved games/demos under VICE with real ROM, instrument **every JSR/JMP target in $A000–$FFFF** plus ZP-address hits → ranked coverage list of what software actually calls (jump table + internal entry points) | Hit-count report committed; spec TBDs reduced |
| **M1 — KERNAL skeleton** | Cold boot: RAM count, screen init, editor, SCNKEY, IRQ front end, boot banner, READY.-equivalent idle | Synthetic KERNAL boots in VICE to editable screen; keyboard typing works; real ROM not required in slot |
| **M2 — BASIC dialect** | Tokenizer, parser, evaluator, CBM FP, string/descriptor heap management, all 71 keywords, error strings | PRINT round trip; smoke tests; token-listing round trip (LIST byte-exact); FP torture corpus vs VICE output |
| **M3 — IEC / disk** | TALK/LISTEN/CIOUT/ACPTR, OPEN/CLOSE/CHKIN/CHKOUT on device 8, LOAD/SAVE/VERIFY, directory | Load a real .PRG from D64 via VICE's 1541 emulation; SAVE and reload byte-identical; directory listing formats identically |
| **M4 — Tape** | Datasette save/load, header law, motor control | CSAVE→CLOAD round trip in VICE; preserved .TAP programs load |
| **M5 — Long tail** | RS232, jiffy clock (TI), STOP/RESTORE edge cases, undirected vectors, SYS/USR | Corpus green |
| **M6 — Acceptance campaign** | Full corpus: preserved games (disk + tape), demos chosen for interface-only timing (per §3.9), our own BASIC torture suite, plus a private GEOS 2.0 boot as an oracle-only check | Each corpus item byte/pixel-compared vs real-ROM run; ≥95% visual-identical, failures triaged |
| **M7 — Chargen redraw + polish** | Clean-room font passes the visual-equivalence panel (games' PETSCII art renders recognisably) | Screenshot pairs committed |
| **M8 — Hardware-real (optional)** | 27C256/2364-adapter images; for a 64C target the natural burn format is a single 16K 23128 holding BASIC+KERNAL together | Burn and boot on real 64C [TBD: not a project gate] |

### Acceptance headline targets

1. **A preserved commercial game loads and plays** from disk, unmodified (the publishable headline target).
2. **A preserved tape-era program** CLOADs and runs.
3. **BASIC listings from magazines** type in, LIST byte-identically, run identically.
4. **A GEOS 2.0 disk image boots** (privately held, proprietary — oracle test only, not a publishable claim).
5. All comparisons vs the same software on the real ROM in the same VICE build.

---

## 6. Known risks and open TBD ledger

| # | Item | Status |
|---|------|--------|
| 1 | VICE headless automation law | [S] settled with M0 tooling: drive headless `x64` through the remote-monitor socket (`-remotemonitor`) with ROM-replacement flags; harness in `tools/` |
| 2 | Boot banner trademark posture (identical banner vs synthetic variant) | TBD, M2 (consistent with §3.3) |
| 3 | $01 port edge cases (CASS WR/MOTOR bit law under all editor states) | [S] to probe M1 |
| 4 | FP exhaustiveness (RND law, transcendental table behaviour) | [S] reference layer in tools/ (cbm_float.py, cbm_fp_funcs.py). RND law settled at M0: seed times 11879546 plus 3.927677739E-8, mantissa bytes reversed, exponent byte below them, renormalized from $80; RND(-x) and the power-on seed give the stock sequences exactly (a BASIC test suite in the M0 corpus checks it) |
| 5 | Cycle-identical demand: does any chosen acceptance demo count cycles in ROM? | [S] M0 corpus (docs/c64/m0-corpus-report.md): no program in 61 calls ROM code for timing; the raster demos chain the IRQ through $EA31/$EA81 only. Boot and load times differ from stock, so animated screens are compared by eye |
| 6 | CBM float/integer edge errors (?OVERFLOW, string-GC) message byte-order | [C] from PRG |
| 7 | JiffyDOS-family speeders — out of scope, possible future fork | noted |
| 8 | RS232 priority (§3.7) | M5 driver built and tested; dropped at M2 step 3 for space and back after the size passes |
| 9 | Real 64C burn (M8) — untested 40-year-old hardware | optional |
| 10 | Whether the CBM float package should also be exposed as a documented-but-hidden entry surface for our own tools | design freedom, no contract impact |

---

## 7. House-convention checklist

- Spec before code: this document, committed first — [C]
- [C]/[S]/[TBD] confidence marks throughout — [C]
- Oracle-based acceptance, golden-trace harness (TRS-80/trs80gp pattern) — [C]
- ROM/disk images: synthetic image committed in-repo; dumped oracle ROM **never** committed (policy exception documented in NOTICE, sharper than the 2026-11-28 general policy because this repo's *product* is its cleanliness) — [C]
- Vibe-coded implementation, human spec/review/acceptance (Mac SE doctrine) — [C]
- Publishable end state: MIT-licensed, zero Commodore/Microsoft provenance — [C]

*v0.2, revised 2026-12-11 after contract review (39-entry table, pinned internal entry points, ZP/vector corrections, GEOS repositioned, VICE trap guidance). Next artifact: M0 contract-probe tooling.*
