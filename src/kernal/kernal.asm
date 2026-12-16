; Clean-room C64 KERNAL skeleton (M1). Written from documented behaviour only.

PNTR   = $D3
NDX    = $C6
SFDX   = $CB        ; matrix index of the key down now, 64 = none
LSTX   = $C5        ; matrix index seen on the previous scan
SHFLAG = $028D      ; bit 0 SHIFT, bit 1 C=, bit 2 CTRL
KBTMP  = $F5        ; keyboard scan scratch (row bits, row count)
KBCNT  = $F6
ROW    = $D6        ; TBLX, cursor row
PNT    = $D1        ; $D1/$D2 start of the cursor's screen line
USER   = $F3        ; $F3/$F4 start of the cursor's colour line
SCRTMP = $AC        ; $AC/$AD scratch pointer for scrolling
DATA   = $D7        ; last character through CHROUT
RVS    = $C7        ; reverse-on flag
QTSW   = $D4
INSRT  = $D8
CRSW   = $D0        ; nonzero: CHRIN is handing out a line read from the screen
INDX   = $C8        ; end (exclusive) of that line
LXSP   = $C9        ; $C9 row / $CA column where keyboard input began
BLNSW  = $CC        ; 0: the cursor flashes
BLNCT  = $CD        ; jiffies to the next flash
BLNON  = $CF        ; nonzero: the cursor cell is shown reversed now
LDTB1  = $D9        ; $D9-$F2: per row, bit 7 set when it starts a logical line
COLOR  = $0286      ; current text colour
MODE   = $0291      ; bit 7 set: SHIFT+C= may not switch the character set
LSTSHF = $028E      ; SHFLAG on the previous scan
CTL_LAST = 15       ; last index in ctl_codes
XMAX   = $0289      ; keyboard buffer size
.include "defs.asm"
.zp on                  ; zero-page operands (tape and IEC code below keep absolute)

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
fp_from_ay_sx = B_fp_from_ay_sx
fp_argfac = B_fp_argfac
chknum = B_chknum
illq_err = B_illq_err
ev_loop = B_ev_loop
fc_one = B_fc_one
fc_half = B_fc_half
basic_error = B_basic_error
ERR_DIV0 = 20

.org $E000

reset:
    sei
    ldx #$FF
    txs
    cld
    ldy #0
cart_loop:
    lda $8004,y
    cmp cart_sig,y
    bne no_cart
    iny
    cpy #5
    bne cart_loop
    jmp ($8000)         ; autostart cartridge: it initialises the machine itself
no_cart:
    jsr do_ioinit
    jsr do_ramtas
    jsr do_restor
    jsr do_scinit
    cli                 ; I/O, RAM and vectors are set up: let the jiffy IRQ run
    jmp ($A000)
cart_sig:                   ; "CBM80" as cartridges carry it: the letters
    .byte $C3,$C2,$CD,$38,$30   ; with bit 7 set (PETSCII), then "80"

.include "../basic/math.asm"
.zp on
; BASIC statements that did not fit in BASIC's 8K (they use BASIC's names:
; the import above makes them visible here)
.zp on
.include "../basic/array.asm"
.include "../basic/strfn.asm"
.include "../basic/fileio.asm"
.zp on

; Internal entry points that programs call directly. The addresses are a
; published interface (memory maps list them); the routines are ours.
.org $E544
scr_cls:                    ; clear the screen and home the cursor
    jsr do_clr
    jmp set_line_ptrs
.org $E566
scr_home:                   ; cursor to row 0, column 0
    lda #0
    sta PNTR
    sta ROW
    jmp set_line_ptrs
.include "../basic/math2.asm"
.zp on
.zp on
.include "../basic/get.asm"
.zp on

.org $E716
scr_out:                    ; screen editor: output the character in A
    jmp scr_chrout

.zp off
.include "tape_file.asm"
.zp on
.include "../basic/math3.asm"
.zp on
.zp on
.include "../basic/on.asm"
.zp on

.org $EA31
irq_main:
    jsr do_udtim
    jsr tape_irq_motor
    jsr cur_flash
    jsr scnkey_impl
    lda $DC0D           ; acknowledge the CIA 1 timer interrupt
    jmp irq_exit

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

