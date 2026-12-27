.above $E500              ; see tools/README.md
; Clean-room C64 KERNAL skeleton (M1). Written from documented behaviour only.

PNTR   = $D3
NDX    = $C6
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
QTSW   = $D4
LNMX   = $D5
INSRT  = $D8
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
.import "../basic/basic.asm" B_ *
fp_stfac = B_fp_stfac
fp_ldfac = B_fp_ldfac
fp_mulmem = B_fp_mulmem
fp_addmem = B_fp_addmem
fp_submem = B_fp_submem
fp_divmem = B_fp_divmem
fp_cmpmem = B_fp_cmpmem
fp_sign = B_fp_sign
fp_neg = B_fp_neg
fp_int = B_fp_int
fp_qint = B_fp_qint
fp_zero = B_fp_zero
fp_norm = B_fp_norm
fp_overflow = B_fp_overflow
fp_argfac = B_fp_argfac
chknum = B_chknum
illq_err = B_illq_err
ev_loop = B_ev_loop
fc_one = B_fc_one
fp_from_ay_sx = B_fp_from_ay_sx
chk_direct = B_chk_direct
fc_half = B_fc_half
basic_error = B_basic_error
ERR_DIV0 = 20

.org $E000                  ; ($85 here is how one game knows the KERNAL)
do_setmsg:
    sta MSGFLG
    rts

; Z set when an autostart cartridge's signature is at $8004
cart_check:
    ldy #0
cc_loop:
    lda $8004,y
    cmp cart_sig,y
    bne cc_done
    iny
    cpy #5
    bne cc_loop
cc_done:
    rts
