# OneLoad64: a whole games collection on our ROMs

Run on 2026-12-25/26 with the OneLoad64 Games Collection v5 and VICE 3.9 (x64sc). Every program ran
twice with the same input at the same frames: once on the stock ROMs (901227-03 and 901226-01) and
once on ours. Tools: [`tools/oltrace`](../../tools/oltrace/README.md). No game, stock ROM image or
result is in the repository.

## Result

| What | In the collection | Run | Result on our ROMs |
|---|---|---|---|
@@TABLE@@

"Same" means that from the third picture on (1,800 frames, seven pictures) our run looks like the stock
run and ran the same code. "Plays, other course" means that the game runs, but one press of the
button, or one random number, fell on another frame, so that the two runs show other moments. These
were looked at as pairs of pictures.

@@BEFORE@@

Both sides used our character set, so that the comparison was about the KERNAL and BASIC. **Our font
was therefore not compared with the stock one here** (that is M7).

## What was wrong

The games found much that our own tests had not. By kind:

- **Entry points.** Games call many addresses inside the stock ROMs that no manual lists. Those a
  program can use without depending on stock's own code around it are now fixed in place in the
  sources (`.pin` and `.org`), with those the tape and disk loaders use.
- **Values left behind.** Programs count on what stock leaves in zero page and in the vectors:
  `$F5/$F6` on the key table, `$50` at 0, `$FF` a space after the start-up banner, `$A8`-`$AA` after a
  tape load, the saved IRQ vector at `$029F`, the USR vector at `$B248`. `$02` and `$FB`-`$FE` are never written by the ROM.
- **The STOP vector.** Stock calls it for each byte of a tape and serial LOAD, with known registers.
  Many tapes and disks start or run their own loader through it.
- **The serial bus.** Our ROM sent bytes to the drive at about half the stock speed, and a copy
  protection that reads two different sectors by the disk's turning noticed (Puzzle Panic). OPEN and
  CLOSE on the drive (`$F3D5`, `$F642`) are where stock has them, and the status after a read timeout
  is `$42`. Stock waits 1 ms before each command byte, and LISTEN for OPEN and CLOSE keeps Y: some
  loaders count on either (Bazooka Bill, Gordian Tomb). A drive that has no use for a command
  acknowledges it for some 60 us only; our ROM looked less often than that, and missed it now and then
  (Bazooka Bill again, Stealth). An interrupt in the 1 ms reached one byte further down the stack than on
  stock, into a loader that sits there (Shamus Case II).
- **BASIC around a loader.** READY. is printed before the program is relinked; the KERNAL's messages
  go on at READY. and off at RUN, not in LOAD; RUN with a line number resets DATA; a SHIFT + space
  typed in a line is dropped; CLR, and LOAD in a program, reset DATA (a plain bug of ours).
- **What LOAD, SAVE and OPEN leave.** The secondary address is `$60` after a LOAD and `$61` after a
  SAVE, and X survives OPEN on the drive: some loaders load their next file on the strength of that.
- **Compiled BASIC.** A compiler's runtime (Bouncing Ball) keeps its own data in `$07`-`$11` and
  `$16`-`$21`, where our `^`, LOG, SIN and SQR had their temporaries. They now use the places stock
  uses. `$BC1D`, `$AF7B` (TI) and `$A9E9` (TI$) are new entry points.
- **LOAD typed or in a program.** Stock tells the two apart by the text pointer, not by the current
  line; a loader that starts itself from a typed LOAD (Aquanaut) counts on that.
- **A LOAD over the stack.** The file of J-Bird holds return addresses that lead to `$E9E2` and `$A7A8`;
  they are now a plain return and "next statement", as they work out on stock.
- **Tape loaders.** They load over `$02A7`-`$0313` and beyond, over the vectors, and over the
  variables that our tape code kept in page 2. Those moved to the addresses stock uses.
- **Single bytes in the ROM.** Programs read `$E000` (we have the stock value `$85` there now), jump to
  `$F6E6` to switch STOP off, or set the warm start vector to `$A47B` for a quiet return.
- **Interrupt timing.** The key scan and CHROUT are as short and as interruptible as stock's.
- **Plain bugs**: LOAD, SAVE and VERIFY without a name passed a name one or two characters long; the
  end-of-file pulse on the serial bus was missed when the screen was on; the text screen did not
  follow HIBASE; a repeated key; SHIFT + RUN/STOP.