; acknowledge CIA 1 and leave the interrupt: three bytes that fall
; through into the standard exit below
.org $EA7E
irq_ack_exit:
    lda $DC0D
; standard exit: restore Y/X/A, RTI
.org $EA81
irq_exit:
    pla
    tay
    pla
    tax
    pla
    rti

cols:
    .byte $FE,$FD,$FB,$F7,$EF,$DF,$BF,$7F
; PETSCII for each matrix position, index = column*8 + row (column = the
; $DC00 bit driven low, row = the $DC01 bit read low). 0 = no character
; (SHIFT, C=, CTRL). Matrix positions are from the Programmer's Reference Guide.
keytab:
    .byte $14,$0D,$1D,$88,$85,$86,$87,$11
    .byte $33,$57,$41,$34,$5A,$53,$45,$00
    .byte $35,$52,$44,$36,$43,$46,$54,$58
    .byte $37,$59,$47,$38,$42,$48,$55,$56
    .byte $39,$49,$4A,$30,$4D,$4B,$4F,$4E
    .byte $2B,$50,$4C,$2D,$2E,$3A,$40,$2C
    .byte $5C,$2A,$3B,$13,$00,$3D,$5E,$2F
    .byte $31,$5F,$00,$32,$20,$00,$51,$03
; the same positions with SHIFT held
keytab_shift:
    .byte $94,$8D,$9D,$8C,$89,$8A,$8B,$91
    .byte $23,$D7,$C1,$24,$DA,$D3,$C5,$00
    .byte $25,$D2,$C4,$26,$C3,$C6,$D4,$D8
    .byte $27,$D9,$C7,$28,$C2,$C8,$D5,$D6
    .byte $29,$C9,$CA,$30,$CD,$CB,$CF,$CE
    .byte $DB,$D0,$CC,$DD,$3E,$5B,$BA,$3C
    .byte $A9,$C0,$5D,$93,$00,$3D,$DE,$3F
    .byte $21,$5F,$00,$22,$A0,$00,$D1,$83
