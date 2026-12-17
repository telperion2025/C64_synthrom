# M7: clean-room character font

Source: `src/chargen/font.txt`, one 8x8 glyph per screen code for both
character sets, drawn as `.`/`#` rows. `tools/mkchargen.py` builds the 4 KB
image (`build/synth-chargen.bin`); screen codes $80-$FF are the reversed
$00-$7F, as the VIC-II expects.

## How it was drawn
- Each glyph was drawn from the documented meaning of its PETSCII screen
  code (letter, digit, line at a given row or column, quadrant, suit...).
  No Commodore bitmap was viewed or copied.
- Design: capitals 6 rows tall (rows 1-6) with a blank row above and below,
  2-pixel vertical strokes, lower case with a 4-row x-height, ascenders from
  row 1 and descenders in row 7.
- Block and line graphics are drawn by rule (half, quarter and eighth blocks,
  quadrants, one-pixel lines, box joints on columns 3-4 and row 3).

## Checks
- `make similarity ORACLE=dir`: no unexplained runs of 12+ bytes against the
  stock images. Runs inside the block and line graphics are allow-listed:
  their shapes are fixed by what they mean. Only space and full stop are
  byte-identical to the stock text glyphs.
- `make vice-test` (`case_font_set1_on_screen`, `case_font_set2_on_screen`):
  VICE shows all 256 codes of each set and every cell's pixels match
  `font.txt`.

## Panel
`python3 tools/font_panel.py` boots VICE with this font and saves
`panel-set1.png` (upper case and graphics) and `panel-set2.png` (lower and
upper case): text, suits, box drawing, block ramps and a small PETSCII
scene. Only our own font is shown; no stock-font screenshot is committed.

Still open for the M7 milestone: judging PETSCII art from real games by eye.
That needs software the project does not ship.