cart_sig:                   ; "CBM80" as cartridges carry it: the letters
    .byte $C3,$C2,$CD,$38,$30   ; with bit 7 set (PETSCII), then "80"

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
jiffy_timer:                ; (X and Y kept)
    lda $02A6
    beq jt_ntsc             ; (any value but 0 is PAL: cartridges call IOINIT
    lda #$40                ; before anything has set it)
    sta $DC05
    lda #$25
    bne jt_go               ; (always)
; programs enter at these two published addresses
jt_ntsc:                    ; ($FDEC) the 60 Hz timer value for an NTSC clock,
    lda #$42
    sta $DC05
    lda #$95
jt_go:
    sta $DC04
    jmp timer_on
timer_on:                   ; ($FF6E) and the timer A interrupt on
    lda #$81
    sta $DC0D
    lda #$80                ; (keeps the clock's 50/60 Hz bit)
    and $DC0E
    ora #$11                ; force load, start, continuous
    sta $DC0E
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
    bcs plot_get
    stx ROW
    sty PNTR
    jmp set_line_ptrs
plot_get:
    ldx ROW
    ldy PNTR
    rts

.org $E544
scr_cls:                    ; clear the screen and home the cursor
    jmp do_clr


do_screen:
    ldx #40
    ldy #25
    rts

do_iobase:
    ldx #$00
    ldy #$DC
    rts
.org $E55E                  ; CLR after the line links: Questprobe replaces this
clr_rows:                   ; too, in its copy of the KERNAL, for text windows
    ldx #24
    jmp clr_row
.org $E566
scr_home:                   ; cursor to row 0, column 0
    ldy #0                  ; (Questprobe has its own code at $E568: Y = 0)
    sty ROW
    sty PNTR
.org $E56C
    jmp home_row            ; PNT and USER from the cursor row
.include "../basic/fileio.asm"
.zp on

.org $FD2F
    .byte 0                 ; (keeps the table apart from the code before it)
vec_defaults:
    .word irq_main, $FE66, $FE47, $F34A, $F291, $F20E
    .word $F250, $F333, $F157, $F1CA, do_stop, do_getin
    .word $F32F, $FE66, $F4A5, $F5ED
.org $FD15

do_restor:
    clc
    ldy #>vec_defaults
    ldx #<vec_defaults
; VECTOR: C clear copies the 32 bytes at X/Y to the vectors, C set copies
; the vectors there (Programmer's Reference Guide)
do_vector:
    jmp vec_copy
vec_copy:
    sty $C4
    stx $C3
    ldy #31
vec_loop:
    bcs vec_get
    lda ($C3),y
    bcc vec_put             ; (always)
vec_get:
    lda $0314,y
vec_put:
    sta $0314,y             ; (one of the two only puts back what it read)
    sta ($C3),y
    dey
    bpl vec_loop
    rts

; MEMTOP / MEMBOT: C set reads the pointer into X/Y, C clear sets it
.org $FE25
do_memtop:
    bcc mt_set
    ldx $0283               ; (a program may point the STOP vector here, at
    ldy $0284               ; $FE27: Y last, so Z is clear)
mt_set:                     ; ($FE2D)
    sty $0284
    stx $0283
    rts

do_membot:
    bcc mb_set
    ldx $0281
    ldy $0282
mb_set:
    sty $0282
    stx $0281
    rts


.org $E716
; screen editor: output the character in A (in place, so above $E500: one
; game has its own code in the RAM up to $E3FF and calls CHROUT with the
; KERNAL's copy behind it)
scr_chrout:
    sta DATA
    pha
    txa
    pha
    tya
    pha
    ldx #0                  ; CHRIN starts a new line after any output
    stx CRSW
    lda DATA
    jsr chrout_screen
    pla
    tay
    pla
    tax
    pla
    cli                     ; (as stock leaves it: programs count on it)
    clc
    rts

.include "tape_file.asm"
.zp on
.include "../basic/math3.asm"
.zp on
.include "../basic/init.asm"
.zp on

.include "clock.asm"
; the screen code A in colour X at the cursor column of the line at PNT
.pin $EA13, put_cell
put_cell:
    tay
    lda #2                  ; the cursor flashes again two jiffies on
    sta BLNCT               ; ($EA16: programs come in with the code in Y)
    jmp pc_synced           ; ($EA18: the same, cursor count left alone)
.org $EA1C                  ; the code in A, USER already right
    jmp pc_store
pc_synced:
    jsr upd_cram
    tya
pc_store:
    pha
    txa                     ; colour first, then the character
    ldy PNTR
    sta (USER),y
    pla
    sta (PNT),y
    txa
    rts

; USER = the colour RAM line that matches PNT. Programs call it here after
; PLOT (cc65's conio does, as UPDCRAMPTR), so it is pinned.
.org $EA24
upd_cram:
    lda PNT
    sta USER
    lda PNT+1               ; $D800 + (PNT and $03FF): OR then AND keeps
    ora #$D8                ; bits 0-1 of the page
    and #$DB
    sta USER+1              ; (programs find $D8 in A, and X = 1 after HOME)
    rts

.org $EA31
irq_main:
    jsr do_udtim
    jsr cur_flash
    nop                     ; (a game has its IRQ vector on $EA38)
    jmp irq_motor
.org $EA60                  ; (a file loaded over the IRQ vector can leave it
    nop                     ; here until its last byte is in)
irq_motor:                  ; ($EA61: programs that keep the clock and the
    jsr tape_irq_motor      ; cursor themselves come in here)
    jmp irq_keys

; flash the cursor cell every 20 jiffies while BLNSW is 0
cur_flash:
    lda BLNSW
    bne cf_done
    dec BLNCT
    bne cf_done
    lda #20
    sta BLNCT
    lda BLNON
    eor #1
    sta BLNON
cf_flip:
    ldy PNTR
    lda (PNT),y
    sta GDBLN               ; (programs find the character under it here)
    eor #$80
    sta (PNT),y
cf_done:
    rts
; stop flashing and show the cell as it is
cur_off:
    lda #1
    sta BLNSW
    lsr BLNON               ; C = shown reversed (BLNON back to 0)
    bcs cf_flip
    rts

do_settmo:
    sta TIMEOUT
    rts

do_setlfs:
    sta LFN
    stx FA
    sty SA
    rts

do_setnam:
    sta FNLEN
    stx FNADR
    sty FNADR+1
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
.org $EA81
irq_exit:
    pla
    tay
    pla
    tax
    pla
    rti

; SCNKEY: scan the whole matrix; on a newly pressed key put its PETSCII code
; in the keyboard buffer ($0277, count in $C6, at most XMAX $0289 keys).
; Leaves SFDX/LSTX/SHFLAG set and $DC00 = $7F. Uses no BASIC zero page.
.org $EA87                  ; SCNKEY: programs call it here directly
scnkey_impl:
    ldy #0
    sty SHFLAG
    lda #64
    sta SFDX
    sty $DC00               ; all columns at once: mostly no key is down, and
    ldx $DC01               ; programs count on the interrupt being short then
    cpx #$FF                ; (and on their own KEYLOG running only for a key)
    bne scn_some
    sta LSTX
scn_col7:
    lda #$7F
    sta $DC00
    rts
scn_some:
    ldx #0
scn_col:
    lda cols,x
    sta $DC00
scn_settle:
    lda $DC01
    cmp $DC01
    bne scn_settle
    sec                     ; the row bits stay in A (an interrupt's scan
    ror a                   ; may come between), a 1 above them ends them
scn_row:
    bcs scn_next            ; bit high: key up
    sta KBTMP
    cpy #15                 ; left SHIFT
    beq scn_shift
    cpy #52                 ; right SHIFT
    beq scn_shift
    cpy #61                 ; C=
    beq scn_cbm
    cpy #58                 ; CTRL
    beq scn_ctrl
    sty SFDX
scn_next:
    iny
    cpy #65
    beq scn_end
    lsr a
    bne scn_row
    inx                     ; the 1 is out: next column
    bne scn_col             ; (always)
scn_shift:
    lda #1
    .byte $2C               ; (BIT abs: skips the next LDA)
scn_cbm:
    lda #2
    .byte $2C
scn_ctrl:
    lda #4
    ora SHFLAG
    sta SHFLAG
    lda KBTMP
    bne scn_next            ; (always: the 1 that ends the bits)
scn_end:
    lda #$7F                ; column 7 selected again (inline: the IRQ
    sta $DC00               ; stays as shallow on the stack as stock's)
    jmp (KEYLOG)            ; (programs hook this to filter keys)
scn_log:                    ; the default, at $EB48
    lda SHFLAG              ; SHIFT + C= pressed together: switch the
    cmp LSTSHF              ; character set, unless locked by CHR$(8)
    beq scn_keys
    sta LSTSHF
    cmp #3
    bne scn_keys
    bit MODE
    bmi scn_keys
    lda $D018
    eor #$02
    sta $D018
scn_keys:
    ldy SFDX
    ldx SHFLAG              ; CTRL over C= over SHIFT: the table 65 bytes
    cpx #4                  ; apart from keytab
    bcs scn_ctl_key
    lda scn_tlo,x           ; programs look keys up through this pointer
    sta KEYTAB              ; themselves after calling us
    lda scn_thi,x
    sta KEYTAB+1
    lda (KEYTAB),y
    cpy #64
    beq scn_idle
scn_have:                   ; A = the key's PETSCII code, 0 for none
    tay
    ldx SFDX
    cpx LSTX
    beq scn_same
    stx LSTX                ; a new key: typed now, repeats after 16 scans
    ldx #16
    stx DELAY
scn_put:                    ; (the code in Y)
    tya
    beq scn_none
scn_store:                  ; ($EB35) A into the keyboard buffer
    ldx NDX
    cpx XMAX
    bcs scn_none            ; buffer full: drop the key
    sta $0277,x
    inc NDX
scn_none:
    rts
; CTRL: a letter (and @ [ \ ] ^) gives its code - $40; digits and : ; =
; from the table; anything else nothing
scn_ctl_key:
    lda keytab,y
    cmp #$30
    bcc scn_cno
    cmp #$3E
    bcc scn_cdig
    cmp #$5F
    bcs scn_chigh
    and #$1F
    bpl scn_have            ; (always)
scn_cdig:
    tax
    lda ctrl_30+$FFD0,x     ; (ctrl_30 - $30)
    bne scn_have
scn_chigh:
    bne scn_cno
    lda #6                  ; CTRL and the left arrow, as stock
    bne scn_have            ; (always)
scn_cno:
    lda #0
    beq scn_have            ; (always)
scn_idle:
    sty LSTX
    rts
; the same key still down: it repeats every 4 scans once DELAY has run
; out, while the program keeps up (the buffer is empty)
scn_same:
    bit RPTFLG
    bmi scn_rpt
    bvs scn_none
    and #$7F                ; (with or without SHIFT)
    ldx #3
sr_find:
    cmp rpt_codes,x
    beq scn_rpt
    dex
    bpl sr_find
    rts
scn_rpt:
    lda DELAY
    beq sr_count
    dec DELAY
    bne scn_none
sr_count:
    dec KOUNT
    bne scn_none
    lda #4
    sta KOUNT
    lda NDX
    beq scn_put
    rts
rpt_codes:
    .byte $14,$20,$1D,$11   ; DEL, space, cursor right and down
.table
ctrl_30:                    ; CTRL with 0-9 : ; < =
    .byte $92,$90,$05,$1C,$9F,$9C,$1E,$1F,$9E,$12,$1B,$1D,$00,$1F
.pin $EB48, scn_log
.pin $EB3B, scn_col7
.org $E8D0                  ; (one game only needs it to return)
    rts

.table
cols:
    .byte $FE,$FD,$FB,$F7,$EF,$DF,$BF,$7F
    .byte $FF               ; none: "key" 64, no key, when a joystick in port 1
                            ; is up. So up types nothing, as on the stock ROM
.table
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
    .byte $14,$0D,$1D,$88,$85,$86,$87,$11
    .byte $33,$57,$41,$34,$5A,$53,$45,$01
    .byte $35,$52,$44,$36,$43,$46,$54,$58
    .byte $37,$59,$47,$38,$42,$48,$55,$56
    .byte $39,$49,$4A,$30,$4D,$4B,$4F,$4E
    .byte $2B,$50,$4C,$2D,$2E,$3A,$40,$2C
    .byte $5C,$2A,$3B,$13,$01,$3D,$5E,$2F
    .byte $31,$5F,$04,$32,$20,$02,$51,$03,$FF
; the same positions with SHIFT held
keytab_shift:
    .byte $94,$8D,$9D,$8C,$89,$8A,$8B,$91
    .byte $23,$D7,$C1,$24,$DA,$D3,$C5,$01
    .byte $25,$D2,$C4,$26,$C3,$C6,$D4,$D8
    .byte $27,$D9,$C7,$28,$C2,$C8,$D5,$D6
    .byte $29,$C9,$CA,$30,$CD,$CB,$CF,$CE
    .byte $DB,$D0,$CC,$DD,$3E,$5B,$BA,$3C
    .byte $A9,$C0,$5D,$93,$01,$3D,$DE,$3F
    .byte $21,$5F,$04,$22,$A0,$02,$D1,$83,$FF
; the same positions with C= held: the left-hand graphic on each key cap
; ($A0-$BF), colours 9-16 on 1-8 (User's Guide)
keytab_cbm:
    .byte $94,$8D,$9D,$8C,$89,$8A,$8B,$91
    .byte $96,$B3,$B0,$97,$AD,$AE,$B1,$01
    .byte $98,$B2,$AC,$99,$BC,$BB,$A3,$BD
    .byte $9A,$B7,$A5,$9B,$BF,$B4,$B8,$BE
    .byte $29,$A2,$B5,$30,$A7,$A1,$B9,$AA
    .byte $A6,$AF,$B6,$DC,$3E,$5B,$A4,$3C
    .byte $A8,$DF,$5D,$93,$01,$3D,$DE,$3F
    .byte $81,$5F,$04,$95,$A0,$02,$AB,$83,$FF

; low bytes of 40 * row. The high bytes come from LDTB1 (bits 0-1) and
; HIBASE, so the editor follows a screen moved with POKE 648. Programs read
; the table at its published address.
.pin $ECF0, linelo
linelo:
    .byte $00,$28,$50,$78,$A0,$C8,$F0,$18,$40,$68
    .byte $90,$B8,$E0,$08,$30,$58,$80,$A8,$D0,$F8
    .byte $20,$48,$70,$98,$C0

; CHROUT to the screen. Preserves A, X and Y (documented: no registers
; affected) and uses only the screen editor's own zero page, so callers'
; zero page (BASIC uses $02-$0A, $14/$15) is never touched.
chrout_screen:
    cmp #$0D
    beq ch_cr_far
    cmp #$8D
    bne ch_not_cr
ch_cr_far:
    jmp ch_cr
ch_not_cr:
    tax                     ; the characters first: they are what programs
    and #$7F                ; print most
    cmp #$20
    txa
    bcs ch_printable
    ldx QTSW                ; quote mode or pending inserts: control codes
    bne ch_quoted           ; are shown as reversed characters
    ldx INSRT
    beq ch_live
; quote mode / insert mode: $00-$1F show as reversed screen codes $80-$9F,
; $80-$9F as reversed $C0-$DF. DEL still deletes in quote mode, but not
; while inserts are pending.
ch_quoted:
    cmp #$14
    bne ch_q_ctl
    ldx INSRT
    beq ch_live
ch_q_ctl:
    cmp #$80
    bcs ch_q_high
    ora #$80
    bmi ch_store            ; (always)
ch_q_high:
    ora #$40
    bmi ch_store            ; (always)
ch_live:
    jsr ch_colour
    bpl ch_colour_set
    ldx #CTL_LAST
ch_ctl_find:
    cmp ctl_codes,x
    beq ch_ctl_go
ch_ctl_next:
    dex
    bpl ch_ctl_find
    rts                     ; the rest do nothing
.pin $E8CB, ch_colour
; set the text colour if A is a colour code; N set when it is not
ch_colour:
    ldx #15
ch_colour_find:
    cmp colour_codes,x
    beq ch_colour_got
    dex
    bpl ch_colour_find
    rts
ch_colour_got:
    stx COLOR               ; (the codes are in VIC colour order)
ch_colour_set:
    rts
ch_ctl_go:                  ; the handler's address - 1, then RTS to it
    lda ctl_hi,x
    pha
    lda ctl_lo,x
    pha
    rts
ch_printable:
    jsr kc_got              ; a quote turns quote mode over
    cmp #$FF                ; pi, also at $DE
    bne ch_not_pi
    lda #$DE
ch_not_pi:
    cmp #$80
    bcs ch_high
    cmp #$60
    bcs ch_60
    and #$3F                ; $20-$3F unchanged, $40-$5F -> $00-$1F
    bcc ch_put              ; (always)
ch_60:
    and #$5F                ; $60-$7F -> $40-$5F
    bcs ch_put              ; (always)
ch_high:
    and #$7F                ; $C0-$FE -> $40-$7E
    cmp #$40
    bcs ch_put
    ora #$40                ; $A0-$BF -> $60-$7F
ch_put:
    ldy RVS
    beq ch_store
    ora #$80
ch_store:
    ldy INSRT
    beq ch_store2
    dec INSRT
ch_store2:
    ldx COLOR               ; PNT as the caller may have set it; the colour
    jsr put_cell            ; line follows it
ch_right:
    inc PNTR
    lda PNTR
    cmp #40
    bcc ch_ret
ch_wrap:                    ; past column 39: the next row continues a
    ldx ROW                 ; logical line that starts on this one
    lda LDTB1,x             ; (N: this row starts one)
cw_go:
    php
    lda #0
    sta PNTR
    jsr ch_down
    ldx ROW
    lda LDTB1,x
    ora #$80
    plp
    bpl cw_set              ; this row was a continuation, or RETURN
    and #$7F
cw_set:
    sta LDTB1,x
    rts
ch_cr:                      ; RETURN: the next row starts a logical line
    lda #0
    sta RVS
    sta QTSW
    sta INSRT
    beq cw_go               ; (always; N clear)
ch_down:
    inc ROW
    lda ROW
    cmp #25
    bcc ch_line
    dec ROW
    jsr scroll_up
ch_line:
    jmp set_line_ptrs
ch_ret:
    rts
ch_rvs:
    txa                     ; (X = the code's place in ctl_codes: odd for on)
    and #1
    sta RVS
    rts
ch_left:
    lda PNTR
    beq ch_left_wrap
    dec PNTR
    rts
ch_left_wrap:
    lda ROW
    beq ch_ret
    lda #39
    sta PNTR
ch_up:
    lda ROW
    beq ch_ret
    dec ROW
    jmp set_line_ptrs
; DEL: step back and pull the rest of the line one place left
ch_del:
    lda PNTR
    beq ch_ret
    dec PNTR
    jsr set_line_ptrs
    ldy PNTR
ch_del_loop:
    iny
    cpy #40
    bcs ch_del_end
    lda (USER),y            ; colour first, then the character
    dey
    sta (USER),y
    iny
    lda (PNT),y
    dey
    sta (PNT),y
    iny
    bne ch_del_loop         ; (always)
ch_del_end:
    dey
    lda #$20
    sta (PNT),y
    rts

ch_case:
    txa                     ; (even for lower case)
    lsr a
    lda $D018
    ora #$02
    bcc ch_set
    and #$FD
ch_set:
    sta $D018
    rts
ch_lock:
    lda #$80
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
    ldy #39
    lda (PNT),y
    cmp #$20
    bne ch_ins_done
ch_ins_loop:
    cpy PNTR
    beq ch_ins_gap
    bcc ch_ins_done
    dey
    lda (USER),y            ; colour of the cell to the left, kept on the stack
    pha
    lda (PNT),y
    iny
    sta (PNT),y
    pla
    sta (USER),y
    dey
    bcs ch_ins_loop         ; (always: C from the CPY)
ch_ins_gap:
    inc INSRT
    lda #$20
    sta (PNT),y
    lda COLOR
    sta (USER),y
ch_ins_done:
    rts
; PNT ($D1) and USER ($F3) point at the cursor row's screen and colour line
set_line_ptrs:
    ldx ROW
slp_x:                      ; (row in X; X kept)
    lda linelo,x
    sta PNT
    lda LDTB1,x
    jsr scr_page
    sta PNT+1
    jmp upd_cram
; A = LDTB1's page bits -> the page in the screen at HIBASE
scr_page:
    and #$03
    ora HIBASE
    rts

; scroll the screen and colour RAM up one line; blank the bottom line
.pin $E8EA, scroll_up       ; (scroll up a line)
.org $E8F6                  ; (in place: programs that run a copy of the KERNAL
scroll_up:                  ; in RAM set the first row that moves in $E8F7)
    ldx #$FF
su_row:
    inx
    jsr slp_x
    lda linelo+1,x
    sta SCRTMP
    lda LDTB1+1,x
    jsr scr_page
    sta SCRTMP+1
    ldy #39
su_scr:
    lda (SCRTMP),y
    sta (PNT),y
    dey
    bpl su_scr
    lda SCRTMP+1
    ora #$D8
    and #$DB
    sta SCRTMP+1
    ldy #39
su_col:
    lda (SCRTMP),y
    sta (USER),y
    dey
    bpl su_col
    lda LDTB1+1,x           ; the "starts a line" bit moves up with it
    asl a                   ; (into C, then over this row's)
    lda LDTB1,x
    and #$03
    bcc su_link
    ora #$80
su_link:
    sta LDTB1,x
    cpx #23
    bne su_row
    inx
    lda LDTB1+24            ; the new bottom row starts a line
    ora #$80
    sta LDTB1+24
; blank row X in the current colour (X kept)
    jmp blank_row
.org $E9E2                  ; (just a return, see $A7A8 in basic.asm)
    rts
.org $E9F4                  ; (part of finding a row's address: a program
    ora HIBASE              ; comes in here with the page in A)
    sta PNT+1
    rts
.org $E9FF
blank_row:                  ; clear screen row X
    ldy #39
    jsr slp_x               ; ($EA01: the first Y + 1 columns)
br_loop:
    lda COLOR
    sta (USER),y
    lda #$20
    sta (PNT),y
    dey
    bpl br_loop
    rts

; editor control codes and their handlers
ctl_codes:
    .byte $14,$13,$93,$12,$92,$1D,$9D,$11,$91,$0D
    .byte $0E,$8E,$08,$09,$94,$8D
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
    .byte $90,$05,$1C,$9F,$9C,$1E,$1F,$9E
    .byte $81,$95,$96,$97,$98,$99,$9A,$9B

do_clr:
    lda HIBASE              ; every row starts a line; bits 0-1 = its page
    ora #$83
    tay
    lda #$E8                ; row 25 (at $03E8) only ends the table: it
    ldx #25                 ; "starts a line" too
clr_link:
    sty LDTB1,x
    sec
    sbc #40
    bcs clr_same
    dey
clr_same:
    dex
    bpl clr_link
    jmp clr_rows
clr_row:                    ; rows X to 0, then HOME
    jsr blank_row
    dex
    bpl clr_row
    jmp scr_home
; the rest of HOME: PNT and USER from the cursor row
home_row:
    lda #39                 ; (programs read the line length, $D5)
    sta LNMX
    jsr set_line_ptrs
    inx
    ldy LDTB1,x
    rts

; CINT: VIC-II to the text screen at $0400, editor state, clear screen
do_scinit:
    jsr $E518
; PAL or NTSC: the raster compare is line 311 (vic_init), which only a PAL
; VIC-II has: its flag in $D019 is up if that line has gone by since the
; registers were set (over a frame ago). $02A6 = 1 PAL, 0 NTSC; the jiffy
; timer is set for 60 Hz on that clock and started (programs that masked its
; interrupt count on CINT for that). Waiting for a raster line whose low
; byte is 0 (256 or 0) makes this end where stock does: some programs start
; their raster interrupts right after it.
pal_detect:
    lda #1
pd_wait:
    ldx $D012
    bne pd_wait
    and $D019
    sta $02A6
    jmp jiffy_timer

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
    sta KOUNT
    lda #<$EB48
    sta KEYLOG
    lda #>$EB48
    sta KEYLOG+1
    lda #0
    sta MODE                ; (SHIFT+C= may switch the character set)
    sta BLNON
    lda #12                 ; no flashing cursor until CHRIN waits for a key
    sta BLNSW
    sta BLNCT
    jmp do_clr

; output to the screen, input from the keyboard, and all VIC-II registers
; ($E5A0; the light-pen and collision registers ignore writes)
vic_regs:
    lda #0
    sta $99                 ; DFLTN
    lda #3
    sta $9A                 ; DFLTO
    ldx #$2F                ; ($E5A8; $E5AA with a smaller count in X)
vr_vic:
    lda vic_init+$FFFF,x
    dex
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
    stx $DC00
    lda $DC0D
    lda $DD0D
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
    stx $DD03
    stx $DC03               ; port B (keyboard rows) all inputs
    dex                     ; ($FF stays in X: programs use it)
    stx $DC02               ; port A (keyboard columns) all outputs
    jmp io_port
.org $FDD5                  ; (the 6510 port and the jiffy timer alone; a game
io_port:                    ; patches the value at $FDD6 in a copy in RAM)
    lda #$E7                ; port value first: setting the DDR first would
    sta $01                 ; drive 0s and bank the KERNAL out under us
    lda #$2F
    sta $00
    jmp jiffy_timer

; RAMTAS: clear zero page, pages 2 and 3; set the tape buffer pointer,
; MEMBOT ($0800) and MEMTOP ($A000) and the screen page
do_ramtas:
    lda #0
    tax
rt_clear:
    sta $0300,x
    sta $0200,x
    sta $0002,x             ; ($0000/$0001 are the 6510 port: keep them)
    inx
    bne rt_clear
    ldx #$3C
    stx $B2
    ldx #$03
    stx $B3
; the top of BASIC's RAM: the first page from $0800 on that does not hold what
; is written to it ($8000 with a cartridge there), or $A000 (BASIC ROM). One
; byte of each page tells RAM from ROM; the byte is put back
    tay                     ; (Y = 0, and $C1 was cleared above)
    ldx #$07
    stx $C2
rt_page:
    inc $C2
    ldx $C2
    cpx #$A0
    bcs rt_top
    lda ($C1),y
    tax
    eor #$FF
    sta ($C1),y
    cmp ($C1),y
    bne rt_top
    txa
    sta ($C1),y
    bcs rt_page             ; (always: C set by the equal CMP)
rt_top:
    tya
    tax
    ldy $C2
; MEMTOP = X/Y, MEMBOT's page $08 and the screen page $04; C clear
mem_bounds:
    lda #$08
    sta $0282
    lda #$04
    sta $0288
    clc
    jmp do_memtop

; Where autostart cartridges enter the start-up code instead of using the
; jump table (they set the machine up themselves, so reset does not). The
; addresses are published in memory maps; what each entry sets was checked
; against the stock ROM as a black box (case_cart_start_entries).
.pin $FD50, do_ramtas
; RAMTAS after its RAM test, top of memory in X/Y: called at $FD8C and $FD8D
.org $FD8C
    nop
    jmp mem_bounds
.pin $FD15, do_restor
.pin $FF5B, do_scinit
.pin $FF5E, pal_detect      ; CINT after the screen: PAL/NTSC and the jiffy timer
.org $E518                  ; CINT's screen part; the jiffy timer goes on as it
    jsr vic_regs            ; was: the Serpentine cartridge counts on that
    jmp scr_init            ; ($E51B: the same without the VIC-II registers)
.pin $E536, scr_colour      ; the same with the text colour in A
.pin $E5A0, vic_regs
; the tape and disk messages, as programs' own loaders print them
.pin $F5AF, t_srch
.pin $F5D2, t_lmsg
.pin $E453, init_vec      ; BASIC vectors $0300-$030B
.pin $E3BF, init_ram      ; BASIC's zero page and memory bounds
; the banner and an empty program, once there is room for one. (Cartridges
; over $A000-$BFFF call this too and wait at $A408 to take over.)
cold_msg:
    lda TXTTAB
    ldy TXTTAB+1
    jsr $A408
cold_blank:
    lda #$20                ; the blank before the number of free bytes, which
    sta $FF                 ; stock's banner prints (a loader takes SP from it)
    jmp B_init_msg
.pin $E422, cold_msg

; --- jump table: address-for-address identical to the documented KERNAL table ---
.include "rs232.asm"
.include "iec.asm"
.include "tape.asm"
.zp on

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
    tya
    pha
    txa
    pha
    jsr kc_main
kc_regs:                    ; X and Y as they were
    sta SCRTMP
    pla
    tax
    pla
    tay
    lda SCRTMP
    clc
    rts
.pin $E628, kc_reread
kc_reread:
    lda LXSP+1
    sta PNTR
.pin $E63A, kc_more
kc_more:
    jsr kc_next
    jmp kc_regs
kc_main:
    lda CRSW
    bne kc_next
    lda ROW
    sta LXSP
    lda PNTR
    sta LXSP+1
kc_key:
    jsr set_line_ptrs
    lda #0
    sta BLNSW
kc_wait:
    lda NDX
    beq kc_wait
    sei
    jsr cur_off
    jsr kbd_getin           ; (lets interrupts in again)
    cmp #$83                ; SHIFT + RUN/STOP: as if LOAD and RUN were typed
    bne kc_typed
kc_run:
    ldx #9
    stx NDX
kc_put:
    lda run_keys+$FFFF,x    ; (run_keys - 1)
    sta $0276,x
    dex
    bne kc_put
    jmp kc_wait
kc_typed:
    cmp #$0D
    beq kc_ret
    jsr chrout_screen
    jmp kc_key
kc_ret:
    ldx ROW
    lda LDTB1,x
    bmi kc_first
    dex                     ; a continuation row: the line starts above
kc_first:
    stx ROW
    jsr set_line_ptrs
    ldy #39
    lda LDTB1+1,x
    bmi kc_trim
    ldy #79                 ; two rows
    inc ROW
kc_trim:                    ; without the trailing spaces
    lda (PNT),y
    cmp #$20
    bne kc_end
    dey
    bpl kc_trim
kc_end:
    iny
    sty INDX
    ldy #0
    cpx LXSP
    bne kc_col
    ldy LXSP+1
kc_col:
    sty PNTR                ; PNTR is the read index meanwhile
    lda #0
    sta QTSW
    inc CRSW
kc_next:
    ldy PNTR
    cpy INDX
    bcs kc_done
    lda (PNT),y
    inc PNTR
    sta SCRTMP
    and #$7F                ; screen code -> PETSCII
    cmp #$60
    bcc kc_lt60
    adc #$3F                ; $60-$7F -> $A0-$BF (C set: + $40)
    bne kc_got
kc_lt60:
    cmp #$40
    bcc kc_lt40
    ora #$80                ; $40-$5F -> $C0-$DF
    bne kc_q
kc_lt40:
    cmp #$20
    bcs kc_got              ; $20-$3F as they are
    ora #$40                ; $00-$1F -> $40-$5F
kc_q:                       ; reversed inside quotes: a control code
    bit SCRTMP
    bpl kc_got
    ldx QTSW
    beq kc_got
    eor #$40                ; -> $00-$1F or $80-$9F
kc_got:
    cmp #$22
    bne kc_out
    pha
    lda QTSW
    eor #1
    sta QTSW
    pla
kc_out:
    cmp #$DE                ; pi reads as $FF, the code BASIC knows it by
    bne kc_nopi
    lda #$FF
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

.org $FE43
nmi_entry:
    sei
    jmp ($0318)

; default NMI handler ($0318): RS-232 sources (nmi_rs, below); anything
; else is the RESTORE key
nmi_handler:
    pha
    txa
    pha
    tya
    pha
nmi_source:                 ; ($FE51, for handlers that saved A/X/Y already)
    lda $DD0D               ; reading acknowledges CIA 2
    and ENABL
    bne nmi_rs
    lda ENABL               ; a source that RS-232 has not turned on comes once
    eor #$7F                ; and is then masked: Zulu looks at its timer's flag
    sta $DD0D               ; from the IRQ instead
; RESTORE: an autostart cartridge gets it through
; ($8002); otherwise, with RUN/STOP held, the machine warm starts: vectors,
; I/O and screen set up again, then BASIC's warm start ($A002), which keeps
; the program and variables. RESTORE alone does nothing.
    jsr cart_check
    bne nr_nocart
    jmp ($8002)
nr_nocart:
    jsr stop_row            ; RUN/STOP: column 7, row 7, and nothing else
    cmp #$7F
    bne nmi_done
    lda #0                  ; the STOP keypress is not input
    sta NDX
; BRK (and RUN/STOP + RESTORE): warm start
brk_handler:
warm_start:                 ; ($032E) the same warm start
    jsr do_restor
    jsr do_ioinit
    jsr do_scinit
    cli
    jmp ($A002)
; NMI with an RS-232 source; A = the sources
nmi_rs:
    pha
    lsr a
    bcc nmi_no_tx
    jsr rs_tx_bit
nmi_no_tx:
    pla
    pha
    and #$02
    beq nmi_no_rx
    jsr rs_rx_bit
nmi_no_rx:
    pla
    and #$10
    beq nmi_done
    jsr rs_rx_start
nmi_done:
    jmp irq_exit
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
.org $F6ED
do_stop:                    ; Z set when RUN/STOP is down
    lda $91
    cmp #$7F
    bne stop_ret
    jsr do_clrchn
    sta NDX                 ; (CLRCHN ends with A = 0)
    cmp NDX                 ; Z set, and C as the test above leaves it
stop_ret:
    rts
.org $F6FB
    lda #1
    .byte $D0, $05          ; bne $F704 (from $F6FE on: ORA 0, then the LDA)
    .byte 0
    lda #2
    sec
    nop
    rts
.org $F602
    lda #1
    rts

; the standard interrupt exit again, at the address programs end their own
; handlers with (and point the NMI vector at its RTI, $FEC1)
.org $FEBC
nmi_exit:
    pla
    tay
    pla
    tax
    pla
    rti

; the routines behind the RAM vectors, where memory maps put them: programs
; jump to them, and patch or compare the vectors
.pin $F34A, do_open
.pin $F291, do_close
.pin $F20E, do_chkin
.pin $F250, do_chkout
.pin $F333, do_clrchn
.pin $F157, do_chrin
.pin $F1CA, do_chrout
.pin $F32F, do_clall
.pin $F49E, load_go
.pin $F4A5, do_load
.pin $F5DD, save_go
.pin $F5ED, do_save
.pin $FE66, brk_handler
; Reset. Programs and cartridges come in at each step after the cartridge
; check ($FCEF-$FCFE), and some read the addresses in the JSRs to call them,
; so the steps sit where they expect them and call the published addresses.
.org $FCE2
reset:
    sei
    ldx #$FF
    txs
    cld
    jsr cart_check
    bne no_cart
    jmp ($8000)             ; autostart cartridge: it initialises the machine itself
no_cart:
    sty $D016               ; ($FCEF; cart_check leaves 0-4 in Y)
    jsr $FDA3               ; ($FCF2) IOINIT
    jsr $FD50               ; ($FCF5) RAMTAS
    jsr $FD15               ; ($FCF8) RESTOR
    jsr $FF5B               ; ($FCFB) CINT
    cli                     ; I/O, RAM and vectors are set up: let the jiffy IRQ run
    jmp ($A000)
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
    ldy $030E
    ldx $030D
    lda $030F
    pha
    lda $030C
    plp
    jmp (LINNUM)
.org $E147
sys_back:
    php
    sty $030E
    stx $030D
    sta $030C
    pla
    sta $030F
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
    jsr init_vec
    jsr $E3BF
    jsr cold_blank
    ldx #$FB                ; ($E39D)
    txs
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
    .byte $E6, $7A, $D0, $02, $E6, $7B
    .byte $AD, $00, $02
    .byte $C9, $3A, $B0, $0A, $C9, $20, $F0, $EF
    .byte $18, $69, $D0, $38, $E9, $D0
    .byte $60
    .byte $80, $4F, $C7, $52, $58   ; RND's first seed ($8B-$8F)
.org $E388
cold_ready:
    jmp B_ready
.pin $E37B, B_warm
.org $E37E                  ; (tape loaders come in here)
    jmp B_warm
.pin $E38B, B_err_def       ; the default of the vector $0300
; the serial bus lines, for programs with their own transfer code
.pin $E1D4, lsv_params
.pin $E17A, lsv_loaded
.pin $E16F, B_lsv_run       ; (compiled BASIC programs come in here,
.pin $E25A, B_nam_str       ; with OPEN's name as a string in FAC here
.pin $E12A, B_do_sys        ; and with SYS here)
.org $E260                  ; (a disk protection opens a buffer with the name
    .byte $23               ; at this address: "#")
.pin $F750, t_hname
.pin $F8D3, stop_ret        ; (a loader's STOP vector ends here: Z as it is)
.pin $ED09, iec_talk        ; the serial routines behind the jump table (fast
.pin $ED0C, iec_listen      ; loaders call them directly)
.pin $EDB9, do_second
.pin $EDC7, do_tksa
.pin $EDDD, iec_ciout
.pin $EDEF, iec_untlk
.pin $EDFE, iec_unlsn
.pin $EE13, iec_acptr
.pin $EE85, clk_hi          ; release CLK
.pin $EE8E, clk_lo
.pin $EE97, data_hi         ; release DATA
.pin $EEA0, data_lo
.pin $EEA9, lines_in        ; C = DATA, N = CLK
.pin $EEB3, delay_1ms

; default IRQ handler at the standard chained address
; hardware IRQ enters here via $FFFE: preserve A/X/Y, check BRK flag in the
; stacked status byte, dispatch through ($0316) for BRK or ($0314) for IRQ
.org $FF48
irq_entry:
    pha
    txa
    pha
    tya
    pha
    tsx
    lda $0104,x
    and #$10
    bne brk_dispatch
    jmp ($0314)
brk_dispatch:
    jmp ($0316)

; GETIN (keyboard): A = next key from the buffer or 0 if empty. The buffer
; is a queue at $0277 with its length in $C6, so programs that poke keys
; into it (documented practice) are served in order.
kbd_getin:
    lda NDX
    beq getin_ret           ; (A = 0)
kbd_getkey:
    sei
    ldy $0277               ; (programs find the key in Y too)
    ldx #0                  ; the rest of the queue moves up one
getin_shift:
    inx
    lda $0277,x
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
.org $FF80
    .byte $03        ; KERNAL version byte, revision 3
.org $FF81
CINT:   jmp do_scinit
IOINIT: jmp do_ioinit
RAMTAS: jmp do_ramtas
RESTOR: jmp do_restor
VECTOR: jmp do_vector
SETMSG: jmp do_setmsg
SECOND: jmp do_second
TKSA:   jmp do_tksa
MEMTOP: jmp do_memtop
MEMBOT: jmp do_membot
SCNKEY: jmp scnkey_impl
SETTMO: jmp do_settmo
ACPTR:  jmp iec_acptr
CIOUT:  jmp iec_ciout
UNTLK:  jmp iec_untlk
UNLSN:  jmp iec_unlsn
LISTEN: jmp iec_listen
TALK:   jmp iec_talk
READST: jmp do_readst
SETLFS: jmp do_setlfs
SETNAM: jmp do_setnam
OPEN:   jmp ($031A)
CLOSE:  jmp ($031C)
CHKIN:  jmp ($031E)
CHKOUT: jmp ($0320)
CLRCHN: jmp ($0322)
CHRIN:  jmp ($0324)
CHROUT: jmp ($0326)
LOAD:   jmp load_go
SAVE:   jmp save_go
SETTIM: jmp do_settim
RDTIM:  jmp do_rdtim
STOP:   jmp ($0328)
GETIN:  jmp ($032A)
CLALL:  jmp ($032C)
UDTIM:  jmp do_udtim
SCREEN: jmp do_screen
PLOT:   jmp do_plot
IOBASE: jmp do_iobase

.org $FFFA
    .word nmi_entry
    .word reset
    .word irq_entry
