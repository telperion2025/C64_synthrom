# Where the VIC-II start values come from

`vic_init` in `src/kernal/kernal.asm` holds the 47 values our KERNAL writes to `$D000`-`$D02E` at a
cold start. 46 of them are the same bytes as in the stock ROM, so `tools/similarity_allow.txt` lists
the table. This page gives a source for each value. No ROM dump or disassembly listing was used here.

The history of the repository does not say where the values were first taken from. This tracing was
done afterwards, on 2026-12-27: it shows that each value is public or observable, not how it first
came into the source.

## Sources

- **Book**: Sheldon Leemon, *Mapping the Commodore 64*, COMPUTE! Publications, 1984, ISBN 0-942386-23-X
  ([archive.org](https://archive.org/details/Compute_s_Mapping_the_Commodore_64)), a published memory
  map. It gives the default of most registers in words, register by register.
- **Seen**: what a program sees on a C64 in VICE with the stock ROMs, after LOAD and RUN. It reads
  the registers with LDA, then switches the raster interrupt on without setting a line, and notes the
  line on which the interrupt comes. Unused bits read as 1 (`$D018` reads `$15`, `$D016` `$C8`).

## Values

| Register | Value | Source |
|---|---|---|
| `$D000`-`$D010` sprite positions | 0 | Book p. 127: all set to 0 at power-up. Seen |
| `$D011` control | `$9B` | Book p. 129: "Its default value is 155". Seen: `$1B`, and bit 7 from the raster line below |
| `$D012` raster compare | `$37` | Seen: the interrupt comes on line 311 = 256 + `$37`. The book (p. 139) only says that the ninth bit is set |
| `$D013`, `$D014` light pen | 0 | **None** (below) |
| `$D015` sprites on | 0 | Book p. 140: "the default for this location is 0". Seen |
| `$D016` control | `$08` | Book p. 141: "a default value of 8". Seen |
| `$D017` sprite height | 0 | Seen |
| `$D018` memory | `$14` | Book p. 145: lower half 4, upper half binary 0001. Seen, but for bit 0, which is unused |
| `$D019` interrupt flags | `$0F` | Book p. 147: "The default value written to this register is 15, which clears all interrupts". It cannot be seen |
| `$D01A` interrupt mask | 0 | Seen |
| `$D01B`-`$D01D` sprite priority, multicolour, width | 0 | Seen |
| `$D01E`, `$D01F` collisions | 0 | **None** (below) |
| `$D020` border | `$0E` | Book p. 156: 14, light blue. Seen |
| `$D021`-`$D023` background 0-2 | 6, 1, 2 | Book pp. 156-157: blue, white, red. Seen |
| `$D024` background 3 | 3 | Book p. 157: cyan. Seen |
| `$D025`, `$D026` sprite multicolour | 4, 0 | Book p. 157: purple, black. Seen |
| `$D027`-`$D02D` sprites 0-6 | 1-7 | Book pp. 157-158: white to yellow. Seen |
| `$D02E` sprite 7 | `$0C` | Book p. 158: 12, medium gray. Seen. The stock table differs here: it holds 76 (book p. 222) |

The address `$ECB9` (60601) of the table is in the book too (p. 222).

## The four without a source

The light pen and collision registers only report results. Writing `$AA` to them changes nothing that a
program reads back (tried on the same C64 in VICE), and Christian Bauer's
[VIC-II article](https://cebix.net/VIC-Article.txt) says that `$D01E` and `$D01F` "cannot be written".
So the KERNAL's choice cannot be seen, and nobody had a reason to describe it. 0 is the plain value for
a byte that does nothing.
