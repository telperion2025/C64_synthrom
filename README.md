# C64 Synthetic ROM

A clean-room, from-scratch reimplementation of the Commodore 64 system ROMs: **BASIC V2 + KERNAL + character generator**, built as a full behavioural clone at the machine's documented interfaces so that real, unmodified software (games, demos, disk/tape software) runs against it — with **no Commodore or Microsoft code copied**.

## Doctrine

- **Full clean-room behavioural clone** (decision D1, 2026-12-11): KERNAL jump table ($FF80–$FFF3) and zero-page map address-for-address identical; code behind them entirely ours.
- **VICE is the oracle and dev rig** (D3): the synthetic ROM drops into VICE's ROM-replacement config; behaviour is validated by golden-trace comparison (screen grid, RAM snapshots, IEC bus logs) against a privately-held real ROM never committed here.
- **Own token-compatible BASIC 2.0 dialect** (D4): identical tokens, listings and error strings; original interpreter and original CBM-float arithmetic. Not a Microsoft BASIC port.
- **Hardware-real as a nice-to-have** (D2): burnable images, no emulator-only escape hatches in the shipped artifact.
- **Vibe-coded**: AI writes the 6502; the human role is spec, review and oracle-diff acceptance.

## Status

- [x] Design spec committed (docs/c64/design-spec.md, v0.1, 2026-12-11)
- [ ] M0 — contract probe: VICE hit-count survey of what real software actually calls
- [ ] M1 — KERNAL skeleton: boots in VICE to an editable screen
- [ ] M2 — BASIC dialect. Step 1 done: the CBM floating-point package (5-byte packed numbers, the floating accumulator at $61-$66/$70, add, subtract, multiply, divide, compare, INT, number printing and parsing, CHRGET at $73) gives the same bytes and text as the stock ROM on every one of 4,800+ black-box results in VICE, quirks included. Step 2 done: a new interpreter core on top of it. Statements run from the program text through CHRGET, several to a line; numbers are floats (and % integers, 7-byte variables in the documented layout); PRINT formats through FOUT (sign column, cursor right after a number, `,` zones, `;`, TAB, SPC); strings use descriptors, temporaries and a garbage collector; relations, AND/OR/NOT, FOR/NEXT with float steps, GOSUB, IF, CONT, LIST ranges, INPUT with ?? / ?REDO FROM START / ?EXTRA IGNORED, keyword abbreviations, numeric TI and ST, the 30 error messages, and the $0300-$030B vectors plus ADRAY1/ADRAY2. 71 lines and short programs typed into VICE print exactly what the stock ROM prints (`tools/basic_vs_stock.py`). Next (step 3): ^ and the math functions (SQR, LOG, EXP, SIN, COS, TAN, ATN, RND), the string functions, arrays and DIM, READ/DATA/RESTORE, ON, GET, DEF FN, and the file statements (OPEN, CLOSE, PRINT#, INPUT#, CMD)
- [ ] M3 — IEC / disk
- [x] M4 — tape: LOAD/SAVE/VERIFY and data files (OPEN 1,1 / PRINT# / INPUT# / CLOSE) on the datasette pass 15 VICE cases (real pulses through .TAP files, tape traps off). BASIC's LOAD/SAVE/VERIFY typed at the keyboard round-trip a program; FOUND pauses about 10 s with the motor off (C= skips); the motor runs while a key is down; the read side tracks tape speed from each leader, so worn tapes load from 0.70x to 1.30x speed with flutter and jitter (stock: 0.88x to 1.06x), and tapes recorded by the stock ROM load. A published tape image (DRAX CAUGHT, a PSID64 music player) loads from BASIC and runs as on stock, also when worn; programs SAVEd here carry stock-style line links and LOAD, LIST and RUN on the stock ROMs
- [ ] M5 — long tail: RS-232 (OPEN/CHKIN/CHKOUT/GETIN/CHROUT/CLOSE, NMI-driven, 3-line and x-line handshake: DSR/CTS status bits, bytes held until CTS) passes 10 VICE cases against a TCP "modem"; RUN/STOP+RESTORE and BRK warm start, RESTORE through an autostart cartridge's NMI vector, and the CBM80 autostart signature match the stock ROM in VICE. BASIC: RUN/STOP breaks a program (BREAK IN <line>), SYS passes A/X/Y/P through 780-783, POKE/PEEK/WAIT, USR through the vector at 785/786 with the argument and result in the floating accumulator, and TI$ read and set; 6 VICE cases pass on ours and on stock. Numeric TI and full-range USR came with the floating-point BASIC (M2 step 2)
- [ ] M6 — acceptance campaign (preserved commercial game is headline target 1)
- [ ] M7 — chargen redraw (font drawn and checked in VICE; game-art review open, see docs/c64/m7)
- [ ] M8 — hardware-real burn (optional, not a gate)

## Setup

Run `make setup` once to activate the ROM-hash pre-commit hook (`hooks/pre-commit`).

## Licence

MIT for our code. See NOTICE for the clean-room provenance statement. Dumped Commodore ROM images are never committed to this repository; they are used privately as behavioural oracles only.
