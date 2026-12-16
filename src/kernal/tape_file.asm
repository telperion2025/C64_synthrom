; Clean-room datasette data files (M4); the block layer is in tape.asm.

; --- data files: OPEN 1,1,sa,"name" ----------------------------------------
; SA 0 read, 1 write, 2 write and an end-of-tape header at CLOSE. One file at
; a time, buffered in the tape buffer: byte 0 is the block type (4 header,
; 2 data), bytes 1-191 the data. A 0 byte after the last one ends the file;
; reading flags ST bit 6 together with the last byte (the stock ROM does the
; same, so a CHR$(0) followed by more data reads as the end).
tape_open:
    lda SA
    and #$0F
    bne to_write
    lda #6
    sta T_WANT
    jsr t_search
    bcs to_ret
    pha
    jsr t_end
    pla
    cmp #5
    bne to_found
    lda #5                  ; end of tape: error 5, as for LOAD
    sec
to_ret:
    rts
to_found:
    lda #192                ; buffer used up: the first read fetches a block
    sta BUFPNT
    lda #$80
    sta T_FILE
    clc
    rts
to_write:
    and #3
    sta T_FILE
    ldx #m_rec
    jsr t_button
    bcs to_stop
    lda #4
    jsr t_mkhdr
    jsr t_begin
    jsr t_whdr
    php
    jsr t_end
    plp
    bcs to_stop
    lda #1
    sta BUFPNT
    clc
    rts
to_stop:
    lda #0
    sta T_FILE
    jmp t_break

; the buffer as a type-2 block; then an empty buffer. C set: STOP
t_wdata:
    lda #2
    sta TAPE_BUF
    jsr t_begin
    jsr t_wbuf
    php
    jsr t_end
    lda #1
    sta BUFPNT
    plp
    rts

; next block into the buffer; errors into ST; a header instead of a data
; block (the file ended without its terminator) reads as the end
t_rdata:
    jsr t_begin
t_rd_again:
    jsr t_rbuf
    bcs t_rd_stop
    lda T_ERR
    and #$3C
    beq t_rd_ok
    ora #$10
    ora STATUS
    sta STATUS
t_rd_ok:
    lda TAPE_BUF
    cmp #2
    beq t_rd_done
    lda #0                  ; not a data block: end of file
    sta TAPE_BUF+1
t_rd_done:
    jsr t_end
    lda #1
    sta BUFPNT
    rts
t_rd_stop:
    lda #0
    sta TAPE_BUF+1
    beq t_rd_done

; CHROUT with DFLTO = 1
tape_chrout:
    ldy BUFPNT
    sta TAPE_BUF,y
    iny
    sty BUFPNT
    cpy #192
    bcc tco_done
    jsr t_wdata
tco_done:
    clc
    rts

; CHRIN / GETIN with DFLTN = 1: the next byte; ST bit 6 with the last one
tape_chrin:
    tya
    pha
    bit T_FILE
    bvs tci_end             ; already past the end
    ldy BUFPNT
    cpy #192
    bcc tci_have
    jsr t_rdata
    ldy #1
tci_have:
    lda TAPE_BUF,y
    pha                     ; (reading the next block uses T_BYTE)
    iny
    sty BUFPNT
    cpy #192
    bcc tci_peek
    jsr t_rdata
    ldy #1
tci_peek:
    lda TAPE_BUF,y
    bne tci_out
    lda T_FILE
    ora #$40
    sta T_FILE
    lda STATUS
    ora #$40
    sta STATUS
tci_out:
    pla
    sta T_BYTE
    pla
    tay
    lda T_BYTE
    clc
    rts
tci_end:
    lda STATUS
    ora #$40
    sta STATUS
    pla
    tay
    lda #$0D
    clc
    rts

; CLOSE of a tape file
tape_close:
    lda T_FILE
    beq tcl_done
    bmi tcl_read
    ldy BUFPNT              ; the terminator, then the last block
    lda #0
    sta TAPE_BUF,y
    jsr t_wdata
    bcs tcl_read
    lda T_FILE
    cmp #2
    bne tcl_read
    lda #5
    jsr t_mkhdr
    jsr t_begin
    jsr t_whdr
    jsr t_end
tcl_read:
    lda #0
    sta T_FILE
tcl_done:
    clc
    rts

; --- moved here from tape.asm for space ----------------------------------
; thresholds from the leader's average pulse, then A = class of T_EL
t_calib:                    ; (straight-line: it runs between two pulses)
    lda T_AVG               ; short/medium below avg * 1.1875,
    sta T_TMP               ; medium/long below avg * 1.5625
    lda T_AVG+1
    lsr a                   ; average / 2
    sta T_TMP+1
    ror T_TMP
    clc
    lda T_AVG
    adc T_TMP
    sta T_ML
    lda T_AVG+1
    adc T_TMP+1
    sta T_ML+1
    lsr T_TMP+1             ; / 8
    ror T_TMP
    lsr T_TMP+1
    ror T_TMP
    clc
    lda T_AVG
    adc T_TMP
    sta T_SM
    lda T_AVG+1
    adc T_TMP+1
    sta T_SM+1
    lsr T_TMP+1             ; / 16, added to both
    ror T_TMP
    clc
    lda T_SM
    adc T_TMP
    sta T_SM
    lda T_SM+1
    adc T_TMP+1
    sta T_SM+1
    clc
    lda T_ML
    adc T_TMP
    sta T_ML
    lda T_ML+1
    adc T_TMP+1
    sta T_ML+1
    jmp t_class

; After FOUND in direct mode the motor stops until the C= key is pressed
; or about 10 s pass (the stock ROM, timed in VICE: ~9.9 s per FOUND).
; C set if STOP is pressed meanwhile.
t_pause:
    bit MSGFLG
    bpl tpz_done
    jsr tape_motor_off
    lda #<600
    sta T_CNT
    lda #>600
    sta T_ONES
tpz_loop:
    jsr t_stopkey           ; leaves column 7 selected: C= is row 5
    bcs tpz_ret
    lda $DC01
    and #$20
    beq tpz_go
    lda $DC0D
    lsr a
    bcc tpz_loop
    inc T_TICK
    bne tpz_t
    inc T_TICKH
tpz_t:
    lda T_CNT
    bne tpz_dec
    dec T_ONES
tpz_dec:
    dec T_CNT
    lda T_CNT
    ora T_ONES
    bne tpz_loop
tpz_go:
    jsr tape_motor_on
tpz_done:
    clc
tpz_ret:
    rts

