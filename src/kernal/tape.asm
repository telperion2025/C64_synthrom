; Clean-room datasette layer (M4). Motor/write lines via $01, tape buffer $033C.
; Mirrors tools/tape.py (logical byte stream; pulse timing is the VIA/CIA layer).

TAPE_BUF = $033C
MOTOR_BIT = $20
WRITE_BIT = $08
READ_BIT  = $10
SHORT = 0
LONG  = 1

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
    lda #LONG
    sta $02
    lda #0
    sta $03
trp_wait:
    lda $01
    and #READ_BIT
    beq trp_wait
    ldx #0
trp_measure:
    inx
    bne trp_measure
trp_wait2:
    lda $01
    and #READ_BIT
    bne trp_wait2
    lda $02
    rts

tape_save:
    jsr tape_motor_on
    jsr tape_write_on
    lda #$89
    jsr tape_write_byte
    ldy #0
tsv_hdr:
    lda TAPE_BUF,y
    jsr tape_write_byte
    iny
    cpy #192
    bne tsv_hdr
    lda #$89
    jsr tape_write_byte
    ldy #0
tsv_data:
    lda ($FB),y
    jsr tape_write_byte
    inc $FB
    bne tsv_data
    inc $FC
    lda $FC
    cmp $6E
    bne tsv_data
    jsr tape_write_off
    jsr tape_motor_off
    rts

tape_load:
    jsr tape_motor_on
    ldy #0
tld_hdr:
    jsr tape_read_byte
    sta TAPE_BUF,y
    iny
    cpy #192
    bne tld_hdr
    lda TAPE_BUF+17
    sta $FB
    lda TAPE_BUF+18
    sta $FC
tld_data:
    jsr tape_read_byte
    ldy #0
    sta ($FB),y
    inc $FB
    bne tld_data
    inc $FC
    lda $FC
    cmp $6E
    bne tld_data
    jsr tape_motor_off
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
