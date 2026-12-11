; Clean-room jiffy clock (M5): TI is a 24-bit little-endian jiffy count at
; $A2 (low) / $A1 / $A0 (high), rolling over at 5,184,000 (24 h). No CIA TOD.

ROLLOVER_LO = $00
ROLLOVER_MID = $1A
ROLLOVER_HI = $4F

do_settim:
    sta $A2
    stx $A1
    sty $A0
    rts

do_rdtim:
    lda $A2
    ldx $A1
    ldy $A0
    rts

do_udtim:
    inc $A2
    bne udt_done
    inc $A1
    bne udt_done
    inc $A0
    lda $A0
    cmp #ROLLOVER_HI
    bcc udt_done
    lda $A1
    cmp #ROLLOVER_MID
    bcc udt_done
    lda $A2
    cmp #ROLLOVER_LO
    bcc udt_done
    lda #0
    sta $A2
    sta $A1
    sta $A0
udt_done:
    rts
