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
COLOR  = $0286      ; current text colour
XMAX   = $0289      ; keyboard buffer size
STATUS = $90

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
cart_sig:
    .text "CBM80"

nmi_handler:
    rti

.org $EA31
irq_main:
    jsr do_udtim
    jsr scnkey_impl
    lda $DC0D           ; acknowledge the CIA 1 timer interrupt
    jmp irq_exit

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
    ldy SFDX
    cpy LSTX
    beq scn_none            ; same key still down (or still none)
    sty LSTX
    cpy #64
    beq scn_none
    lda SHFLAG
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
do_getin:
    lda NDX
    beq getin_empty
    sei
    lda $0277
    pha
    ldx #0
getin_shift:
    lda $0278,x
    sta $0277,x
    inx
    cpx NDX
    bne getin_shift
    dec NDX
    pla
    cli
    clc
    rts
getin_empty:
    lda #0
    rts

linelo:
    .byte $00,$28,$50,$78,$A0,$C8,$F0,$18,$40,$68
    .byte $90,$B8,$E0,$08,$30,$58,$80,$A8,$D0,$F8
    .byte $20,$48,$70,$98,$C0
linehi:
    .byte $04,$04,$04,$04,$04,$04,$04,$04,$04,$04
    .byte $05,$05,$05,$05,$05,$05,$05,$05,$05,$05
    .byte $06,$06,$06,$06,$06

do_chrout:
    cmp #$0D
    beq do_cr
    cmp #$14
    beq do_del
    cmp #$13
    beq do_home
    cmp #$93
    beq do_home
    cmp #$20
    bcc chrout_done
    cmp #$60
    bcc chrout_chk40
    sec
    sbc #$1F
    jmp chrout_store
chrout_chk40:
    cmp #$40
    bcc chrout_store
    sec
    sbc #$40
chrout_store:
    sta $04
    ldy ROW
    lda linelo,y
    sta $02
    lda linehi,y
    sta $03
    ldy PNTR
    lda $04
    sta ($02),y
    inc PNTR
    lda PNTR
    cmp #40
    bcc chrout_done
do_cr:
    lda #0
    sta PNTR
    inc ROW
    lda ROW
    cmp #25
    bcc chrout_done
    lda #24
    sta ROW
    jmp chrout_done
do_del:
    lda PNTR
    beq chrout_done
    dec PNTR
    jmp chrout_done
do_home:
    lda #0
    sta PNTR
    sta ROW
chrout_done:
    rts

do_clr:
    lda #$20
    ldx #0
clr_loop:
    sta $0400,x
    sta $0500,x
    sta $0600,x
    sta $0700,x
    dex
    bne clr_loop
    lda #$0E
    ldx #0
clr_col:
    sta $D800,x
    sta $D900,x
    sta $DA00,x
    sta $DB00,x
    dex
    bne clr_col
    rts

do_scinit:
    lda #$1B
    sta $D011
    lda #$15
    sta $D018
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
    jmp do_clr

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
    lda #$7F
    sta $DC00
    lda #$07                ; VIC bank 0, RS-232 TXD idle, ATN/CLK/DATA released
    sta $DD00
    lda #$3F
    sta $DD02
    lda #$37                ; port value first: setting the DDR first would
    sta $01                 ; drive 0s and bank the KERNAL out under us
    lda #$2F
    sta $00
    lda #0
    sta $D418               ; SID volume off
    lda #$25                ; timer A = $4025 cycles: ~60 Hz on PAL
    sta $DC04
    lda #$40
    sta $DC05
    lda #$81
    sta $DC0D               ; enable timer A interrupt
    lda #$11
    sta $DC0E               ; force load, start, continuous
    rts

; RAMTAS: clear zero page, pages 2 and 3; set the tape buffer pointer,
; MEMBOT ($0800) and MEMTOP ($A000) and the screen page
do_ramtas:
    lda #0
    tay
rt_clear:
    sta $0002,y
    sta $0200,y
    sta $0300,y
    iny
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

do_memtop:
    ldx $37
    ldy $38
    rts

do_membot:
    ldx $35
    ldy $36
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

do_clall:
    lda #0
    sta NDX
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
.include "tape.asm"
.include "clock.asm"
.include "rs232.asm"

do_rts:
    rts

warm_start:
    jsr do_restor
    jsr do_ioinit
    jsr do_clr
    jmp ($A002)

brk_handler:
    jmp irq_exit

do_chrin:
    ldy #0
chrin_loop:
    jsr do_getin
    beq chrin_loop
    cmp #$0D
    beq chrin_done
    sta $0200,y
    iny
    bne chrin_loop
chrin_done:
    lda $0200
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
    jmp ($0318)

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
