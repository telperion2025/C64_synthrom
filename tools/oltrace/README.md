# oltrace: a whole games collection as a ROM test

Runs a program twice in VICE, once on the stock ROMs and once on ours, with the same input at the
same frames, and says whether both runs did the same. Used for the OneLoad64 runs described in
[docs/c64/oneload64-report.md](../../docs/c64/oneload64-report.md).

| File | What it is |
|---|---|
| `oltrace.c` | the recorder, compiled into x64sc. The comment at its top lists the environment variables it reads |
| `apply.sh` | puts it into a VICE 3.9 source tree |
| `compare.py` | takes the programs out of the collection, runs them on both ROM sets and compares the runs |

## Set-up

```sh
tar xzf vice-3.9.tar.gz && cd vice-3.9
./configure --enable-headlessui --without-alsa --without-pulse --disable-html-docs --disable-pdf-docs CFLAGS=-O3 CXXFLAGS=-O3
sh <repo>/tools/oltrace/apply.sh . && make -C src x64sc
```

`compare.py` needs numpy, and Pillow for `sheet`.

```sh
export OL_VICE=~/vice-3.9            # its data/C64 has the stock ROMs; OL_STOCK names another folder
make build                           # OL_OURS names another folder than build/
tools/oltrace/compare.py extract <collection>/AlternativeFormats/Tapecart ~/games
tools/oltrace/compare.py run -o ~/results ~/games <collection>/Extras/**/*.crt
tools/oltrace/compare.py report ~/results
tools/oltrace/compare.py sheet ~/results screens.png <id> <id>
```

One run takes about 3 seconds for 36 seconds of machine time. The stock runs are kept in
`<results>/stock`; move that folder to the next results folder when only our ROMs have changed.
**Games, stock ROM images and results stay out of the repository.**

## How two runs stay in step

Our ROMs take other times than the stock ones, so two runs drift apart even when both are right, and
a game that draws random numbers from the raster or a timer then plays differently. The recorder
takes out what it can:

- frame 0 is the moment the program starts, on a fixed raster line, with the CIA timers restarted;
- packed programs unpack first, so the run is put in step again when the program comes back from its
  first ROM call;
- the input is a script by frame: buttons and keys that start most games, then a random but fixed
  sequence of joystick moves.

What is left counts as chance only when it looks like chance: a stock run that starts a few thousand
cycles later is compared with the stock run too, and a game is listed under "look at" when our run
differs more than that one. Most games listed there still play correctly (they started a frame
sooner, so the same button press came at another place), which the screens show at once. `code`, the
share of the program's addresses that ran on both sides, separates them best: a game that crashes or
falls back to READY. has a low value.

## Finding out why

The `.log` of a run (zlib-packed) has a line for each ROM address the program jumped to
(`C <address> <times> <opcode it came by> <from> <first frame> <last frame> <A> <X> <Y>`) and for
each ROM byte it read as data (`D <address> <times> <from> <first frame>`). An address that only one
run has is the usual lead. `OL_TRACE` then records every instruction outside ROM, `OL_TRACEROM` those
inside it from a given frame on and `OL_TRACEFROM` starts at a frame; the first record that differs between the two runs is the cause or
just after it.