; the same positions with C= held: the left-hand graphic on each key cap
; ($A0-$BF), colours 9-16 on 1-8 (User's Guide)
keytab_cbm:
    .byte $94,$8D,$9D,$8C,$89,$8A,$8B,$91
    .byte $96,$B3,$B0,$97,$AD,$AE,$B1,$00
    .byte $98,$B2,$AC,$99,$BC,$BB,$A3,$BD
    .byte $9A,$B7,$A5,$9B,$BF,$B4,$B8,$BE
    .byte $29,$A2,$B5,$30,$A7,$A1,$B9,$AA
    .byte $A6,$AF,$B6,$DC,$3E,$5B,$A4,$3C
    .byte $A8,$DF,$5D,$93,$00,$3D,$DE,$3F
    .byte $81,$5F,$00,$95,$A0,$00,$AB,$83
; with CTRL held: colours 1-8 on 1-8, RVS ON/OFF on 9/0, letters give
; control codes $01-$1A; 0 = nothing
keytab_ctrl:
    .byte $00,$00,$00,$00,$00,$00,$00,$00
    .byte $1C,$17,$01,$9F,$1A,$13,$05,$00
    .byte $9C,$12,$04,$1E,$03,$06,$14,$18
    .byte $1F,$19,$07,$9E,$02,$08,$15,$16
    .byte $12,$09,$0A,$92,$0D,$0B,$0F,$0E
    .byte $00,$10,$0C,$00,$00,$1B,$00,$00
    .byte $1C,$00,$1D,$00,$00,$1F,$1E,$00
    .byte $90,$00,$00,$05,$00,$00,$11,$00

; SCNKEY: scan the whole matrix; on a newly pressed key put its PETSCII code
; in the keyboard buffer ($0277, count in $C6, at most XMAX $0289 keys).
; Leaves SFDX/LSTX/SHFLAG set and $DC00 = $7F. Uses no BASIC zero page.
scnkey_impl:
    lda #0
    sta SHFLAG
    lda #64
    sta SFDX
    ldx #0
    ldy #0
scn_col:
    lda cols,x
    sta $DC00
scn_settle:
    lda $DC01
    cmp $DC01
    bne scn_settle
    sta KBTMP
    lda #8
    sta KBCNT
scn_row:
    lsr KBTMP
    bcs scn_next            ; bit high: key up
    cpy #15                 ; left SHIFT
    beq scn_shift
    cpy #52                 ; right SHIFT
    beq scn_shift
    cpy #61                 ; C=
    beq scn_cbm
    cpy #58                 ; CTRL
    beq scn_ctrl
    sty SFDX
    jmp scn_next
scn_shift:
    lda #1
    bne scn_mod
scn_cbm:
    lda #2
    bne scn_mod
scn_ctrl:
    lda #4
scn_mod:
    ora SHFLAG
    sta SHFLAG
scn_next:
    iny
    dec KBCNT
    bne scn_row
    inx
    cpx #8
    bne scn_col
    lda #$7F
    sta $DC00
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
    cpy LSTX
    beq scn_none            ; same key still down (or still none)
    sty LSTX
    cpy #64
    beq scn_none
    lda SHFLAG
    cmp #4
    bcc scn_not_ctrl
    lda keytab_ctrl,y
    jmp scn_have
scn_not_ctrl:
    cmp #2
    bcc scn_not_cbm
    lda keytab_cbm,y
    jmp scn_have
scn_not_cbm:
    lsr a
    bcc scn_plain
    lda keytab_shift,y
    jmp scn_have
scn_plain:
    lda keytab,y
scn_have:
    beq scn_none
    ldx NDX
    cpx $0289
    bcs scn_none            ; buffer full: drop the key
    sta $0277,x
    inc NDX
scn_none:
    rts

; GETIN (keyboard): A = next key from the buffer or 0 if empty. The buffer
; is a queue at $0277 with its length in $C6, so programs that poke keys
; into it (documented practice) are served in order.
kbd_getin:
    lda NDX
    beq getin_empty
    sei
    lda $0277
    pha
    ldx #0                  ; the rest of the queue moves up one
getin_shift:
    lda $0278,x
    sta $0277,x
    inx
    cpx NDX
    bcc getin_shift
    dec NDX                 ; last, so a program that fills an empty queue
    pla                     ; never sees it empty too early
    cli
    clc
    rts
getin_empty:
    lda #0
    clc
    rts

; start of each screen line at $0400 + 40 * row (the high bytes were wrong
; from row 7 on, so row 7 landed on row 0 column 24)
linelo:
    .byte $00,$28,$50,$78,$A0,$C8,$F0,$18,$40,$68
    .byte $90,$B8,$E0,$08,$30,$58,$80,$A8,$D0,$F8
    .byte $20,$48,$70,$98,$C0
linehi:
    .byte $04,$04,$04,$04,$04,$04,$04,$05,$05,$05
    .byte $05,$05,$05,$06,$06,$06,$06,$06,$06,$06
    .byte $07,$07,$07,$07,$07

; CHROUT to the screen. Preserves A, X and Y (documented: no registers
; affected) and uses only the screen editor's own zero page, so callers'
; zero page (BASIC uses $02-$0A, $14/$15) is never touched.
scr_chrout:
    sta DATA
    pha
    txa
    pha
    tya
    pha
    lda DATA
    jsr chrout_screen
    pla
    tay
    pla
    tax
    pla
    clc
    rts

chrout_screen:
    cmp #$0D
    beq ch_cr_far
    cmp #$8D
    bne ch_not_cr
ch_cr_far:
    jmp ch_cr
ch_not_cr:
    ldx QTSW                ; quote mode or pending inserts: control codes
    bne ch_quoted           ; are shown as reversed characters
    ldx INSRT
    beq ch_live
; quote mode / insert mode: $00-$1F show as reversed screen codes $80-$9F,
; $80-$9F as reversed $C0-$DF (PETSCII code minus $40). DEL still deletes
; in quote mode, but not while inserts are pending.
ch_quoted:
    cmp #$14
    bne ch_q_ctl
    ldx INSRT
    beq ch_live
ch_q_ctl:
    cmp #$20
    bcc ch_q_low
    cmp #$80
    bcc ch_q_print
    cmp #$A0
    bcs ch_q_print
    and #$7F
    ora #$C0                ; $80-$9F -> $C0-$DF
    jmp ch_store
ch_q_low:
    ora #$80
    jmp ch_store
ch_q_print:
    jmp ch_printable
ch_live:
    ldx #15
ch_colour_find:
    cmp colour_codes,x
    bne ch_colour_next
    lda colour_values,x
    sta COLOR
    rts
ch_colour_next:
    dex
    bpl ch_colour_find
    ldx #CTL_LAST
ch_ctl_find:
    cmp ctl_codes,x
    bne ch_ctl_next
    jmp ch_ctl_go
ch_ctl_next:
    dex
    bpl ch_ctl_find
    bmi ch_printable        ; always (X wrapped to $FF)
ch_ret_near:
    rts
ch_printable:
    cmp #$20
    bcc ch_ret_near
    cmp #$22
    bne ch_not_quote
    pha
    lda QTSW
    eor #1
    sta QTSW
    pla
ch_not_quote:
    cmp #$80
    bcc ch_low
    cmp #$A0
    bcc ch_ret_near         ; other $80-$9F control codes: ignored
    cmp #$FF
    beq ch_pi
    cmp #$C0
    bcs ch_c0
    sbc #$3F                ; $A0-$BF -> $60-$7F (carry clear: subtract $40)
    jmp ch_put
ch_c0:
    and #$7F                ; $C0-$FE -> $40-$7E
    jmp ch_put
ch_pi:
    lda #$5E
    jmp ch_put
ch_low:
    cmp #$40
    bcc ch_put              ; $20-$3F unchanged
    cmp #$60
    bcs ch_60
    and #$3F                ; $40-$5F -> $00-$1F
    jmp ch_put
ch_60:
    and #$5F                ; $60-$7F -> $40-$5F
ch_put:
    ldy RVS
    beq ch_store
    ora #$80
ch_store:
    ldy INSRT
    beq ch_store2
    dec INSRT
ch_store2:
    pha
    jsr set_line_ptrs
    pla
    ldy PNTR
    sta (PNT),y
    lda COLOR
    sta (USER),y
ch_right:
    inc PNTR
    lda PNTR
    cmp #40
    bcc ch_ret
ch_wrap:                    ; past column 39: the next row continues a
    lda #0                  ; logical line that starts on this one
    sta PNTR
    ldx ROW
    lda LDTB1,x
    php
    jsr ch_down
    ldx ROW
    lda LDTB1,x
    ora #$80
    plp
    bpl cw_set              ; this row was already a continuation
    and #$7F
cw_set:
    sta LDTB1,x
    rts
ch_cr:                      ; RETURN: the next row starts a logical line
    lda #0
    sta PNTR
    sta RVS
    sta QTSW
    sta INSRT
    jsr ch_down
    ldx ROW
    lda LDTB1,x
    ora #$80
    sta LDTB1,x
    rts
ch_down:
    inc ROW
    lda ROW
    cmp #25
    bcc ch_ret
    lda #24
    sta ROW
    jmp scroll_up
ch_ret:
    rts
ch_ctl_go:
    txa
    asl a
    tax
    lda ctl_addr,x
    sta SCRTMP
    lda ctl_addr+1,x
    sta SCRTMP+1
    jmp (SCRTMP)
ch_rvs_on:
    lda #1
    sta RVS
    rts
ch_rvs_off:
    lda #0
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
    rts
ch_clear:
    jmp do_clr
ch_home:
    lda #0
    sta PNTR
    sta ROW
    rts
; DEL: step back and pull the rest of the line one place left
ch_del:
    lda PNTR
    beq ch_ret
    dec PNTR
    jsr set_line_ptrs
    ldx PNTR                ; X = destination column, Y = source column
ch_del_loop:
    txa
    tay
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
    inx
    bne ch_del_loop
ch_del_end:
    txa
    tay
    lda #$20
    sta (PNT),y
    rts

ch_lower:
    lda $D018
    ora #$02
    sta $D018
    rts
ch_upper:
    lda $D018
    and #$FD
    sta $D018
    rts
ch_lock:
    lda #$80
    sta MODE
    rts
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
    jmp ch_ins_loop
ch_ins_gap:
    lda #$20
    sta (PNT),y
    lda COLOR
    sta (USER),y
    inc INSRT
ch_ins_done:
    rts
; PNT ($D1) and USER ($F3) point at the cursor row's screen and colour line
set_line_ptrs:
    ldx ROW
    lda linelo,x
    sta PNT
    sta USER
    lda linehi,x
    sta PNT+1
    clc
    adc #$D4                ; $04xx -> $D8xx
    sta USER+1
    rts

; scroll the screen and colour RAM up one line; blank the bottom line
scroll_up:
    ldx #0
su_row:
    lda linelo,x
    sta PNT
    sta USER
    lda linehi,x
    sta PNT+1
    clc
    adc #$D4
    sta USER+1
    lda linelo+1,x
    sta SCRTMP
    lda linehi+1,x
    sta SCRTMP+1
    ldy #39
su_scr:
    lda (SCRTMP),y
    sta (PNT),y
    dey
    bpl su_scr
    lda SCRTMP+1
    clc
    adc #$D4
    sta SCRTMP+1
    ldy #39
su_col:
    lda (SCRTMP),y
    sta (USER),y
    dey
    bpl su_col
    lda LDTB1+1,x
    and #$80
    ora linehi,x
    sta LDTB1,x
    inx
    cpx #24
    bne su_row
    lda #$87                ; the new bottom row starts a line ($07C0)
    sta LDTB1+24
    ldy #39
su_blank:
    lda #$20
    sta $07C0,y
    lda COLOR
    sta $DBC0,y
    dey
    bpl su_blank
    rts

; editor control codes and their handlers
ctl_codes:
    .byte $14,$13,$93,$12,$92,$1D,$9D,$11,$91,$0D
    .byte $0E,$8E,$08,$09,$94,$8D
ctl_addr:
    .word ch_del, ch_home, ch_clear, ch_rvs_on, ch_rvs_off
    .word ch_right, ch_left, ch_down, ch_up, ch_cr
    .word ch_lower, ch_upper, ch_lock, ch_unlock, ch_insert, ch_cr

; PETSCII colour codes and the VIC colour each selects (PRG colour table)
colour_codes:
    .byte $90,$05,$1C,$9F,$9C,$1E,$1F,$9E
    .byte $81,$95,$96,$97,$98,$99,$9A,$9B
colour_values:
    .byte $00,$01,$02,$03,$04,$05,$06,$07
    .byte $08,$09,$0A,$0B,$0C,$0D,$0E,$0F

do_clr:
    lda #$20
    ldx #0
clr_loop:
    sta $0400,x
    sta $0500,x
    sta $0600,x
    sta $06E8,x
    dex
    bne clr_loop
    lda COLOR
    ldx #0
clr_col:
    sta $D800,x
    sta $D900,x
    sta $DA00,x
    sta $DAE8,x
    dex
    bne clr_col
    ldx #25
clr_link:
    lda linehi,x            ; (X = 25: any byte; only bit 7 matters there)
    ora #$80
    sta LDTB1,x
    dex
    bpl clr_link
    stx BLNSW               ; $FF: no flashing
    inx
    stx PNTR
    stx ROW
    stx CRSW
    rts

; CINT: VIC-II to the text screen at $0400, editor state, clear screen
do_scinit:
    lda #$1B                ; text mode, screen on, 25 rows, YSCROLL 3
    sta $D011
    lda #$C8                ; 40 columns (CSEL=1), XSCROLL 0, no multicolour
    sta $D016
    lda #$15                ; screen $0400, character set at $1000 (upper case)
    sta $D018
    lda #0
    sta $D015               ; sprites off, unexpanded, no priority/multicolour
    sta $D017
    sta $D01B
    sta $D01C
    sta $D01D
    sta $D01A               ; no VIC-II interrupt sources
    lda #$FF
    sta $D019               ; clear any latched VIC-II interrupt
    lda #$0E
    sta $D020
    lda #$06
    sta $D021
    lda #$0E
    sta COLOR
    lda #10
    sta XMAX
    lda #$04
    sta $0288               ; HIBASE: screen at $0400
    lda #0
    sta NDX
    sta RVS
    sta QTSW
    sta INSRT
    sta SHFLAG
    lda #64
    sta SFDX
    sta LSTX
    lda #3
    sta $9A                 ; DFLTO: output to the screen
    lda #0
    sta $99                 ; DFLTN: input from the keyboard
    jsr pal_detect
    jmp do_clr

; PAL or NTSC: a PAL VIC-II has 312 raster lines, NTSC 262 or 263. Seeing
; line 264 or later means PAL. $02A6 = 1 PAL, 0 NTSC; the jiffy timer is
; set for 60 Hz on that clock.
pal_detect:
pd_low:
    lda $D011               ; wait for a line below 256
    bmi pd_low
pd_high:
    lda $D011               ; then for line 256
    bpl pd_high
    ldx #0
pd_watch:
    lda $D012
    cmp #8
    bcs pd_pal
    lda $D011
    bmi pd_watch            ; back below 256 without reaching 264: NTSC
    bpl pd_set
pd_pal:
    ldx #1
pd_set:
    stx $02A6
    jmp jiffy_timer

; IOINIT: CIA 1 drives the keyboard columns and makes the 1/60 s jiffy IRQ;
; CIA 2 port A bits 0-5 are outputs (VIC bank 0, serial lines released).
do_ioinit:
    lda #$7F
    sta $DC0D               ; mask all CIA interrupts
    sta $DD0D
    lda $DC0D
    lda $DD0D
    lda #$FF
    sta $DC02               ; port A (keyboard columns) all outputs
    lda #$00
    sta $DC03               ; port B (keyboard rows) all inputs
    sta $DD03
    lda #$3F                ; CIA 2 port A bits 0-5 out, 6-7 (CLK/DATA in) in
    sta $DD02
    lda #$7F
    sta $DC00
    lda #$07                ; VIC bank 0, RS-232 TXD idle, ATN/CLK/DATA released
    sta $DD00
    lda #$37                ; port value first: setting the DDR first would
    sta $01                 ; drive 0s and bank the KERNAL out under us
    lda #$2F
    sta $00
    lda #0
    sta $D418               ; SID volume off
    jsr jiffy_timer
    lda #$81
    sta $DC0D               ; enable timer A interrupt
    lda #$11
    sta $DC0E               ; force load, start, continuous
    rts

; CIA 1 timer A for 60 interrupts a second: $4025 cycles on PAL, $4295 on
; NTSC ($02A6)
jiffy_timer:
    lda $02A6
    beq jt_ntsc
    lda #$25
    ldx #$40
    bne jt_set
jt_ntsc:
    lda #$95
    ldx #$42
jt_set:
    sta $DC04
    stx $DC05
    rts

; RAMTAS: clear zero page, pages 2 and 3; set the tape buffer pointer,
; MEMBOT ($0800) and MEMTOP ($A000) and the screen page
do_ramtas:
    ldx #0
rt_clear:
    lda #0
    sta $0300,x
    sta $0200,x
    cpx #2
    bcc rt_skip_cpu_port    ; $0000/$0001 are the 6510 port: keep them
    sta $0000,x
rt_skip_cpu_port:
    inx
    bne rt_clear
    lda #$3C
    sta $B2
    lda #$03
    sta $B3
    lda #$01
    sta $2B
    lda #$08
    sta $2C
    lda #$00
    sta $35
    lda #$08
    sta $36
    lda #$00
    sta $37
    lda #$A0
    sta $38
    lda #$00
    sta $0281
    lda #$08
    sta $0282
    lda #$00
    sta $0283
    lda #$A0
    sta $0284
    lda #$04
    sta $0288
    rts

vec_defaults:
    .word irq_main, brk_handler, nmi_handler, do_open, do_close, do_chkin
    .word do_chkout, do_clrchn, do_chrin, do_chrout, do_stop, do_getin
    .word do_clall, warm_start, do_load, do_save

do_restor:
    ldx #0
vr_loop:
    cpx #32
    bcs vr_done
    lda vec_defaults,x
    sta $0314,x
    inx
    bne vr_loop
vr_done:
    rts

; MEMTOP / MEMBOT: C set reads the pointer into X/Y, C clear sets it
do_memtop:
    bcc mt_set
    ldx $0283
    ldy $0284
    rts
mt_set:
    stx $0283
    sty $0284
    rts

do_membot:
    bcc mb_set
    ldx $0281
    ldy $0282
    rts
mb_set:
    stx $0281
    sty $0282
    rts

do_stop:
    lda $91
    cmp #$7F
    bne stop_no
    jsr do_clrchn
    lda #0
    sta NDX
    lda #0
    rts
stop_no:
    lda #1
    rts


do_screen:
    ldx #40
    ldy #25
    rts

do_iobase:
    ldx #$00
    ldy #$DC
    rts

; --- jump table: address-for-address identical to the documented KERNAL table ---
.include "iec.asm"
.zp off                 ; tape: pulse timing tuned with absolute operands
.include "tape.asm"
.zp on
.include "clock.asm"

do_rts:
    rts

warm_start:
    jsr do_restor
    jsr do_ioinit
    jsr do_clr
    jmp ($A002)


; CHRIN from the keyboard: the screen editor. Keys are echoed (cursor keys,
; DEL, INST, quote mode as CHROUT does them) with a flashing cursor until
; RETURN; then the logical line under the cursor (one or two rows) is read
; back from the screen, one character per call, then RETURN. On the row
; where input began, what is left of that column (a prompt) is skipped.
; Y is kept.
kbd_chrin:
    tya
    pha
    jsr kc_main
    tax
    pla
    tay
    txa
    clc
    rts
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
    tax
    lda QTSW
    eor #1
    sta QTSW
    txa
kc_out:
    rts
kc_done:
    lda #0
    sta CRSW
    lda #$0D
    jsr chrout_screen       ; the cursor to the row after the line
    lda #$0D
    rts

do_vector:
    bcs vector_set
    ldy #0
vec_read:
    lda $0314,y
    sta ($64),y
    iny
    cpy #32
    bne vec_read
    rts
vector_set:
    ldy #0
vec_write:
    lda ($64),y
    sta $0314,y
    iny
    cpy #32
    bne vec_write
    rts

do_plot:
    bcs plot_set
    ldx PNTR
    ldy ROW
    clc
    rts
plot_set:
    stx PNTR
    sty ROW
    sec
    rts


.org $FE43
nmi_entry:
    sei
    jmp ($0318)

; default NMI handler ($0318). The RS-232 driver is not part of this build
; (its 1.3K went to BASIC), so every NMI is the RESTORE key.
nmi_handler:
    pha
    txa
    pha
    tya
    pha
    lda $DD0D               ; reading acknowledges CIA 2
; RESTORE: an autostart cartridge gets it through
; ($8002); otherwise, with RUN/STOP held, the machine warm starts: vectors,
; I/O and screen set up again, then BASIC's warm start ($A002), which keeps
; the program and variables. RESTORE alone does nothing.
nmi_restore:
    ldy #0
nr_cart:
    lda $8004,y
    cmp cart_sig,y
    bne nr_nocart
    iny
    cpy #5
    bne nr_cart
    jmp ($8002)
nr_nocart:
    lda #$7F                ; RUN/STOP: column 7, row 7, and nothing else
    sta $DC00
    lda $DC01
    cmp #$7F
    beq brk_handler
    jmp irq_exit
; BRK (and RUN/STOP + RESTORE): warm start
brk_handler:
    jsr do_restor
    jsr do_ioinit
    jsr do_scinit
    lda #0                  ; the STOP keypress is not input
    sta NDX
    cli
    jmp ($A002)
.zp on
.include "../basic/deffn.asm"
.zp on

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
LOAD:   jmp ($0330)
SAVE:   jmp ($0332)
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