## The original tapes and disks

The single-file games are repacked, so they do not test LOAD. The collection also has the original
media: 1,794 tapes and 309 disks. I ran 328 of them with true drive emulation and no traps: 50 tapes,
chosen so that each kind of loader is there, and 278 disks, which is all but further sides and
duplicates.

I also read the first two files of all 1,794 tapes to see what their loaders use:

| | Tapes |
|---|---|
| load over the IRQ vector `$0314` | 503 |
| STOP vector `$0328` in those files: `$F6EA` / `$02ED` / `$F6ED` / `$E68E` | 271 / 72 / 56 / 37 |
| load over the error vector `$0300`, leaving it at `$E38B` | 833 |
| error vector at `$E300` or `$E302`, to come back quietly from a LOAD ERROR of their own making | 10 |

These do not work as on stock:

| Original | Why |
|---|---|
| Mr. Do!, Zorro | The file loads over `$0314` and its checksum counts on the interrupt vector being put back before the check, which stock does over the memory. We check the bytes from the tape, so LOAD ends in an error. These are the only two such tapes of 1,794 |
| Henry's House | reads a return address that stock left below the stack pointer |
| Super Tact | holds a snapshot of the stock interpreter's stack and returns into it |
| Spider | loads and shows its intro; its BASIC extension is a patched copy of the stock BASIC ROM |
| Rainbow Walker, Necromancer, Galaga v1.05 | decode themselves with, or take a memory setting from, bytes of the stock ROMs |
| Bomb Mania, Pro Boxing | compiled BASIC, see below |
| Eye of Horus | chance: its loader leaves the interrupt vector half written for a moment. Started a little later, it crashed on stock in 2 of 3 tries and on ours in 1 of 3 |
| Krystals of Zong, Fast Break, Minit Man | stock itself showed only an empty screen here, so nothing to compare |
| Mission on Thunderhead, Andy Capp | the reverse: garbled or stuck on stock in this rig, plays on ours |

## What cannot match

These depend on the stock code itself, not on a documented entry point, and we do not copy that code:

- Games that read the BASIC or KERNAL ROM as data: 282 read it in bulk, 699 a few bytes. They play
  with other bytes, apart from the ones named in this report.
- A family of games made with one BASIC compiler, whose runtime jumps into the middle of some 30
  routines of the stock interpreter (Tetris (Mirrorsoft), Causes of Chaos, Pro Boxing, Bomb Mania).
  Others made with it now work.
- Programs that copy the BASIC ROM to RAM and patch it at fixed places (Critical Mass, Galaga
  (Orlasoft), Lazer-Force, Red Alert).
- The cartridges Q-Game, Slime Deluxe and Jagten Pa Bubbers Badekar.

Football Manager, Killer Bees, Up'n Down, Sea Speller and Nuclear Embargo fail in this rig on the stock
ROMs too.

## What this covers for M6

M6 asks for games from disk and tape, demos, our BASIC tests and a private GEOS 2.0 boot, with 95 % or
more visually identical and the failures sorted.

Covered: the games as single files and cartridges, a sample of the original tapes and nearly
all original disks. Every failure found is explained above.

Not covered:

- 1,744 of the 1,794 original tapes, and 31 disks (further sides, duplicates); saving from a game;
- 77 of the 405 other cartridges in the collection;
- anything past the first 36 seconds of a game, or past what the button, the usual start keys and a
  fixed row of joystick moves reach;
- demos, GEOS 2.0, NTSC, a real C64.

## Faults of my own that the tests caught

Four changes made for games had broken something else along the way: tape LOAD had lost its tolerance
for tapes that run fast (it now follows each byte's long pulse, 0.70x to 1.30x in the worn-tape test);
SAVE to tape wrote pulses of the wrong length, SAVE to disk the wrong bytes, and a typed π was dropped.
No game run showed it, because none saves or types. The project's VICE suite did. All four are fixed,
and the tests now check what SAVE sends to the drive, the π and a tape 25 % too fast.

## For review

- `tools/similarity_allow.txt` has new entries: the key tables, which are now identical to stock's
  (programs read them), the VIC-II start values, the default vectors, the reset sequence at `$FCEF` and
  the BASIC start words. Each entry has its reason. They are data or the documented order of calls, but
  **a person should confirm them**.
- Both ROMs are full. A fix that needs more than a few bytes needs room made for it first. SAVE to disk
  does not look at the STOP key for that reason.
