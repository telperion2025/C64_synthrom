.above $E500              ; see tools/README.md
; Clean-room jiffy clock (M5): TI is a 24-bit little-endian jiffy count at
; $A2 (low) / $A1 / $A0 (high), rolling over at 5,184,000 ($4F1A00, 24 h).
; UDTIM also samples the STOP key column into $91 on every tick.
; No CIA TOD.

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
    bne udt_day
    inc $A1
    bne udt_day
    inc $A0
udt_day:
    lda $A2                 ; 24 hours is $4F1A00 jiffies: the clock
    cmp #1                  ; goes back to 0 when it passes that
    lda $A1
    sbc #$1A
    lda $A0
    sbc #$4F
    bcc udt_stop
udt_zero:
    lda #0
    sta $A2
    sta $A1
    sta $A0
udt_stop:                   ; ($F6BC)
    lda $DC01               ; (SCNKEY left column 7 selected)
    sta $91
    rts
