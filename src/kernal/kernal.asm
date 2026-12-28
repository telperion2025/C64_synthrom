.above $E500              ; see tools/README.md
; Clean-room C64 KERNAL skeleton (M1). Written from documented behaviour only.

;
; HOW THIS FILE IS PUT TOGETHER
;
; This is the top-level source of the 8K KERNAL image at $E000-$FFFF. It holds
; the screen editor, the keyboard, the interrupt and reset code and the jump
; table, and includes the other modules (clock, serial bus, tape, RS-232) plus
; the parts of BASIC that do not fit in BASIC's own 8K.
;
; The assembler (tools/asm6502.py) does not lay code out in source order. The
; routine right after an .org stays at that address. A ".pin $ADDR, label"
; puts the routine that begins with label at ADDR, or a JMP to it when it does
; not fit there. Everything else is a free block that goes wherever there is
; room. Pinned addresses are ones that existing programs call, read or patch.
;
; Idioms used to save bytes: ".byte $2C" is the opcode of BIT absolute, which
; swallows the two-byte instruction after it; a branch marked "(always)"
; replaces a JMP because the flags at that point are known.
;
; Editor and keyboard variables (page 0, $0286-$0291). The addresses are the
; documented ones; programs read and write them directly.
PNTR   = $D3                ; cursor column on the row (0-39)
NDX    = $C6                ; number of characters waiting in the keyboard buffer
SFDX   = $CB        ; matrix index of the key down now, 64 = none
LSTX   = $C5        ; matrix index seen on the previous scan
SHFLAG = $028D      ; bit 0 SHIFT, bit 1 C=, bit 2 CTRL
KEYTAB = $F5        ; -> the key table of the last scan that saw a key
KBTMP  = KEYTAB     ; (its low byte holds the row bits during the scan)
ROW    = $D6        ; TBLX, cursor row
PNT    = $D1        ; $D1/$D2 start of the cursor's screen line
USER   = $F3        ; $F3/$F4 start of the cursor's colour line
SCRTMP = $AC        ; $AC/$AD scratch pointer for scrolling
DATA   = $D7        ; last character through CHROUT
RVS    = $C7        ; reverse-on flag
QTSW   = $D4                ; nonzero: quote mode, control codes are shown, not obeyed
LNMX   = $D5                ; last column of the line (39)
INSRT  = $D8                ; inserts still to be filled by typed characters
CRSW   = $D0        ; nonzero: CHRIN is handing out a line read from the screen
INDX   = $C8        ; end (exclusive) of that line
LXSP   = $C9        ; $C9 row / $CA column where keyboard input began
BLNSW  = $CC        ; 0: the cursor flashes
BLNCT  = $CD        ; jiffies to the next flash
GDBLN  = $CE         ; the cell under the cursor, as last seen
BLNON  = $CF        ; nonzero: the cursor cell is shown reversed now
LDTB1  = $D9        ; $D9-$F2: per row, bit 7 set when it starts a logical line
COLOR  = $0286      ; current text colour
HIBASE = $0288      ; page the screen starts at
RPTFLG = $028A      ; key repeat: bit 7 all keys, bit 6 none, else space, DEL and the cursor keys
KOUNT  = $028B      ; scans to the next repeat
DELAY  = $028C      ; scans before the first one
KEYLOG = $028F      ; vector: the second half of SCNKEY
MODE   = $0291      ; bit 7 set: SHIFT+C= may not switch the character set
LSTSHF = $028E      ; SHFLAG on the previous scan
CTL_LAST = 15       ; last index in ctl_codes
XMAX   = $0289      ; keyboard buffer size
.include "defs.asm"
.zp on                  ; zero-page operands everywhere (pulse timing is done by the CIA timers)

; BASIC's transcendental functions live in free space here (../basic/
; math*.asm); they call the BASIC image's float package by these names.
; names of BASIC's routines, without the B_ prefix the import gives them
.import "../basic/basic.asm" B_ *
fp_stfac = B_fp_stfac       ; store FAC at X/Y
fp_ldfac = B_fp_ldfac       ; load FAC from A/Y
fp_mulmem = B_fp_mulmem     ; FAC = memory * FAC
fp_addmem = B_fp_addmem     ; FAC = memory + FAC
fp_submem = B_fp_submem     ; FAC = memory - FAC
fp_divmem = B_fp_divmem     ; FAC = memory / FAC
fp_cmpmem = B_fp_cmpmem     ; compare FAC with memory
fp_sign = B_fp_sign         ; sign of FAC in A
fp_neg = B_fp_neg           ; FAC = -FAC
fp_int = B_fp_int           ; FAC = INT(FAC)
fp_qint = B_fp_qint         ; FAC to a 32-bit integer
fp_zero = B_fp_zero         ; FAC = 0
fp_norm = B_fp_norm         ; normalise FAC
fp_overflow = B_fp_overflow ; the ?OVERFLOW ERROR exit
fp_argfac = B_fp_argfac     ; copy ARG to FAC
chknum = B_chknum           ; check that the value is a number
illq_err = B_illq_err       ; the ?ILLEGAL QUANTITY ERROR exit
ev_loop = B_ev_loop         ; the expression evaluator's loop
fc_one = B_fc_one           ; the constant 1
fp_from_ay_sx = B_fp_from_ay_sx ; FAC from the integer in A/Y
chk_direct = B_chk_direct   ; error unless a program is running
fc_half = B_fc_half         ; the constant 0.5
basic_error = B_basic_error ; print error number X and stop
ERR_DIV0 = 20               ; its number for ?DIVISION BY ZERO

.org $E000                  ; ($85 here is how one game knows the KERNAL)
; SETMSG: which messages the KERNAL prints itself.
; In: A bit 7 = control messages, bit 6 = error messages.
do_setmsg:
    sta MSGFLG
    rts

; Z set when an autostart cartridge's signature is at $8004
;
; Used by reset (start the cartridge) and by the NMI (RESTORE goes to the
; cartridge). Out: Z set = signature found; Y = where the compare ended.
cart_check:
    ldy #0                  ; index into the five signature bytes
cc_loop:
    lda $8004,y             ; the byte in cartridge space
    cmp cart_sig,y          ; against ours
    bne cc_done             ; different: no cartridge, Z clear
    iny
    cpy #5                  ; all five equal leaves Z set
    bne cc_loop
cc_done:
    rts
cart_sig:                   ; "CBM80" as cartridges carry it: the letters
    .byte $C3,$C2,$CD,$38,$30   ; with bit 7 set (PETSCII), then "80"

; ---- floating point functions that live in the KERNAL image ----
.include "../basic/math.asm"
.zp on
; BASIC statements that did not fit in BASIC's 8K (they use BASIC's names:
; the import above makes them visible here)
.zp on
.include "../basic/array.asm"
.include "../basic/strfn.asm"
.include "../basic/math2.asm"   ; (SIN, COS, TAN and ATN sit at their stock addresses)
.zp on

