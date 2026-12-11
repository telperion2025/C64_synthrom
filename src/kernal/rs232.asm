; Clean-room RS-232 (M5): UART-in-CIA2 software serial. TXD = CIA2 port B
; ($DD01) bit 3, RXD = CIA2 FLAG ($DD0D bit 4). Baud from CIA2 timer A.

RS232_PORT = $DD01
RS232_ICR  = $DD0D
RS232_TXD  = $08
RS232_FLAG = $10

do_rs232_init:
    lda #$08
    sta RS232_PORT
    lda #$7F
    sta RS232_ICR
    lda #$E1
    sta $DC04
    lda #$03
    sta $DC05
    lda #$11
    sta $DC0E
    lda #$01
    sta $DC0E
    rts

rs232_out:
    pha
    lda RS232_PORT
    and #<~RS232_TXD & $FF
    sta RS232_PORT
    ldx #10
rso_start:
    dex
    bne rso_start
    ldx #8
rso_bit:
    lsr a
    bcc rso_zero
    lda RS232_PORT
    ora #RS232_TXD
    bne rso_send
rso_zero:
    lda RS232_PORT
    and #<~RS232_TXD & $FF
rso_send:
    sta RS232_PORT
    ldy #10
rso_delay:
    dey
    bne rso_delay
    dex
    bne rso_bit
    lda RS232_PORT
    ora #RS232_TXD
    sta RS232_PORT
    pla
    rts

rs232_in:
    lda RS232_ICR
    and #RS232_FLAG
    bne rsi_start
    lda #0
    rts
rsi_start:
    lda #0
    sta $02
    ldx #8
rsi_bit:
    ldy #10
rsi_delay:
    dey
    bne rsi_delay
    lda RS232_ICR
    and #RS232_FLAG
    beq rsi_zero
    sec
    jmp rsi_rol
rsi_zero:
    clc
rsi_rol:
    ror $02
    dex
    bne rsi_bit
    lda $02
    rts
