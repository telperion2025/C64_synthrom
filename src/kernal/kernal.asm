; Clean-room C64 KERNAL skeleton (M1). Written from documented behaviour only.

PNTR   = $D3
NDX    = $C6
BUFIDX = $C7
ROW    = $D6
STATUS = $90

.org $E000

reset:
    sei
    ldx #$FF
    txs
    lda #$37
    sta $01
    lda #$FF
    sta $DC00
    lda #$00
    sta $DC01
    lda #$25
    sta $DC04
    lda #$40
    sta $DC05
    lda #$7F
    sta $DC0D
    lda #$81
    sta $DC0D
    lda #$11
    sta $DC0E
    lda #$01
    sta $DC0E
    lda #$1B
    sta $D011
    lda #$15
    sta $D018
    lda #$0E
    sta $D020
    lda #$06
    sta $D021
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
    lda #0
    sta PNTR
    sta ROW
    sta NDX
    sta BUFIDX
    sta STATUS
    lda #<irq_main
    sta $0314
    lda #>irq_main
    sta $0315
    lda #<brk_handler
    sta $0316
    lda #>brk_handler
    sta $0317
    lda #<nmi_handler
    sta $0318
    lda #>nmi_handler
    sta $0319
    jsr do_restor
    jsr do_clr
    ldy #0
cart_loop:
    lda $8004,y
    cmp cart_sig,y
    bne no_cart
    iny
    cpy #5
    bne cart_loop
    jmp ($8000)
no_cart:
    cli                 ; I/O, RAM and vectors are set up: let the jiffy IRQ run
    jmp ($A000)
cart_sig:
    .text "CBM80"

nmi_handler:
    rti

.org $EA31
irq_main:
    jsr do_udtim
irq_scan:
    jsr scnkey_impl
    beq irq_nokey
    ldy NDX
    cpy #10
    bcs irq_nokey
    sta $0277,y
    inc NDX
irq_nokey:
    lda $DC0D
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
bitmask:
    .byte $01,$02,$04,$08,$10,$20,$40,$80
keytab:
    .byte $14,$0D,$1D,$88,$85,$86,$87,$11
    .byte $33,$57,$41,$34,$5A,$53,$45,$00
    .byte $35,$52,$44,$36,$43,$46,$54,$58
    .byte $37,$59,$47,$38,$42,$48,$55,$56
    .byte $39,$49,$4A,$30,$4D,$4B,$4F,$4E
    .byte $2B,$50,$4C,$2D,$2E,$3A,$40,$2C
    .byte $9C,$2A,$3B,$13,$00,$3D,$5E,$2F
    .byte $31,$5F,$00,$32,$20,$00,$51,$00

scnkey_impl:
    ldx #0
scn_col:
    lda cols,x
    sta $DC00
    lda $DC01
    ldy #0
scn_row:
    lda bitmask,y
    sta $02
    lda $DC01
    and $02
    beq scn_next
    txa
    asl a
    asl a
    asl a
    sty $02
    clc
    adc $02
    tax
    lda keytab,x
    beq scn_next
    rts
scn_next:
    iny
    cpy #8
    bne scn_row
    inx
    cpy #8
    bne scn_col
    lda #0
    rts

do_getin:
    lda NDX
    beq getin_empty
    ldy BUFIDX
    lda $0277,y
    inc BUFIDX
    dec NDX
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
    jmp do_clr

do_ioinit:
    lda #$FF
    sta $DC00
    lda #$00
    sta $DC01
    rts

do_ramtas:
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
    sta BUFIDX
    lda #0
    rts
stop_no:
    lda #1
    rts

do_clall:
    lda #0
    sta NDX
    sta BUFIDX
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
