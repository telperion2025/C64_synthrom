# src/

ROM sources, assembled with vasm 6502 (`make build`, see Makefile). One hard rule from
the design spec: no external references across the $BFFF/$E000 boundary except through
the pinned contract surface (jump table + documented vectors).

- `kernal/` — clean-room KERNAL (8K, $E000–$FFFF)
- `basic/` — own token-compatible BASIC 2.0 interpreter (8K, $A000–$BFFF)
- `chargen/` — redrawn character generator font data (4K, $D000–$DFFF)
