; Clean-room datasette data files (M4); the block layer is in tape.asm.

; --- data files: OPEN 1,1,sa,"name" ----------------------------------------
; SA 0 read, 1 write, 2 write and an end-of-tape header at CLOSE. One file at
; a time, buffered in the tape buffer: byte 0 is the block type (4 header,
; 2 data), bytes 1-191 the data. A 0 byte after the last one ends the file;
; reading flags ST bit 6 together with the last byte (the stock ROM does the
; same, so a CHR$(0) followed by more data reads as the end).
tape_open:
    lda SA
    and #$0F                ; the kind of access is in the low bits
    bne to_write            ; 1 or 2: writing
    lda #6                  ; look for a data file header (4 or 2 = 6)
    sta T_WANT
    jsr t_search            ; prompts, then headers until the name fits
    bcs to_ret              ; STOP, or the end of the tape: error 5
    jsr t_end               ; motor off until data is asked for
    lda #192                ; buffer used up: the first read fetches a block
    sta BUFPNT
    lda #$80                ; bit 7: a file open for reading
    sta T_FILE
    clc
    rts
to_write:
    and #3                  ; 1 = write, 2 = write + end-of-tape header
    sta T_FILE
    ldx #m_rec              ; PRESS RECORD & PLAY ON TAPE
    jsr t_button
    bcs to_stop             ; STOP while waiting
    lda #4                  ; header type 4: data file
    jsr t_hdr_go            ; write it to the tape
    jsr t_emptyp            ; motor off, buffer empty
    bcc to_ret
to_stop:
    lda #0                  ; no file after all
    sta T_FILE
    jmp t_break             ; A = 0, C set: stopped
to_ret:
    rts

; the buffer as a type-2 block; then an empty buffer. C set: STOP
t_wdata:
    lda #2                  ; block type 2: data
    sta TAPE_BUF
    jsr t_begin             ; motor on, interrupts off
    jsr t_wbuf              ; both copies of the 192 bytes
t_emptyp:                   ; t_empty with C kept
    php                     ; C is t_wbuf's "STOP pressed"
    jsr t_empty
    plp
    rts

; next block into the buffer; errors into ST; a header instead of a data
; block (the file ended without its terminator) reads as the end
t_rdata:
    jsr t_begin
t_rd_again:
    jsr t_rbuf              ; C set: STOP
    bcs t_rd_stop
    lda T_ERR
    and #$3C                ; the read errors; VERIFY's bit does not count
    beq t_rd_ok
    ora #$10                ; always with "unrecoverable read error"
    jsr st_or
t_rd_ok:
    lda TAPE_BUF            ; what kind of block is it?
    cmp #2
    beq t_empty             ; data: ready to hand out
t_rd_stop:
    lda #0                  ; not a data block (or STOP): end of file
    sta TAPE_BUF+1          ; its first byte is the end mark
t_empty:                    ; the motor off, the buffer at its first byte
    jsr t_end
    lda #1                  ; behind the type byte
    sta BUFPNT
    rts

; CHROUT with DFLTO = 1
; In: A = the byte. Out: C clear.
tape_chrout:
    ldy BUFPNT              ; the next free place
    sta TAPE_BUF,y
    iny
    sty BUFPNT
    cpy #192                ; full?
    bcc tco_done
    jsr t_wdata             ; write the block, start a new one
tco_done:
    clc
    rts

; CHRIN / GETIN with DFLTN = 1: the next byte; ST bit 6 with the last one
; Out: A = the byte, C clear; Y kept. The byte after the one returned is
; looked at too, because a 0 there marks the end of the file.
tape_chrin:
    tya
    pha
    bit T_FILE              ; V = bit 6: end reached before
    bvs tci_end             ; already past the end
    ldy BUFPNT
    jsr tci_buf             ; the byte to return
    pha                     ; (reading the next block uses T_BYTE)
    iny
    sty BUFPNT              ; it is used up
    jsr tci_buf             ; (the byte after it: 0 at the end)
    bne tci_out             ; more data follows
    lda T_FILE              ; remember the end
    ora #$40
    sta T_FILE
    lda #$40                ; ST bit 6 together with the last byte
    jsr st_or               ; EOI
tci_out:
    pla                     ; the byte that was read
tci_ret:
    sta T_BYTE              ; keep it
    pla                     ; Y as it was
    tay
    lda T_BYTE              ; A = the byte
    clc                     ; no error
    rts
tci_end:
    lda #$40                ; keep reporting the end
    jsr st_or
    lda #$0D                ; and hand out RETURNs
    bne tci_ret             ; (always)
; A = the byte at index Y of the buffer, from the next block at its end
tci_buf:
    cpy #192                ; past the last byte?
    bcc tci_have
    jsr t_rdata             ; fetch the next block
    ldy #1                  ; its first data byte
tci_have:
    lda TAPE_BUF,y
    rts

; CLOSE of a tape file
; Out: C clear.
tape_close:
    lda T_FILE
    beq tcl_done            ; no file open
    bmi tcl_read            ; bit 7: reading, nothing to write
    ldy BUFPNT              ; the terminator, then the last block
    lda #0
    sta TAPE_BUF,y
    jsr t_wdata             ; write the last block
    bcs tcl_read            ; STOP
    lda T_FILE
    cmp #2
    bne tcl_read
    lda #5                  ; block type 5: end of tape
    jsr t_hdr_go
    jsr t_end
tcl_read:
    lda #0                  ; no tape file any more
    sta T_FILE
tcl_done:
    clc
    rts

; After FOUND in direct mode the motor stops until the C= key is pressed
; or about 10 s pass (the stock ROM, timed in VICE: ~9.9 s per FOUND).
; C set if STOP is pressed meanwhile.
t_pause:
    bit MSGFLG              ; bit 7: direct mode
    bpl tpz_done            ; in a program there is no pause
    jsr tape_motor_off
    sei                     ; the count is kept here, not by the IRQ
    lda #$A8                ; 600 jiffies to go: up to 0 from -600
    sta T_TICK
    lda #$FD
    sta T_TICKH
tpz_loop:
    jsr t_stopkey           ; leaves column 7 selected: C= is row 5
    bcs tpz_ret             ; STOP
    lda $DC01               ; the same column again
    and #$20                ; row 5, the C= key
    beq tpz_go              ; pressed: go on at once
    lda $DC0D               ; the timer flags (reading clears them)
    jsr t_flags             ; a jiffy counts up T_TICK/T_TICKH
    lda T_TICKH
    bne tpz_loop            ; until the high byte reaches 0
tpz_go:
    jsr tape_motor_on
tpz_done:
    clc
tpz_ret:                    ; (C set: STOP)
    rts

