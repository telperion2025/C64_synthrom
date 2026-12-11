; Clean-room datasette layer (M4). Motor/write lines via $01, tape buffer $033C.
; Mirrors tools/tape.py (logical byte stream; pulse timing is the VIA/CIA layer).

TAPE_BUF = $033C
MOTOR_BIT = $20
WRITE_BIT = $08

tape_motor_on:
    lda $01
    ora #MOTOR_BIT
    sta $01
    rts

tape_motor_off:
    lda $01
    and #<~MOTOR_BIT & $FF
    sta $01
    rts

tape_write_on:
    lda $01
    ora #WRITE_BIT
    sta $01
    rts

tape_write_off:
    lda $01
    and #<~WRITE_BIT & $FF
    sta $01
    rts

tape_save_header:
    jsr tape_motor_on
    jsr tape_write_on
    lda #$89
    sta TAPE_BUF
    ldy #1
tsh_loop:
    cpy #192
    bcs tsh_done
    lda #0
    sta TAPE_BUF,y
    iny
    bne tsh_loop
tsh_done:
    lda TAPE_BUF+17
    sta TAPE_BUF+17
    jsr tape_write_off
    jsr tape_motor_off
    rts

tape_write_byte:
    sta $02
    ldx #8
twb_loop:
    lda $02
    and #1
    beq twb_short
    jsr tape_pulse_long
    jmp twb_next
twb_short:
    jsr tape_pulse_short
twb_next:
    lsr $02
    dex
    bne twb_loop
    rts

tape_pulse_short:
    lda $01
    eor #WRITE_BIT
    sta $01
    ldx #48
    dex
    bne *-1
    lda $01
    eor #WRITE_BIT
    sta $01
    rts

tape_pulse_long:
    lda $01
    eor #WRITE_BIT
    sta $01
    ldx #96
    dex
    bne *-1
    lda $01
    eor #WRITE_BIT
    sta $01
    rts

tape_read_byte:
    lda #0
    sta $02
    ldx #8
trb_loop:
    jsr tape_read_pulse
    lsr a
    ror $02
    dex
    bne trb_loop
    lda $02
    rts

tape_read_pulse:
    lda #SHORT
    rts

tape_load_header:
    jsr tape_motor_on
    ldy #0
tlh_loop:
    cpy #192
    bcs tlh_done
    lda TAPE_BUF,y
    iny
    bne tlh_loop
tlh_done:
    jsr tape_motor_off
    lda TAPE_BUF+17
    sta $FB
    lda TAPE_BUF+18
    sta $FC
    rts