; CIA 1 timer A for 60 interrupts a second: $4025 cycles on PAL, $4295 on
; NTSC ($02A6)
;
; The timer counts processor cycles down from the value here to zero, then
; raises an interrupt and starts again. The two video standards run the
; processor at different speeds, hence the two values.
jiffy_timer:                ; (X and Y kept)
    lda $02A6               ; the PAL/NTSC flag: 0 = NTSC
    beq jt_ntsc             ; (any value but 0 is PAL: cartridges call IOINIT
    lda #$40                ; before anything has set it)
    sta $DC05               ; timer A high byte (PAL: $4025 = 16421)
    lda #$25                ; and its low byte
    bne jt_go               ; (always)
; programs enter at these two published addresses
jt_ntsc:                    ; ($FDEC) the 60 Hz timer value for an NTSC clock,
    lda #$42
    sta $DC05               ; timer A high byte (NTSC: $4295 = 17045)
    lda #$95
jt_go:
    sta $DC04               ; timer A low byte
    jmp timer_on            ; (a JMP so that the routine can be pinned)
; Turn the timer A interrupt on and restart the timer.
timer_on:                   ; ($FF6E) and the timer A interrupt on
    lda #$81                ; bit 7 = "set", bit 0 = timer A
    sta $DC0D               ; interrupt control register of CIA 1
    lda #$80                ; (keeps the clock's 50/60 Hz bit)
    and $DC0E               ; control register A: keep only bit 7
    ora #$11                ; force load, start, continuous
    sta $DC0E               ; bit 0 start, bit 4 load the latch now
    jmp clk_lo              ; (the serial bus: the computer holds CLK)
.pin $FDEC, jt_ntsc
.pin $FF6E, timer_on
; Internal entry points that programs call directly. The addresses are a
; published interface (memory maps list them); the routines are ours.

; PLOT: C set reads the cursor into X (row) and Y (column); C clear moves
; it there (Programmer's Reference Guide) and points PNT/USER at the row.
; Programs also call it past the test ($E50C), after poking ROW and PNTR
; themselves ($E510) and for the reading half ($E513).
.org $E50A
do_plot:
    bcs plot_get            ; C set: the caller wants to read
    stx ROW                 ; X = row 0-24
    sty PNTR                ; Y = column 0-39
    jmp set_line_ptrs       ; recompute the pointers for the new row
plot_get:
    ldx ROW                 ; row in X
    ldy PNTR                ; column in Y
    rts

.org $E544
scr_cls:                    ; clear the screen and home the cursor
    jmp do_clr


; SCREEN: the size of the text screen. Out: X = columns, Y = rows.
do_screen:
    ldx #40                 ; 40 columns
    ldy #25                 ; 25 rows
    rts

; IOBASE: where the I/O chips are, for programs that want to find them without
; a fixed address. Out: X/Y = $DC00, the first CIA.
do_iobase:
    ldx #$00                ; low byte
    ldy #$DC                ; high byte
    rts
.org $E55E                  ; CLR after the line links: Questprobe replaces this
clr_rows:                   ; too, in its copy of the KERNAL, for text windows
    ldx #24                 ; start with the bottom row
    jmp clr_row             ; and blank all rows from there up
.org $E566
scr_home:                   ; cursor to row 0, column 0
    ldy #0                  ; (Questprobe has its own code at $E568: Y = 0)
    sty ROW                 ; row 0
    sty PNTR                ; column 0
.org $E56C
    jmp home_row            ; PNT and USER from the cursor row
.include "../basic/fileio.asm"
.zp on

;
; Default contents of the RAM vectors $0314-$0333, two bytes each, in the
; order of the vectors: IRQ, BRK, NMI; OPEN, CLOSE, CHKIN; CHKOUT, CLRCHN,
; CHRIN, CHROUT, STOP, GETIN; CLALL, user (warm start), LOAD, SAVE. Fixed
; addresses are the published ones, pinned further down.
.org $FD2F
    .byte 0                 ; (keeps the table apart from the code before it)
vec_defaults:
    .word irq_main, $FE66, $FE47, $F34A, $F291, $F20E
    .word $F250, $F333, $F157, $F1CA, do_stop, do_getin
    .word $F32F, $FE66, $F4A5, $F5ED
.org $FD15

; RESTOR: put the default vectors back. It is VECTOR with C clear and X/Y
; pointing at the table above, so it falls into do_vector.
do_restor:
    clc                     ; C clear: table -> vectors
    ldy #>vec_defaults      ; Y = high byte of the table
    ldx #<vec_defaults      ; X = low byte
; VECTOR: C clear copies the 32 bytes at X/Y to the vectors, C set copies
; the vectors there (Programmer's Reference Guide)
do_vector:
    jmp vec_copy            ; (the body is a block of its own, so it can go anywhere)
; One loop serves both directions. Each pass picks a byte from the right side
; and stores it to both; the store to the source changes nothing.
vec_copy:
    sty $C4                 ; $C3/$C4 -> the caller's 32 bytes
    stx $C3
    ldy #31                 ; 32 bytes, last one first
vec_loop:
    bcs vec_get             ; C set: reading the vectors
    lda ($C3),y             ; C clear: from the caller's table
    bcc vec_put             ; (always)
vec_get:
    lda $0314,y             ; from the vectors
vec_put:
    sta $0314,y             ; (one of the two only puts back what it read)
    sta ($C3),y
    dey
    bpl vec_loop            ; until Y goes below 0 (C is untouched)
    rts

; MEMTOP / MEMBOT: C set reads the pointer into X/Y, C clear sets it
.org $FE25
; MEMTOP: the end of the RAM BASIC may use, at $0283/$0284.
; In: C set = read, C clear = set from X/Y. Out: X/Y = the pointer.
do_memtop:
    bcc mt_set              ; C clear: set it
    ldx $0283               ; (a program may point the STOP vector here, at
    ldy $0284               ; $FE27: Y last, so Z is clear)
mt_set:                     ; ($FE2D)
    sty $0284               ; (after a read this writes the same value back)
    stx $0283
    rts

; MEMBOT: the same for the start of BASIC's RAM, at $0281/$0282.
do_membot:
    bcc mb_set              ; C clear: set it
    ldx $0281               ; low byte
    ldy $0282               ; high byte
mb_set:
    sty $0282
    stx $0281
    rts


.org $E716
; screen editor: output the character in A (in place, so above $E500: one
; game has its own code in the RAM up to $E3FF and calls CHROUT with the
; KERNAL's copy behind it)
;
; In: A = PETSCII character. Out: A, X and Y as they were, C clear, interrupts
; on.
scr_chrout:
    sta DATA                ; remember it: programs read $D7
    pha                     ; save A, X and Y on the stack
    txa
    pha
    tya
    pha
    ldx #0                  ; CHRIN starts a new line after any output
    stx CRSW                ; so a half-read input line is dropped
    lda DATA                ; the character again
    jsr chrout_screen       ; print it or act on it
    pla                     ; restore Y, X and A
    tay
    pla
    tax
    pla
    cli                     ; (as stock leaves it: programs count on it)
    clc                     ; C clear: no error
    rts

.include "tape_file.asm"
.zp on
.include "../basic/math3.asm"
.zp on
.include "../basic/init.asm"
.zp on

.include "clock.asm"
; the screen code A in colour X at the cursor column of the line at PNT
;
; In: A = screen code, X = colour, PNT = the row, PNTR = the column.
; Out: A = colour, Y = column; USER is set to match PNT.
.pin $EA13, put_cell
put_cell:
    tay                     ; keep the code in Y while A is used
    lda #2                  ; the cursor flashes again two jiffies on
    sta BLNCT               ; ($EA16: programs come in with the code in Y)
    jmp pc_synced           ; ($EA18: the same, cursor count left alone)
.org $EA1C                  ; the code in A, USER already right
    jmp pc_store            ; (USER is right: skip the pointer update)
pc_synced:
    jsr upd_cram            ; USER follows PNT, wherever the caller put it
    tya                     ; the code back in A
pc_store:
    pha                     ; keep the code during the colour store
    txa                     ; colour first, then the character
    ldy PNTR                ; the cursor column
    sta (USER),y            ; into colour RAM
    pla                     ; the code again
    sta (PNT),y             ; into screen RAM
    txa                     ; programs find the colour in A
    rts

; USER = the colour RAM line that matches PNT. Programs call it here after
; PLOT (cc65's conio does, as UPDCRAMPTR), so it is pinned.
.org $EA24
upd_cram:
    lda PNT                 ; the low bytes are the same
    sta USER
    lda PNT+1               ; $D800 + (PNT and $03FF): OR then AND keeps
    ora #$D8                ; bits 0-1 of the page
    and #$DB
    sta USER+1              ; (programs find $D8 in A, and X = 1 after HOME)
    rts

;
; The interrupt handler the vector $0314 points to, 60 times a second: step
; the clock and sample STOP, flash the cursor, look after the datasette motor,
; scan the keyboard, then acknowledge and return. A, X and Y are already on
; the stack (irq_entry).
.org $EA31
irq_main:
    jsr do_udtim            ; the jiffy clock and the STOP key
    jsr cur_flash           ; the cursor
    nop                     ; (a game has its IRQ vector on $EA38)
    jmp irq_motor           ; over the gap to $EA61
.org $EA60                  ; (a file loaded over the IRQ vector can leave it
    nop                     ; here until its last byte is in)
irq_motor:                  ; ($EA61: programs that keep the clock and the
    jsr tape_irq_motor      ; cursor themselves come in here)
    jmp irq_keys            ; keyboard, acknowledge, exit

; flash the cursor cell every 20 jiffies while BLNSW is 0
;
; The cursor is not a sprite: it is the character cell itself with bit 7
; (reverse) of its screen code turned over. BLNON remembers whether it is
; turned over now, so that it can be undone.
cur_flash:
    lda BLNSW               ; 0 = the cursor is on
    bne cf_done             ; off: nothing to do
    dec BLNCT               ; count down to the next change
    bne cf_done
    lda #20                 ; a third of a second
    sta BLNCT
    lda BLNON               ; the phase changes: normal <-> reversed
    eor #1
    sta BLNON
cf_flip:
    ldy PNTR                ; the cell at the cursor
    lda (PNT),y
    sta GDBLN               ; (programs find the character under it here)
    eor #$80                ; turn the reverse bit over
    sta (PNT),y
cf_done:
    rts
; stop flashing and show the cell as it is
cur_off:
    lda #1                  ; any nonzero value stops the flashing
    sta BLNSW
    lsr BLNON               ; C = shown reversed (BLNON back to 0)
    bcs cf_flip             ; undo it, so no reversed cell is left behind
    rts

; SETTMO: store the IEEE-488 time-out flag. Nothing here reads it.
do_settmo:
    sta TIMEOUT
    rts

; SETLFS: number, device and channel of the file for OPEN, LOAD and SAVE. In:
; A = logical file number, X = device, Y = secondary address.
do_setlfs:
    sta LFN                 ; logical file number
    stx FA                  ; device
    sty SA                  ; secondary address
    rts

; SETNAM: the file name. In: A = length (0 = none), X/Y = its address.
do_setnam:
    sta FNLEN               ; length
    stx FNADR               ; low byte of its address
    sty FNADR+1             ; high byte
    rts

.pin $EA71, irq_keys        ; (a game's handler ends here: keys, no cursor)
; acknowledge CIA 1 and leave the interrupt: three bytes that fall
; through into the standard exit below
.org $EA7B
irq_keys:                   ; (programs also end their handlers here, for the
    jsr scnkey_impl         ; keyboard without the clock and cursor)
irq_ack_exit:               ; $EA7E
    bit $DC0D               ; reading it takes the interrupt back
; standard exit: restore Y/X/A, RTI (also at $FEBC, below)
; Leave an interrupt: undo what irq_entry pushed.
.org $EA81
irq_exit:
    pla                     ; Y was pushed last
    tay
    pla                     ; then X
    tax
    pla                     ; then A
    rti                     ; P and the program counter

; SCNKEY: scan the whole matrix; on a newly pressed key put its PETSCII code
; in the keyboard buffer ($0277, count in $C6, at most XMAX $0289 keys).
; Leaves SFDX/LSTX/SHFLAG set and $DC00 = $7F. Uses no BASIC zero page.
;
; HOW THE KEYBOARD IS READ
; The keys form an 8 x 8 matrix. $DC00 selects columns (a 0 bit selects one)
; and $DC01 returns the rows (a 0 bit is a key that is down). Y counts matrix
; positions 0-63 through the whole scan, X counts columns. SHIFT, C= and CTRL
; only set bits in SHFLAG; of the other keys, the last one found wins.
.org $EA87                  ; SCNKEY: programs call it here directly
scnkey_impl:
    ldy #0                  ; position 0, and 0 for the stores below
    sty SHFLAG              ; no modifier seen yet
    lda #64                 ; 64 = no key
    sta SFDX
    sty $DC00               ; all columns at once: mostly no key is down, and
    ldx $DC01               ; programs count on the interrupt being short then
    cpx #$FF                ; (and on their own KEYLOG running only for a key)
    bne scn_some            ; a 0 somewhere: look at it column by column
    sta LSTX                ; LSTX = 64: the previous key has been let go
; leave with column 7 selected, where the STOP check reads
scn_col7:
    lda #$7F                ; bit 7 low: column 7
    sta $DC00               ; selected on CIA 1 port A
    rts
scn_some:
    ldx #0                  ; column 0
scn_col:
    lda cols,x              ; the select pattern of column X
    sta $DC00
scn_settle:
    lda $DC01               ; read the rows until two reads agree, so that a
    cmp $DC01               ; bouncing contact is not taken for a key
    bne scn_settle
    sec                     ; the row bits stay in A (an interrupt's scan
    ror a                   ; may come between), a 1 above them ends them
scn_row:
    bcs scn_next            ; bit high: key up
    sta KBTMP               ; key down: keep the rows still to be looked at
    cpy #15                 ; left SHIFT
    beq scn_shift           ; modifiers do not count as the key itself
    cpy #52                 ; right SHIFT
    beq scn_shift
    cpy #61                 ; C=
    beq scn_cbm
    cpy #58                 ; CTRL
    beq scn_ctrl
    sty SFDX                ; an ordinary key: this is the candidate
scn_next:
    iny                     ; next matrix position
    cpy #65                 ; 65 = past the extra 9th "column"
    beq scn_end
    lsr a                   ; its row bit into C
    bne scn_row             ; bits left (the end marker counts as one)
    inx                     ; the 1 is out: next column
    bne scn_col             ; (always)
scn_shift:
    lda #1                  ; SHFLAG bit 0
    .byte $2C               ; (BIT abs: skips the next LDA)
scn_cbm:
    lda #2                  ; SHFLAG bit 1
    .byte $2C
scn_ctrl:
    lda #4                  ; SHFLAG bit 2
    ora SHFLAG              ; add it to the modifiers seen so far
    sta SHFLAG
    lda KBTMP               ; back to the remaining row bits
    bne scn_next            ; (always: the 1 that ends the bits)
scn_end:
    lda #$7F                ; column 7 selected again (inline: the IRQ
    sta $DC00               ; stays as shallow on the stack as stock's)
    jmp (KEYLOG)            ; (programs hook this to filter keys)
;
; Second half of the scan, reached through KEYLOG: from the matrix position in
; SFDX and the modifiers in SHFLAG to a character in the buffer.
scn_log:                    ; the default, at $EB48
    lda SHFLAG              ; SHIFT + C= pressed together: switch the
    cmp LSTSHF              ; character set, unless locked by CHR$(8)
    beq scn_keys
    sta LSTSHF
    cmp #3                  ; exactly SHIFT and C=
    bne scn_keys
    bit MODE                ; bit 7: switching is locked
    bmi scn_keys
    lda $D018               ; VIC memory pointers: bit 1 picks the
    eor #$02                ; upper/graphics or the lower/upper font
    sta $D018
scn_keys:
    ldy SFDX                ; matrix position (64 = no key)
    ldx SHFLAG              ; CTRL over C= over SHIFT: the table 65 bytes
    cpx #4                  ; apart from keytab
    bcs scn_ctl_key         ; CTRL is down (value 4 to 7)
    lda scn_tlo,x           ; programs look keys up through this pointer
    sta KEYTAB              ; themselves after calling us
    lda scn_thi,x           ; high byte
    sta KEYTAB+1
    lda (KEYTAB),y          ; the PETSCII code of the key
    cpy #64                 ; position 64: nothing is down
    beq scn_idle
scn_have:                   ; A = the key's PETSCII code, 0 for none
    tay                     ; the code moves to Y
    ldx SFDX                ; the same position as in the last scan?
    cpx LSTX
    beq scn_same            ; yes: only the repeat logic applies
    stx LSTX                ; a new key: typed now, repeats after 16 scans
    ldx #16                 ; 16 scans, a little over a quarter second
    stx DELAY
scn_put:                    ; (the code in Y)
    tya
    beq scn_none            ; 0: this key gives no character
scn_store:                  ; ($EB35) A into the keyboard buffer
    ldx NDX                 ; buffer length = index of the free place
    cpx XMAX                ; the limit a program can change (10)
    bcs scn_none            ; buffer full: drop the key
    sta $0277,x             ; the keyboard buffer
    inc NDX
scn_none:
    rts
; CTRL: a letter (and @ [ \ ] ^) gives its code - $40; digits and : ; =
; from the table; anything else nothing
scn_ctl_key:
    lda keytab,y            ; the unshifted character
    cmp #$30                ; below "0": nothing
    bcc scn_cno
    cmp #$3E                ; "0" to "=": from ctrl_30
    bcc scn_cdig
    cmp #$5F                ; "_" (the left arrow) and above
    bcs scn_chigh
    and #$1F                ; @ and A to ^ give $00-$1E
    bpl scn_have            ; (always)
scn_cdig:
    tax                     ; the character itself is the index
    lda ctrl_30+$FFD0,x     ; (ctrl_30 - $30)
    bne scn_have            ; (0, for "<", types nothing either way)
scn_chigh:
    bne scn_cno             ; above the left arrow: nothing
    lda #6                  ; CTRL and the left arrow, as stock
    bne scn_have            ; (always)
scn_cno:
    lda #0                  ; no character, but the key still counts as down
    beq scn_have            ; (always)
scn_idle:
    sty LSTX                ; Y = 64: the next key is new again
    rts
; the same key still down: it repeats every 4 scans once DELAY has run
; out, while the program keeps up (the buffer is empty)
;
; RPTFLG ($028A): bit 7 = every key repeats, bit 6 = none does.
scn_same:
    bit RPTFLG              ; N = bit 7, V = bit 6
    bmi scn_rpt             ; all keys repeat
    bvs scn_none            ; none does
    and #$7F                ; (with or without SHIFT)
    ldx #3                  ; otherwise only the four in rpt_codes
sr_find:
    cmp rpt_codes,x         ; compare the key's code
    beq scn_rpt             ; it is one of those that repeat
    dex                     ; the next of them
    bpl sr_find
    rts                     ; not one of them: no repeat
scn_rpt:
    lda DELAY               ; still in the first, longer pause?
    beq sr_count
    dec DELAY               ; yes: count it down
    bne scn_none
sr_count:
    dec KOUNT               ; then every fourth scan
    bne scn_none
    lda #4
    sta KOUNT               ; reload for the next repeat
    lda NDX                 ; only when the program has taken the last one
    beq scn_put             ; type it again (its code is still in Y)
    rts
rpt_codes:
    .byte $14,$20,$1D,$11   ; DEL, space, cursor right and down
.table
ctrl_30:                    ; CTRL with 0-9 : ; < =
    .byte $92,$90,$05,$1C,$9F,$9C,$1E,$1F,$9E,$12,$1B,$1D,$00,$1F
.pin $EB48, scn_log
.pin $EB3B, scn_col7
.org $E8D0                  ; (one game only needs it to return)
    rts                     ; (nothing else is called at this address)

.table
; $DC00 patterns that select column 0-7 of the keyboard, one 0 bit each
cols:
    .byte $FE,$FD,$FB,$F7,$EF,$DF,$BF,$7F
    .byte $FF               ; none: "key" 64, no key, when a joystick in port 1
                            ; is up. So up types nothing, as on the stock ROM
.table
; The address of the PETSCII table for SHIFT and C=, low bytes, then high.
scn_tlo:                    ; SHFLAG 0-3 -> keytab, _shift or _cbm
    .byte <keytab,<keytab_shift,<keytab_cbm,<keytab
.table
scn_thi:                    ; (SHIFT and C= together: the plain character)
    .byte >keytab,>keytab_shift,>keytab_cbm,>keytab
.org $E300                  ; loaders point $0300 here or at $E302, to come back
    nop                     ; quietly from a LOAD ERROR of their own making
    nop
    rts
; PETSCII for each matrix position, index = column*8 + row (column = the
; $DC00 bit driven low, row = the $DC01 bit read low). The modifier keys,
; which the scan never looks up, hold their SHFLAG bit for programs that use
; the table with a scan of their own. Matrix positions are from the
; Programmer's Reference Guide.
; Programs read these tables too, at the addresses memory maps give.
.pin $EB81, keytab
keytab:
    .byte $14,$0D,$1D,$88,$85,$86,$87,$11 ; column 0: DEL RETURN crsr-right F7 F1 F3 F5 crsr-down
    .byte $33,$57,$41,$34,$5A,$53,$45,$01 ; column 1: 3 W A 4 Z S E left-SHIFT
    .byte $35,$52,$44,$36,$43,$46,$54,$58 ; column 2: 5 R D 6 C F T X
    .byte $37,$59,$47,$38,$42,$48,$55,$56 ; column 3: 7 Y G 8 B H U V
    .byte $39,$49,$4A,$30,$4D,$4B,$4F,$4E ; column 4: 9 I J 0 M K O N
    .byte $2B,$50,$4C,$2D,$2E,$3A,$40,$2C ; column 5: + P L - . : @ ,
    .byte $5C,$2A,$3B,$13,$01,$3D,$5E,$2F ; column 6: pound * ; HOME right-SHIFT = up-arrow /
    .byte $31,$5F,$04,$32,$20,$02,$51,$03,$FF ; column 7: 1 left-arrow CTRL 2 space C= Q STOP, none
; the same positions with SHIFT held
keytab_shift:
    .byte $94,$8D,$9D,$8C,$89,$8A,$8B,$91 ; column 0: INST, SHIFT-RETURN, crsr-left F8 F2 F4 F6 crsr-up
    .byte $23,$D7,$C1,$24,$DA,$D3,$C5,$01 ; column 1: # W A $ Z S E (letters as graphics)
    .byte $25,$D2,$C4,$26,$C3,$C6,$D4,$D8 ; column 2: % R D & C F T X
    .byte $27,$D9,$C7,$28,$C2,$C8,$D5,$D6 ; column 3: ' Y G ( B H U V
    .byte $29,$C9,$CA,$30,$CD,$CB,$CF,$CE ; column 4: ) I J 0 M K O N
    .byte $DB,$D0,$CC,$DD,$3E,$5B,$BA,$3C ; column 5: + P L - > [ @ <
    .byte $A9,$C0,$5D,$93,$01,$3D,$DE,$3F ; column 6: pound * ] CLR SHIFT = pi ?
    .byte $21,$5F,$04,$22,$A0,$02,$D1,$83,$FF ; column 7: ! left-arrow CTRL " space C= Q RUN, none
; the same positions with C= held: the left-hand graphic on each key cap
; ($A0-$BF), colours 9-16 on 1-8 (User's Guide)
keytab_cbm:
    .byte $94,$8D,$9D,$8C,$89,$8A,$8B,$91 ; column 0: as with SHIFT
    .byte $96,$B3,$B0,$97,$AD,$AE,$B1,$01 ; column 1: 3 and 4 give colours 11 and 12
    .byte $98,$B2,$AC,$99,$BC,$BB,$A3,$BD ; column 2: 5 and 6 give colours 13 and 14
    .byte $9A,$B7,$A5,$9B,$BF,$B4,$B8,$BE ; column 3: 7 and 8 give colours 15 and 16
    .byte $29,$A2,$B5,$30,$A7,$A1,$B9,$AA ; column 4
    .byte $A6,$AF,$B6,$DC,$3E,$5B,$A4,$3C ; column 5
    .byte $A8,$DF,$5D,$93,$01,$3D,$DE,$3F ; column 6
    .byte $81,$5F,$04,$95,$A0,$02,$AB,$83,$FF ; column 7: 1 and 2 give colours 9 and 10

; low bytes of 40 * row. The high bytes come from LDTB1 (bits 0-1) and
; HIBASE, so the editor follows a screen moved with POKE 648. Programs read
; the table at its published address.
.pin $ECF0, linelo
linelo:
    .byte $00,$28,$50,$78,$A0,$C8,$F0,$18,$40,$68 ; rows 0-9
    .byte $90,$B8,$E0,$08,$30,$58,$80,$A8,$D0,$F8 ; rows 10-19
    .byte $20,$48,$70,$98,$C0 ; rows 20-24

; CHROUT to the screen. Preserves A, X and Y (documented: no registers
; affected) and uses only the screen editor's own zero page, so callers'
; zero page (BASIC uses $02-$0A, $14/$15) is never touched.
;
; HOW A CHARACTER IS PRINTED
; 1. RETURN and SHIFT-RETURN always act, whatever the mode.
; 2. $20-$7F and $A0-$FF are printable: turned into a screen code.
; 3. The rest are control codes. In quote or insert mode they are shown as
; reversed characters; otherwise they are looked up among the colours, then in
; ctl_codes, whose handler is entered with RTS.
chrout_screen:
    cmp #$0D                ; RETURN
    beq ch_cr_far
    cmp #$8D                ; SHIFT-RETURN does the same
    bne ch_not_cr
ch_cr_far:
    jmp ch_cr               ; (too far away for a branch)
ch_not_cr:
    tax                     ; the characters first: they are what programs
    and #$7F                ; print most
    cmp #$20                ; C set: printable
    txa                     ; the full code again (C kept)
    bcs ch_printable
    ldx QTSW                ; quote mode or pending inserts: control codes
    bne ch_quoted           ; are shown as reversed characters
    ldx INSRT               ; characters still owed to INST?
    beq ch_live             ; no: the control code acts
; quote mode / insert mode: $00-$1F show as reversed screen codes $80-$9F,
; $80-$9F as reversed $C0-$DF. DEL still deletes in quote mode, but not
; while inserts are pending.
ch_quoted:
    cmp #$14                ; DEL
    bne ch_q_ctl
    ldx INSRT               ; with inserts pending it is shown, too
    beq ch_live             ; in quote mode only: it deletes
ch_q_ctl:
    cmp #$80                ; which half?
    bcs ch_q_high
    ora #$80                ; $00-$1F -> $80-$9F
    bmi ch_store            ; (always)
ch_q_high:
    ora #$40                ; $80-$9F -> $C0-$DF
    bmi ch_store            ; (always)
ch_live:
    jsr ch_colour           ; a colour code?
    bpl ch_colour_set       ; N clear: yes, done
    ldx #CTL_LAST           ; search the list from its end
ch_ctl_find:
    cmp ctl_codes,x
    beq ch_ctl_go           ; found: X = its index
ch_ctl_next:
    dex
    bpl ch_ctl_find
    rts                     ; the rest do nothing
.pin $E8CB, ch_colour
; set the text colour if A is a colour code; N set when it is not
ch_colour:
    ldx #15                 ; 16 colours, last one first
ch_colour_find:
    cmp colour_codes,x      ; is it this colour's code?
    beq ch_colour_got       ; yes: X is the colour number
    dex                     ; try the next one
    bpl ch_colour_find
    rts                     ; (N set from the DEX: X = $FF)
ch_colour_got:
    stx COLOR               ; (the codes are in VIC colour order)
ch_colour_set:
    rts
ch_ctl_go:                  ; the handler's address - 1, then RTS to it
    lda ctl_hi,x            ; high byte first, so that RTS pulls low, high
    pha
    lda ctl_lo,x
    pha
    rts                     ; RTS adds 1: to the handler, X = the index
; A printable character: PETSCII to screen code.
; $20-$3F -> $20-$3F, $40-$5F -> $00-$1F, $60-$7F -> $40-$5F,
; $A0-$BF -> $60-$7F, $C0-$FE -> $40-$7E.
ch_printable:
    jsr kc_got              ; a quote turns quote mode over
    cmp #$FF                ; pi, also at $DE
    bne ch_not_pi
    lda #$DE                ; pi's own screen code is $5E, like $DE's
ch_not_pi:
    cmp #$80
    bcs ch_high             ; $80 and up
    cmp #$60
    bcs ch_60               ; $60-$7F
    and #$3F                ; $20-$3F unchanged, $40-$5F -> $00-$1F
    bcc ch_put              ; (always)
ch_60:
    and #$5F                ; $60-$7F -> $40-$5F
    bcs ch_put              ; (always)
ch_high:
    and #$7F                ; $C0-$FE -> $40-$7E
    cmp #$40                ; C set: it was $C0 or more
    bcs ch_put
    ora #$40                ; $A0-$BF -> $60-$7F
ch_put:
    ldy RVS                 ; reverse on?
    beq ch_store
    ora #$80                ; screen codes $80 and up are the reversed ones
ch_store:
    ldy INSRT               ; one of the places INST opened is filled now
    beq ch_store2
    dec INSRT
ch_store2:
    ldx COLOR               ; PNT as the caller may have set it; the colour
    jsr put_cell            ; line follows it
; Cursor right, both for the control code and after each character.
ch_right:
    inc PNTR
    lda PNTR
    cmp #40                 ; still on the row?
    bcc ch_ret
ch_wrap:                    ; past column 39: the next row continues a
    ldx ROW                 ; logical line that starts on this one
    lda LDTB1,x             ; (N: this row starts one)
cw_go:
    php                     ; keep N: decides what the new row is
    lda #0                  ; column 0
    sta PNTR
    jsr ch_down             ; one row down, scrolling at the bottom
    ldx ROW                 ; the new row
    lda LDTB1,x
    ora #$80                ; assume it starts a logical line
    plp                     ; N of the row above
    bpl cw_set              ; this row was a continuation, or RETURN
    and #$7F                ; it continues that line: clear bit 7
cw_set:
    sta LDTB1,x
    rts
;
; It also ends reverse, quote and insert mode.
ch_cr:                      ; RETURN: the next row starts a logical line
    lda #0
    sta RVS                 ; reverse off
    sta QTSW                ; quote mode off
    sta INSRT               ; no inserts pending
    beq cw_go               ; (always; N clear)
; Cursor down; at the bottom row the screen scrolls instead.
ch_down:
    inc ROW
    lda ROW
    cmp #25                 ; past the last row?
    bcc ch_line
    dec ROW                 ; yes: stay on row 24
    jsr scroll_up           ; and move everything up
ch_line:
    jmp set_line_ptrs
ch_ret:
    rts
; Reverse on (index 3 in ctl_codes) and off (index 4).
ch_rvs:
    txa                     ; (X = the code's place in ctl_codes: odd for on)
    and #1
    sta RVS
    rts
; Cursor left; from column 0 to the end of the row above.
ch_left:
    lda PNTR
    beq ch_left_wrap        ; at the left edge
    dec PNTR
    rts
ch_left_wrap:
    lda ROW
    beq ch_ret              ; the top left corner: nowhere to go
    lda #39                 ; column 39 of the row above
    sta PNTR
; Cursor up; does nothing on row 0.
ch_up:
    lda ROW
    beq ch_ret
    dec ROW
    jmp set_line_ptrs       ; PNT and USER for the new row
; DEL: step back and pull the rest of the line one place left
;
; The cursor steps back; then each cell takes over the one to its right, and a
; space goes in at the right edge. In column 0 nothing happens.
ch_del:
    lda PNTR
    beq ch_ret              ; at the left edge: nothing to delete
    dec PNTR
    jsr set_line_ptrs
    ldy PNTR                ; start at the cursor
ch_del_loop:
    iny                     ; the cell to the right
    cpy #40
    bcs ch_del_end          ; past the edge: done
    lda (USER),y            ; colour first, then the character
    dey                     ; one place to the left
    sta (USER),y
    iny
    lda (PNT),y             ; the character likewise
    dey
    sta (PNT),y
    iny
    bne ch_del_loop         ; (always)
ch_del_end:
    dey                     ; column 39
    lda #$20                ; a space at the end
    sta (PNT),y
    rts

; Lower case ($0E, index 10) and upper case ($8E, index 11): bit 1 of $D018
; picks the character ROM's half.
ch_case:
    txa                     ; (even for lower case)
    lsr a                   ; C = bit 0 of the index: set for upper case
    lda $D018
    ora #$02                ; the lower/upper font
    bcc ch_set
    and #$FD                ; the upper/graphics font
ch_set:
    sta $D018
    rts
; CHR$(8) forbids and CHR$(9) allows switching fonts with SHIFT and C=.
ch_lock:
    lda #$80                ; bit 7 set: locked
    .byte $2C               ; (BIT abs: skips the LDA #0)
ch_unlock:
    lda #0
    sta MODE
    rts
; INST: open a space at the cursor by pushing the rest of the line right
; (nothing happens when the last column is in use); the next character
; typed fills it, and control codes show reversed meanwhile.
ch_insert:
    jsr set_line_ptrs
    ldy #39                 ; start at the last column
    lda (PNT),y
    cmp #$20                ; only a space may drop off the end
    bne ch_ins_done
ch_ins_loop:
    cpy PNTR                ; at the cursor yet?
    beq ch_ins_gap          ; yes: open the gap here
    bcc ch_ins_done         ; (cursor beyond the end: nothing to move)
    dey                     ; the cell to the left
    lda (USER),y            ; colour of the cell to the left, kept on the stack
    pha
    lda (PNT),y             ; its character
    iny                     ; one place to the right
    sta (PNT),y
    pla                     ; and its colour
    sta (USER),y
    dey                     ; go on one cell further left
    bcs ch_ins_loop         ; (always: C from the CPY)
; the cursor cell becomes a space in the current colour
ch_ins_gap:
    inc INSRT               ; one more character to fill in
    lda #$20                ; a space
    sta (PNT),y             ; on the screen at the cursor
    lda COLOR               ; the current colour
    sta (USER),y            ; for its cell in colour RAM
ch_ins_done:
    rts
; PNT ($D1) and USER ($F3) point at the cursor row's screen and colour line
;
; Out: X = the row (kept from ROW), A = USER's high byte.
set_line_ptrs:
    ldx ROW                 ; the cursor row
slp_x:                      ; (row in X; X kept)
    lda linelo,x            ; low byte of the row's address
    sta PNT
    lda LDTB1,x             ; its page within the screen, bits 0-1
    jsr scr_page            ; plus the page the screen starts at
    sta PNT+1
    jmp upd_cram            ; the matching colour RAM line
; A = LDTB1's page bits -> the page in the screen at HIBASE
scr_page:
    and #$03                ; which of the screen's four pages
    ora HIBASE              ; where the screen is
    rts

; scroll the screen and colour RAM up one line; blank the bottom line
;
; For each row 0-23: PNT/USER point at it, SCRTMP at the row below; 40
; characters and 40 colours are copied up, and so is the link bit. Then row 24
; is cleared.
.pin $E8EA, scroll_up       ; (scroll up a line)
.org $E8F6                  ; (in place: programs that run a copy of the KERNAL
scroll_up:                  ; in RAM set the first row that moves in $E8F7)
    ldx #$FF                ; (INX below makes it row 0)
su_row:
    inx                     ; next row
    jsr slp_x               ; PNT and USER = this row
    lda linelo+1,x          ; SCRTMP = the row below, in the screen
    sta SCRTMP
    lda LDTB1+1,x
    jsr scr_page
    sta SCRTMP+1
    ldy #39                 ; 40 cells, right to left
su_scr:
    lda (SCRTMP),y          ; characters
    sta (PNT),y
    dey
    bpl su_scr
    lda SCRTMP+1            ; the same row in colour RAM
    ora #$D8                ; (the same trick as in upd_cram)
    and #$DB
    sta SCRTMP+1
    ldy #39
su_col:
    lda (SCRTMP),y          ; colours
    sta (USER),y
    dey
    bpl su_col
    lda LDTB1+1,x           ; the "starts a line" bit moves up with it
    asl a                   ; (into C, then over this row's)
    lda LDTB1,x             ; this row's entry
    and #$03                ; without its old link bit
    bcc su_link             ; the row below was a continuation
    ora #$80                ; it started a line: so does this one now
su_link:
    sta LDTB1,x
    cpx #23                 ; row 23 is the last that takes from below
    bne su_row
    inx                     ; X = 24, for blank_row
    lda LDTB1+24            ; the new bottom row starts a line
    ora #$80
    sta LDTB1+24
; blank row X in the current colour (X kept)
    jmp blank_row
.org $E9E2                  ; (just a return, see $A7A8 in basic.asm)
    rts
.org $E9F4                  ; (part of finding a row's address: a program
    ora HIBASE              ; comes in here with the page in A)
    sta PNT+1               ; the high byte of PNT
    rts
.org $E9FF
blank_row:                  ; clear screen row X
    ldy #39                 ; all 40 columns
    jsr slp_x               ; ($EA01: the first Y + 1 columns)
br_loop:
    lda COLOR               ; the current text colour
    sta (USER),y
    lda #$20                ; a space
    sta (PNT),y
    dey
    bpl br_loop
    rts

; editor control codes and their handlers
;
; Parallel tables: the code, then the low and high byte of its handler's
; address minus 1 (RTS adds the 1). ch_live searches them from the end.
ctl_codes:
    .byte $14,$13,$93,$12,$92,$1D,$9D,$11,$91,$0D ; DEL HOME CLR RVS-ON RVS-OFF RIGHT LEFT DOWN UP RETURN
    .byte $0E,$8E,$08,$09,$94,$8D ; lower upper lock unlock INST SHIFT-RETURN
.table
ctl_lo:
    .byte <ch_del+$FFFF, <scr_home+$FFFF, <do_clr+$FFFF, <ch_rvs+$FFFF, <ch_rvs+$FFFF
    .byte <ch_right+$FFFF, <ch_left+$FFFF, <ch_down+$FFFF, <ch_up+$FFFF, <ch_cr+$FFFF
    .byte <ch_case+$FFFF, <ch_case+$FFFF, <ch_lock+$FFFF, <ch_unlock+$FFFF, <ch_insert+$FFFF, <ch_cr+$FFFF
.table
ctl_hi:
    .byte >ch_del+$FFFF, >scr_home+$FFFF, >do_clr+$FFFF, >ch_rvs+$FFFF, >ch_rvs+$FFFF
    .byte >ch_right+$FFFF, >ch_left+$FFFF, >ch_down+$FFFF, >ch_up+$FFFF, >ch_cr+$FFFF
    .byte >ch_case+$FFFF, >ch_case+$FFFF, >ch_lock+$FFFF, >ch_unlock+$FFFF, >ch_insert+$FFFF, >ch_cr+$FFFF

; PETSCII colour codes in VIC colour order (PRG colour table)
colour_codes:
    .byte $90,$05,$1C,$9F,$9C,$1E,$1F,$9E ; black white red cyan purple green blue yellow
    .byte $81,$95,$96,$97,$98,$99,$9A,$9B ; orange brown light-red greys green blue grey

; CLR: rebuild the row table, blank all rows, cursor home. The table LDTB1 is
; filled from row 25 down: A runs through the low byte of the row's address
; (minus 40 each time) and Y holds the page, one less after a borrow.
do_clr:
    lda HIBASE              ; every row starts a line; bits 0-1 = its page
    ora #$83
    tay                     ; Y = page | $80
    lda #$E8                ; row 25 (at $03E8) only ends the table: it
    ldx #25                 ; "starts a line" too
clr_link:
    sty LDTB1,x             ; this row's entry: "starts a line" and its page
    sec
    sbc #40                 ; the row above is 40 bytes lower
    bcs clr_same
    dey                     ; borrow: on the page before
clr_same:
    dex
    bpl clr_link
    jmp clr_rows
clr_row:                    ; rows X to 0, then HOME
    jsr blank_row           ; X = the row, kept
    dex
    bpl clr_row             ; down to row 0
    jmp scr_home
; the rest of HOME: PNT and USER from the cursor row
home_row:
    lda #39                 ; (programs read the line length, $D5)
    sta LNMX
    jsr set_line_ptrs
    inx                     ; X = 1 and Y = the entry of the next row:
    ldy LDTB1,x             ; what programs find after HOME
    rts

; CINT: VIC-II to the text screen at $0400, editor state, clear screen
;
; Out: $02A6 = the video standard; the jiffy interrupt is running.
do_scinit:
    jsr $E518               ; the VIC-II, the editor's variables, clear
; PAL or NTSC: the raster compare is line 311 (vic_init), which only a PAL
; VIC-II has: its flag in $D019 is up if that line has gone by since the
; registers were set (over a frame ago). $02A6 = 1 PAL, 0 NTSC; the jiffy
; timer is set for 60 Hz on that clock and started (programs that masked its
; interrupt count on CINT for that). Waiting for a raster line whose low
; byte is 0 (256 or 0) makes this end where stock does: some programs start
; their raster interrupts right after it.
pal_detect:
    lda #1                  ; the raster interrupt flag is bit 0
pd_wait:
    ldx $D012               ; the low byte of the raster line
    bne pd_wait             ; until it is 0
    and $D019               ; bit 0: line 311 was reached, so PAL
    sta $02A6
    jmp jiffy_timer         ; timer A for that clock

; the screen editor's variables, without the VIC-II registers; clears the
; screen
scr_init:
    lda #$0E                ; light blue: a loader decodes itself with it, and
                            ; games on a dark background leave it as it is
scr_colour:                 ; ($E536: programs come in with their colour in A)
    sta COLOR
    lda #10                 ; the editor's own variables only: programs that
    sta XMAX                ; call this keep typed keys ($C6), key repeat and
    sta DELAY               ; the screen page ($0288)
    lda #4
    sta KOUNT               ; scans between repeats
    lda #<$EB48             ; the keyboard decoder scn_log, at its pin
    sta KEYLOG
    lda #>$EB48
    sta KEYLOG+1
    lda #0
    sta MODE                ; (SHIFT+C= may switch the character set)
    sta BLNON               ; the cursor cell is not reversed
    lda #12                 ; no flashing cursor until CHRIN waits for a key
    sta BLNSW
    sta BLNCT
    jmp do_clr

; output to the screen, input from the keyboard, and all VIC-II registers
; ($E5A0; the light-pen and collision registers ignore writes)
;
; (stock name of the first part: default I/O devices)
vic_regs:
    lda #0                  ; 0 = the keyboard
    sta $99                 ; DFLTN
    lda #3                  ; 3 = the screen
    sta $9A                 ; DFLTO
    ldx #$2F                ; ($E5A8; $E5AA with a smaller count in X)
vr_vic:
    lda vic_init+$FFFF,x    ; (vic_init - 1), since X runs from 47 to 1
    dex                     ; to the register number, 46 to 0
    sta $D000,x             ; (Z still from the DEX)
    bne vr_vic
    rts
.pin $ECB9, vic_init       ; (programs copy it to $D000 themselves)
vic_init:                   ; (sources: docs/c64/vic-start-values.md)
    .byte 0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0   ; sprite positions
    .byte $9B               ; $D011 text on, 25 rows, scroll 3
    .byte $37               ; $D012 (and $D011 bit 7) raster compare: line 311,
                            ; where programs that only write $D01A expect it
    .byte $00,$00           ; $D013-$D014 light pen
    .byte $00               ; $D015 sprites off
    .byte $08               ; $D016 40 columns, no scroll
    .byte $00               ; $D017 sprite Y expand
    .byte $14               ; $D018 screen $0400, character ROM upper set
    .byte $0F               ; $D019 clear pending VIC interrupts
    .byte $00               ; $D01A no VIC interrupts
    .byte $00,$00,$00       ; $D01B-$D01D sprite priority, multicolour, X expand
    .byte $00,$00           ; $D01E-$D01F collisions
    .byte $03               ; $D020 border cyan, as on the VIC-20 (stock: light blue)
    .byte $01               ; $D021 background white, as on the VIC-20 (stock: blue)
    .byte $01,$02,$03,$04   ; $D022-$D025 other backgrounds, sprite multicolour 0
    .byte $00               ; $D026 sprite multicolour 1
    .byte $01,$02,$03,$04,$05,$06,$07,$0C   ; $D027-$D02E sprite colours

; IOINIT: CIA 1 drives the keyboard columns and makes the 1/60 s jiffy IRQ;
; CIA 2 port A bits 0-5 are outputs (VIC bank 0, serial lines released).
.org $FDA3
do_ioinit:
    lda #$7F
    tax                     ; ($FDA5: a game calls it with a mask of its own)
    stx $DC0D               ; mask all CIA interrupts
    stx $DD0D
    stx $DC00               ; keyboard column 7 selected
    lda $DC0D               ; reading takes back an interrupt that is
    lda $DD0D               ; already waiting, on both CIAs
    ldx #$08                ; the timers stopped, one-shot; timer A of CIA 1 is
    stx $DD0E               ; started below
    stx $DC0F
    stx $DD0F
    stx $DC0E
    ldx #$07                ; VIC bank 0, RS-232 TXD idle, ATN/CLK/DATA released
    stx $DD00
    ldx #$3F                ; CIA 2 port A bits 0-5 out, 6-7 (CLK/DATA in) in
    stx $DD02
    jmp ioi_ports
ioi_ports:
    ldx #0
    stx $D418               ; SID volume off
    stx $DD03               ; CIA 2 port B (the user port) all inputs
    stx $DC03               ; port B (keyboard rows) all inputs
    dex                     ; ($FF stays in X: programs use it)
    stx $DC02               ; port A (keyboard columns) all outputs
    jmp io_port
.org $FDD5                  ; (the 6510 port and the jiffy timer alone; a game
io_port:                    ; patches the value at $FDD6 in a copy in RAM)
    lda #$E7                ; port value first: setting the DDR first would
    sta $01                 ; drive 0s and bank the KERNAL out under us
    lda #$2F                ; bits 0-3 and 5 out, 4 (tape switch) in
    sta $00
    jmp jiffy_timer         ; the jiffy interrupt

; RAMTAS: clear zero page, pages 2 and 3; set the tape buffer pointer,
; MEMBOT ($0800) and MEMTOP ($A000) and the screen page
do_ramtas:
    lda #0
    tax                     ; X = 0: 256 bytes of each page
rt_clear:
    sta $0300,x             ; page 3
    sta $0200,x             ; page 2
    sta $0002,x             ; ($0000/$0001 are the 6510 port: keep them)
    inx
    bne rt_clear
    ldx #$3C                ; $B2/$B3 -> $033C, the tape buffer
    stx $B2
    ldx #$03
    stx $B3
; the top of BASIC's RAM: the first page from $0800 on that does not hold what
; is written to it ($8000 with a cartridge there), or $A000 (BASIC ROM). One
; byte of each page tells RAM from ROM; the byte is put back
    tay                     ; (Y = 0, and $C1 was cleared above)
    ldx #$07                ; one page before the first one to test
    stx $C2                 ; $C1/$C2 -> the byte to test
rt_page:
    inc $C2                 ; next page
    ldx $C2
    cpx #$A0                ; BASIC ROM starts here
    bcs rt_top
    lda ($C1),y             ; what is there now
    tax                     ; keep it
    eor #$FF                ; its opposite cannot be there by chance
    sta ($C1),y
    cmp ($C1),y             ; did it stick?
    bne rt_top              ; no: ROM or nothing, RAM ends here
    txa                     ; put the old byte back
    sta ($C1),y
    bcs rt_page             ; (always: C set by the equal CMP)
rt_top:
    tya                     ; the low byte is 0
    tax
    ldy $C2                 ; the page that failed is the limit
; MEMTOP = X/Y, MEMBOT's page $08 and the screen page $04; C clear
mem_bounds:
    lda #$08
    sta $0282               ; start of BASIC's RAM: $0800
    lda #$04
    sta $0288               ; the screen: $0400
    clc                     ; C clear: MEMTOP sets
    jmp do_memtop

; Where autostart cartridges enter the start-up code instead of using the
; jump table (they set the machine up themselves, so reset does not). The
; addresses are published in memory maps; what each entry sets was checked
; against the stock ROM as a black box (case_cart_start_entries).
.pin $FD50, do_ramtas       ; RAMTAS as a whole
; RAMTAS after its RAM test, top of memory in X/Y: called at $FD8C and $FD8D
.org $FD8C
    nop                     ; $FD8C: one byte of padding, then $FD8D
    jmp mem_bounds
.pin $FD15, do_restor       ; RESTOR
.pin $FF5B, do_scinit       ; CINT
.pin $FF5E, pal_detect      ; CINT after the screen: PAL/NTSC and the jiffy timer
.org $E518                  ; CINT's screen part; the jiffy timer goes on as it
    jsr vic_regs            ; was: the Serpentine cartridge counts on that
    jmp scr_init            ; ($E51B: the same without the VIC-II registers)
.pin $E536, scr_colour      ; the same with the text colour in A
.pin $E5A0, vic_regs        ; the registers and the default devices
; the tape and disk messages, as programs' own loaders print them
.pin $F5AF, t_srch          ; "SEARCHING FOR name"
.pin $F5D2, t_lmsg          ; "LOADING" or "VERIFYING"
.pin $E453, init_vec      ; BASIC vectors $0300-$030B
.pin $E3BF, init_ram      ; BASIC's zero page and memory bounds
; the banner and an empty program, once there is room for one. (Cartridges
; over $A000-$BFFF call this too and wait at $A408 to take over.)
cold_msg:
    lda TXTTAB              ; A/Y = start of BASIC's program space
    ldy TXTTAB+1
    jsr $A408               ; BASIC's check for room up to there
cold_blank:
    lda #$20                ; the blank before the number of free bytes, which
    sta $FF                 ; stock's banner prints (a loader takes SP from it)
    jmp B_init_msg          ; the text itself, in the BASIC image
.pin $E422, cold_msg

; --- the device drivers; the jump table itself is at the end of this file ---
.include "rs232.asm"
.include "iec.asm"
.include "tape.asm"
.zp on

; A return on its own, for entries that have nothing to do.
do_rts:
    rts



; CHRIN from the keyboard: the screen editor. Keys are echoed (cursor keys,
; DEL, INST, quote mode as CHROUT does them) with a flashing cursor until
; RETURN; then the logical line under the cursor (one or two rows) is read
; back from the screen, one character per call, then RETURN. On the row
; where input began, what is left of that column (a prompt) is skipped.
; X and Y are kept. Programs with a line editor of their own (Graham
; Gooch's Test Cricket) push Y and X, set INDX and LXSP and enter at $E628,
; then at $E63A for each further character.
kbd_chrin:
    tya                     ; save Y, then X
    pha
    txa
    pha
    jsr kc_main             ; A = the next character of the line
kc_regs:                    ; X and Y as they were
    sta SCRTMP              ; keep A while the stack is unwound
    pla                     ; X as it was
    tax
    pla                     ; Y as it was
    tay
    lda SCRTMP              ; A = the character
    clc                     ; no error
    rts
.pin $E628, kc_reread
kc_reread:
    lda LXSP+1              ; back to the column where input began
    sta PNTR
.pin $E63A, kc_more
kc_more:
    jsr kc_next             ; one character of the line being handed out
    jmp kc_regs
kc_main:
    lda CRSW                ; a line is waiting: go on with it
    bne kc_next
    lda ROW                 ; remember where the input starts
    sta LXSP
    lda PNTR
    sta LXSP+1
kc_key:
    jsr set_line_ptrs       ; PNT and USER for cur_flash
    lda #0                  ; 0: the cursor flashes
    sta BLNSW
kc_wait:
    lda NDX                 ; the interrupt fills the buffer
    beq kc_wait
    sei                     ; no flash between here and the output
    jsr cur_off             ; the cell as it was
    jsr kbd_getin           ; (lets interrupts in again)
    cmp #$83                ; SHIFT + RUN/STOP: as if LOAD and RUN were typed
    bne kc_typed
kc_run:
    ldx #9                  ; the nine characters of run_keys
    stx NDX                 ; are in the buffer now
kc_put:
    lda run_keys+$FFFF,x    ; (run_keys - 1)
    sta $0276,x             ; ($0277 - 1)
    dex
    bne kc_put
    jmp kc_wait             ; and get typed like any others
kc_typed:
    cmp #$0D                ; RETURN ends the line
    beq kc_ret
    jsr chrout_screen       ; anything else is echoed
    jmp kc_key
; RETURN: find the logical line the cursor is on and where it ends.
kc_ret:
    ldx ROW
    lda LDTB1,x             ; bit 7: this row starts the line
    bmi kc_first
    dex                     ; a continuation row: the line starts above
kc_first:
    stx ROW                 ; the first row of the line
    jsr set_line_ptrs
    ldy #39                 ; one row: last column 39
    lda LDTB1+1,x           ; does the next row start a line of its own?
    bmi kc_trim
    ldy #79                 ; two rows
    inc ROW                 ; leave the cursor on the second row
kc_trim:                    ; without the trailing spaces
    lda (PNT),y             ; (PNT),y reaches both rows, up to Y = 79
    cmp #$20                ; a space?
    bne kc_end              ; no: this is the last character
    dey                     ; one column to the left
    bpl kc_trim             ; down to column 0
kc_end:
    iny                     ; one past the last character
    sty INDX
    ldy #0                  ; read from the start of the row
    cpx LXSP                ; did the input begin on this row?
    bne kc_col
    ldy LXSP+1              ; yes: after the prompt
kc_col:
    sty PNTR                ; PNTR is the read index meanwhile
    lda #0
    sta QTSW                ; not inside quotes at the start
    inc CRSW                ; a line is being handed out
; The next character of the line, turned from screen code to PETSCII.
kc_next:
    ldy PNTR
    cpy INDX                ; at the end?
    bcs kc_done
    lda (PNT),y             ; the screen code
    inc PNTR
    sta SCRTMP              ; bit 7 of it is needed again below
    and #$7F                ; screen code -> PETSCII
    cmp #$60
    bcc kc_lt60
    adc #$3F                ; $60-$7F -> $A0-$BF (C set: + $40)
    bne kc_got              ; (always)
kc_lt60:
    cmp #$40
    bcc kc_lt40
    ora #$80                ; $40-$5F -> $C0-$DF
    bne kc_q                ; (always)
kc_lt40:
    cmp #$20
    bcs kc_got              ; $20-$3F as they are
    ora #$40                ; $00-$1F -> $40-$5F
kc_q:                       ; reversed inside quotes: a control code
    bit SCRTMP              ; N = the reverse bit
    bpl kc_got              ; not reversed
    ldx QTSW                ; only inside quotes
    beq kc_got
    eor #$40                ; -> $00-$1F or $80-$9F
; A quote turns quote mode over; also used by the printing side.
kc_got:
    cmp #$22                ; the quote character
    bne kc_out              ; no quote
    pha                     ; keep the character
    lda QTSW                ; the quote flag
    eor #1                  ; turned round: in or out of quotes
    sta QTSW
    pla                     ; the character again
kc_out:
    cmp #$DE                ; pi reads as $FF, the code BASIC knows it by
    bne kc_nopi             ; no
    lda #$FF                ; the code BASIC has for it
kc_nopi:
    rts
kc_done:
    lda #$0D                ; the cursor to the row after the line; ends CRSW
    jmp scr_chrout          ; and keeps A
run_keys:
    .byte $4C,$4F,$41,$44,$0D ; "LOAD", RETURN
    .byte $52,$55,$4E,$0D   ; "RUN", RETURN
.zp on
.include "../basic/entries_k.asm"
.zp on

;
; The NMI has two sources: the RESTORE key and CIA 2, whose timers and FLAG
; pin run RS-232.
.org $FE43
nmi_entry:
    sei                     ; no IRQ in the middle of it
    jmp ($0318)             ; nmi_handler unless a program changed it

; default NMI handler ($0318): RS-232 sources (nmi_rs, below); anything
; else is the RESTORE key
nmi_handler:
    pha                     ; save A, X and Y as the IRQ entry does
    txa
    pha
    tya
    pha
nmi_source:                 ; ($FE51, for handlers that saved A/X/Y already)
    lda $DD0D               ; reading acknowledges CIA 2
    and ENABL               ; only the sources RS-232 is using
    bne nmi_rs              ; one of them
    lda ENABL               ; a source that RS-232 has not turned on comes once
    eor #$7F                ; and is then masked: Zulu looks at its timer's flag
    sta $DD0D               ; from the IRQ instead
; RESTORE: an autostart cartridge gets it through
; ($8002); otherwise, with RUN/STOP held, the machine warm starts: vectors,
; I/O and screen set up again, then BASIC's warm start ($A002), which keeps
; the program and variables. RESTORE alone does nothing.
    jsr cart_check          ; Z set: a cartridge is in
    bne nr_nocart
    jmp ($8002)             ; its own RESTORE routine
nr_nocart:
    jsr stop_row            ; RUN/STOP: column 7, row 7, and nothing else
    cmp #$7F
    bne nmi_done            ; RESTORE alone: back to the program
    lda #0                  ; the STOP keypress is not input
    sta NDX
; BRK (and RUN/STOP + RESTORE): warm start
brk_handler:
warm_start:                 ; ($032E) the same warm start
    jsr do_restor           ; the vectors
    jsr do_ioinit           ; the CIAs and the memory map
    jsr do_scinit           ; screen and editor
    cli                     ; interrupts on again
    jmp ($A002)             ; BASIC's warm start vector
; NMI with an RS-232 source; A = the sources
;
; Bit 0 = timer A (send the next bit), bit 1 = timer B (sample a bit), bit 4 =
; FLAG (a start bit has arrived).
nmi_rs:
    pha                     ; keep the sources
    lsr a                   ; bit 0 into C
    bcc nmi_no_tx
    jsr rs_tx_bit           ; send
nmi_no_tx:
    pla                     ; look at them again
    pha
    and #$02                ; timer B
    beq nmi_no_rx
    jsr rs_rx_bit           ; receive
nmi_no_rx:
    pla                     ; the last look
    and #$10                ; FLAG
    beq nmi_done
    jsr rs_rx_start         ; the start of a byte
nmi_done:
    jmp irq_exit            ; restore A, X, Y and return
.zp on
.include "../basic/deffn.asm"
.zp on
; STOP ($F6ED) and what programs reach by changing only the low byte of its
; vector to switch the RUN/STOP key off (POKE 808,223 / 225 / 230 / 234 / 251 /
; 252 / 254): each of those must return "not pressed" (Z clear)
; (223 comes in two bytes sooner)
.org $F6DF
    nop
    nop
    lda #1                  ; $F6E1
    rts
.org $F6E6
    lda #1
    rts
.org $F6EA
    lda #1
    rts
; STOP: is RUN/STOP down? If so the default devices come back and the keyboard
; buffer is emptied. The answer is in Z; $91 is filled by UDTIM.
.org $F6ED
do_stop:                    ; Z set when RUN/STOP is down
    lda $91                 ; column 7's rows, sampled by the last tick
    cmp #$7F                ; only bit 7 low
    bne stop_ret            ; Z clear: not pressed
    jsr do_clrchn           ; keyboard and screen again
    sta NDX                 ; (CLRCHN ends with A = 0)
    cmp NDX                 ; Z set, and C as the test above leaves it
stop_ret:
    rts
.org $F6FB
    lda #1                  ; $F6FB
    .byte $D0, $05          ; bne $F704 (from $F6FE on: ORA 0, then the LDA)
    .byte 0
    lda #2
    sec
    nop
    rts
.org $F602
    lda #1                  ; (as above: Z clear, "not pressed")
    rts

; the standard interrupt exit again, at the address programs end their own
; handlers with (and point the NMI vector at its RTI, $FEC1)
.org $FEBC
nmi_exit:
    pla                     ; Y, X and A as the handler pushed them
    tay                     ; Y back
    pla
    tax                     ; X back
    pla                     ; A back
    rti                     ; back to the interrupted program

; the routines behind the RAM vectors, where memory maps put them: programs
; jump to them, and patch or compare the vectors
.pin $F34A, do_open         ; vector $031A
.pin $F291, do_close        ; vector $031C
.pin $F20E, do_chkin        ; vector $031E
.pin $F250, do_chkout       ; vector $0320
.pin $F333, do_clrchn       ; vector $0322
.pin $F157, do_chrin        ; vector $0324
.pin $F1CA, do_chrout       ; vector $0326
.pin $F32F, do_clall        ; vector $032C
.pin $F49E, load_go         ; LOAD, up to its jump through $0330
.pin $F4A5, do_load         ; the default behind it
.pin $F5DD, save_go         ; SAVE, up to its jump through $0332
.pin $F5ED, do_save         ; the default behind it
.pin $FE66, brk_handler     ; vectors $0316 and $032E
; Reset. Programs and cartridges come in at each step after the cartridge
; check ($FCEF-$FCFE), and some read the addresses in the JSRs to call them,
; so the steps sit where they expect them and call the published addresses.
.org $FCE2
reset:
    sei                     ; no interrupts until everything is set up
    ldx #$FF
    txs                     ; an empty stack
    cld                     ; decimal mode is undefined after reset
    jsr cart_check          ; Z set: "CBM80" found at $8004
    bne no_cart
    jmp ($8000)             ; autostart cartridge: it initialises the machine itself
no_cart:
    sty $D016               ; ($FCEF; cart_check leaves 0-4 in Y)
    jsr $FDA3               ; ($FCF2) IOINIT
    jsr $FD50               ; ($FCF5) RAMTAS
    jsr $FD15               ; ($FCF8) RESTOR
    jsr $FF5B               ; ($FCFB) CINT
    cli                     ; I/O, RAM and vectors are set up: let the jiffy IRQ run
    jmp ($A000)             ; BASIC's cold start vector
.pin $FD02, cart_check
.pin $FD10, cart_sig        ; (a game copies it into a cartridge header of its own)
.pin $E5B4, kbd_getkey      ; the first key in the buffer (there is one)
.pin $FC93, tape_off
.pin $F6BC, udt_stop
; SYS with the address in LINNUM. All of it is here because compiled programs
; use it with their own code in the RAM under the BASIC ROM (Bouncing Ball);
; a program loaded over the stack returns to sys_back, $E147.
.org $E130
sys_go:
    lda #>sys_back+$FFFF    ; the routine's RTS lands on sys_back
    pha
    lda #<sys_back+$FFFF
    pha
    ldy $030E               ; the registers from $030C-$030F
    ldx $030D
    lda $030F               ; P goes through the stack
    pha
    lda $030C               ; A last before PLP
    plp                     ; the flags the caller asked for
    jmp (LINNUM)            ; into the routine
.org $E147
; Back from SYS: keep the registers for PEEK(780) to PEEK(783).
sys_back:
    php                     ; the flags before anything changes them
    sty $030E               ; Y
    stx $030D               ; X
    sta $030C               ; A
    pla
    sta $030F               ; P
    rts
.org $E59A                  ; the screen registers, then the cursor home
    jsr vic_regs
    jmp scr_home
.pin $FCCA, tape_motor_off
.pin $FE47, nmi_handler
.pin $FE51, nmi_source
.pin $E9F0, slp_x           ; PNT = the start of screen row X
.org $EB1B                  ; (another game calls this address, to no effect)
    rts
.org $EB31                  ; (a game sends one interrupt here, for its RTS)
    rts
.pin $EB35, scn_store
; BASIC's cold start in its steps, as cartridges call them, then the bytes
; that $E3BF copies to $0073 (programs copy them from here as well)
.org $E394
    jsr init_vec            ; the vectors $0300-$030B
    jsr $E3BF               ; zero page, CHRGET and the memory bounds
    jsr cold_blank          ; the banner; an empty program
    ldx #$FB                ; ($E39D)
    txs                     ; a clean stack for the main loop
    .byte $D0, $E6          ; bne $E388 (always; the assembler would keep a
                            ; named target in one piece with this)
; CHRGET, copied to $73-$8A at cold start. $73: next character; $79:
; this one again (TXTPTR is the operand at $7A/$7B). Spaces are skipped;
; C is clear for a digit, Z is set for ":" and for the end of the line.
; As bytes, because it runs at $73 and uses zero-page forms:
;   $73 inc $7A / bne $79 / inc $7B
;   $79 lda $0200 (the operand is TXTPTR)
;   $7C cmp #":" / bcs $8A / cmp #" " / beq $73 (wedges take $7C for a JMP,
;       do the first two themselves and go on at $80)
;   $84 clc / adc #$D0 / sec / sbc #$D0 (C set below "0", A unchanged)
;   $8A rts
chrget_rom:
    .byte $E6, $7A, $D0, $02, $E6, $7B ; inc $7A / bne $79 / inc $7B
    .byte $AD, $00, $02     ; lda $0200
    .byte $C9, $3A, $B0, $0A, $C9, $20, $F0, $EF ; cmp #":" / bcs $8A / cmp #" " / beq $73
    .byte $18, $69, $D0, $38, $E9, $D0 ; clc / adc #$D0 / sec / sbc #$D0
    .byte $60               ; rts
    .byte $80, $4F, $C7, $52, $58   ; RND's first seed ($8B-$8F)
.org $E388
cold_ready:
    jmp B_ready             ; print READY. and wait for a line
.pin $E37B, B_warm
.org $E37E                  ; (tape loaders come in here)
    jmp B_warm              ; BASIC's warm start
.pin $E38B, B_err_def       ; the default of the vector $0300
; the serial bus lines, for programs with their own transfer code
.pin $E1D4, lsv_params      ; the parameters of LOAD, SAVE and VERIFY
.pin $E17A, lsv_loaded      ; after a LOAD has ended
.pin $E16F, B_lsv_run       ; (compiled BASIC programs come in here,
.pin $E25A, B_nam_str       ; with OPEN's name as a string in FAC here
.pin $E12A, B_do_sys        ; and with SYS here)
.org $E260                  ; (a disk protection opens a buffer with the name
    .byte $23               ; at this address: "#")
.pin $F750, t_hname         ; the tape routine that finds a header by name
.pin $F8D3, stop_ret        ; (a loader's STOP vector ends here: Z as it is)
.pin $ED09, iec_talk        ; the serial routines behind the jump table (fast
.pin $ED0C, iec_listen      ; loaders call them directly)
.pin $EDB9, do_second       ; SECOND
.pin $EDC7, do_tksa         ; TKSA
.pin $EDDD, iec_ciout       ; CIOUT
.pin $EDEF, iec_untlk       ; UNTLK
.pin $EDFE, iec_unlsn       ; UNLSN
.pin $EE13, iec_acptr       ; ACPTR
.pin $EE85, clk_hi          ; release CLK
.pin $EE8E, clk_lo          ; pull CLK low
.pin $EE97, data_hi         ; release DATA
.pin $EEA0, data_lo         ; pull DATA low
.pin $EEA9, lines_in        ; C = DATA, N = CLK
.pin $EEB3, delay_1ms       ; a one-millisecond pause

; default IRQ handler at the standard chained address
; hardware IRQ enters here via $FFFE: preserve A/X/Y, check BRK flag in the
; stacked status byte, dispatch through ($0316) for BRK or ($0314) for IRQ
.org $FF48
irq_entry:
    pha                     ; save A, X and Y
    txa                     ; X
    pha
    tya                     ; Y
    pha
    tsx                     ; X = the stack pointer
    lda $0104,x             ; P, below the three registers on the stack
    and #$10                ; the B flag tells BRK from an interrupt
    bne brk_dispatch
    jmp ($0314)             ; the IRQ vector
brk_dispatch:
    jmp ($0316)             ; the BRK vector

; GETIN (keyboard): A = next key from the buffer or 0 if empty. The buffer
; is a queue at $0277 with its length in $C6, so programs that poke keys
; into it (documented practice) are served in order.
kbd_getin:
    lda NDX                 ; how many are waiting
    beq getin_ret           ; (A = 0)
kbd_getkey:
    sei                     ; the interrupt must not add one meanwhile
    ldy $0277               ; (programs find the key in Y too)
    ldx #0                  ; the rest of the queue moves up one
getin_shift:
    inx
    lda $0277,x             ; each one place forward
    sta $0276,x
    cpx NDX
    bcc getin_shift
    dec NDX                 ; last, so a program that fills an empty queue
    tya                     ; never sees it empty too early
    cli
getin_ret:
    clc
    rts

; NMI stub via ($0318)
; The first byte of the documented area, then 39 entries of three bytes. The
; order and the addresses ($FF81-$FFF5) are the KERNAL's public interface and
; may never change. The entries that jump through a RAM vector can be
; redirected by programs.
.org $FF80
    .byte $03        ; KERNAL version byte, revision 3
.org $FF81
CINT:   jmp do_scinit       ; $FF81 set up the screen editor and the VIC-II
IOINIT: jmp do_ioinit       ; $FF84 set up the CIAs
RAMTAS: jmp do_ramtas       ; $FF87 clear and test RAM
RESTOR: jmp do_restor       ; $FF8A default I/O vectors
VECTOR: jmp do_vector       ; $FF8D read or set the I/O vectors
SETMSG: jmp do_setmsg       ; $FF90 control KERNAL messages
SECOND: jmp do_second       ; $FF93 secondary address after LISTEN
TKSA:   jmp do_tksa         ; $FF96 secondary address after TALK
MEMTOP: jmp do_memtop       ; $FF99 read or set the top of memory
MEMBOT: jmp do_membot       ; $FF9C read or set the bottom of memory
SCNKEY: jmp scnkey_impl     ; $FF9F scan the keyboard
SETTMO: jmp do_settmo       ; $FFA2 set the IEEE time-out
ACPTR:  jmp iec_acptr       ; $FFA5 receive a byte from the serial bus
CIOUT:  jmp iec_ciout       ; $FFA8 send a byte to the serial bus
UNTLK:  jmp iec_untlk       ; $FFAB end TALK
UNLSN:  jmp iec_unlsn       ; $FFAE end LISTEN
LISTEN: jmp iec_listen      ; $FFB1 tell a device to listen
TALK:   jmp iec_talk        ; $FFB4 tell a device to talk
READST: jmp do_readst       ; $FFB7 read the status byte ST
SETLFS: jmp do_setlfs       ; $FFBA set file number, device, channel
SETNAM: jmp do_setnam       ; $FFBD set the file name
OPEN:   jmp ($031A)         ; $FFC0 open a file
CLOSE:  jmp ($031C)         ; $FFC3 close a file
CHKIN:  jmp ($031E)         ; $FFC6 take input from a file
CHKOUT: jmp ($0320)         ; $FFC9 send output to a file
CLRCHN: jmp ($0322)         ; $FFCC back to keyboard and screen
CHRIN:  jmp ($0324)         ; $FFCF read a character
CHROUT: jmp ($0326)         ; $FFD2 write a character
LOAD:   jmp load_go         ; $FFD5 load or verify memory
SAVE:   jmp save_go         ; $FFD8 save memory
SETTIM: jmp do_settim       ; $FFDB set the jiffy clock
RDTIM:  jmp do_rdtim        ; $FFDE read the jiffy clock
STOP:   jmp ($0328)         ; $FFE1 check the RUN/STOP key
GETIN:  jmp ($032A)         ; $FFE4 get a character without waiting
CLALL:  jmp ($032C)         ; $FFE7 close all files
UDTIM:  jmp do_udtim        ; $FFEA advance the jiffy clock
SCREEN: jmp do_screen       ; $FFED size of the screen
PLOT:   jmp do_plot         ; $FFF0 read or set the cursor position
IOBASE: jmp do_iobase       ; $FFF3 address of the I/O chips

; The three vectors the processor itself reads.
.org $FFFA
    .word nmi_entry         ; $FFFA NMI
    .word reset             ; $FFFC reset
    .word irq_entry         ; $FFFE IRQ and BRK
