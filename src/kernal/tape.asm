.timing                 ; cycle-counted: asm6502 warns if a routine here moves across a page
; Clean-room datasette driver (M4). Written from the documented tape format
; (format notes in tools/tape.py; tape buffer and $01 port lines per the PRG).
;
;   $01 bit 3  write line (out)     bit 4  sense (in, 0 = a button is down)
;   $01 bit 5  motor (out, 0 = on)  read line -> CIA 1 FLAG (ICR bit 4)
;
; A pulse is one full square-wave cycle: short ~384, medium ~528, long ~688
; cycles. Byte = L M, 8 bits LSB first (0 = S M, 1 = M S), then a check bit
; that makes the count of 1s odd. End of data = L S. A block is a leader of
; shorts, countdown $89..$81 (first copy) or $09..$01 (repeat copy), the
; data, an XOR checksum, the end-of-data marker; every block goes twice.
;
; Interrupts are off during tape I/O. CIA 1 timer B times the pulses; timer
; A (the jiffy timer) keeps running and the ticks it makes are counted and
; given to the jiffy clock afterwards. The screen is blanked so the VIC does
; not steal cycles in the middle of a measurement.


; Speed tracking: the short/medium and medium/long thresholds are 1.1875
; and 1.5625 times the leader's pulse length (the nominal lengths are in
; the ratio 1 : 1.375 : 1.79), so a tape that plays fast or slow loads.
; Pulse lengths are kept in units of 4 cycles, one byte each (a leader
; pulse is about 96; 255 means 1020 cycles or more).

; --- port lines ----------------------------------------------------------
; IRQ: the motor runs while a datasette button is down (so REWIND and
; FAST FORWARD work at READY), but not again after a tape operation
; until the buttons have been let go
tape_irq_motor:
    lda $01
    and #$10
    beq tim_down
    lda #0
    sta T_LOCK
tape_motor_off:
    lda $01
    ora #$20
    sta $01
    rts
tim_down:
    lda T_LOCK
    bne tim_done
tape_motor_on:
    lda $01
    and #$DF
    sta $01
tim_done:
    rts

; --- begin / end of a tape operation --------------------------------------
t_begin:
    sei
    lda $0315               ; the IRQ vector, kept where loaders expect it:
    sta IRQTMP+1            ; a file loaded over $029F starts its program so
    lda $0314
    sta IRQTMP
    lda $D011               ; blank the screen
    and #$EF
    sta $D011
    lda #$7F                ; no CIA 1 interrupts; the flags still latch
    sta $DC0D
    lda #$FF
    sta $DC06
    sta $DC07
    lda #$11                ; timer B: force load, continuous, start
    sta $DC0F
    lda $DC0D
    jmp tape_motor_on

; motor and timer B off, the jiffy interrupt and the screen back on
; ($FC93: programs with their own tape routines end with it)
tape_off:
    jsr tape_motor_off
    lda #$08                ; stop timer B
    sta $DC0F
    lda $DC0D
    jsr timer_on
    lda $D011
    ora #$10
    sta $D011
    ldx IRQTMP+1            ; the IRQ vector back (page 0: nothing was kept)
    beq to_noirq
    lda IRQTMP
    sta $0314
    stx $0315
to_noirq:
    rts

t_end:
    lda #1
    sta T_LOCK
    lda #$80                ; (what a program finds here after a load)
    sta T_AVG
    jsr tape_off
; (the clock stands still during a tape operation, as with the stock ROM)
    cli
    ldx #20                 ; wait for an interrupt: a loader whose file went
te_wait:                    ; over the vectors has to start from it before
    jsr delay_1ms           ; anything uses the others
    dex
    bne te_wait
    rts

; A = keyboard row bits for column 7 (the STOP key's), column 7 left selected
stop_row:
    lda #$7F
    sta $DC00
    jmp stop_in             ; (also stores it in $91)

; C set if the STOP key (alone) is down
t_stopkey:
    jsr stop_row
    jsr $FFE1               ; (through its vector: Z set when pressed)
    clc
    bne tst_ret
    sec
tst_ret:
    rts

; --- one pulse in: A = 0 short, 1 medium, 2 long, 3 no edge for 65 ms -----
tape_read_pulse:
    lda $DC0D               ; (a tight loop: its length is the error of the
    beq tape_read_pulse     ; measurement)
    jsr t_flags
    bcs trp_gap             ; timer B ran out: a gap
    and #$04                ; FLAG: an edge from the read line
    beq tape_read_pulse
    ldx #$08                ; freeze timer B, read it, restart it
    stx $DC0F
    ldx $DC07
    lda $DC06
    ldy #$11
    sty $DC0F
    eor #$FF                ; cycles since the restart = $FFFF - count
    sta T_EL
    txa
    eor #$FF
    lsr a                   ; / 4, at most 255
    ror T_EL
    lsr a
    ror T_EL
    tax
    beq t_class
    lda #$FF
    sta T_EL
t_class:                    ; A = class of the pulse in T_EL
    ldx #0
    lda T_EL
    cmp T_SM
    bcc trp_cls
    inx
    cmp T_ML
    bcc trp_cls
    inx
trp_cls:
    txa
    rts
trp_gap:
    lda #3
    rts

; A = CIA 1's flags: back with them >> 2 (so C = timer B ran out); a jiffy
; (timer A) is counted
t_flags:
    lsr a
    bcc ti_nt
    inc T_TICK
    bne ti_nt
    inc T_TICKH
ti_nt:
    lsr a
    rts

; --- one pulse out: X = 0 short, 1 medium, 2 long -------------------------
; timer B runs continuously; its latch holds the half period of the pulse
; being written, and each underflow toggles the write line
t_half_lo:
    .byte 191, 7, 87        ; half periods - 1: 191, 263, 343
.table
t_half_hi:
    .byte 0, 1, 1

t_put:
    lda t_half_lo,x
    sta $DC06
    lda t_half_hi,x
    sta $DC07
    jsr t_half
t_half:
    lda $DC0D
    beq t_half
    jsr t_flags
    bcc t_half
    lda $01
    eor #$08
    sta $01
    rts

; --- one byte out (A): marker, 8 bits, check bit ---------------------------
tape_write_byte:
    sta T_BYTE
    ldx #2
    jsr t_put
    jsr stop_row            ; STOP into $91, after the long pulse: there is
    ldx #1                  ; least hurry here
    jsr t_put
    lda #8
    sta T_CNT
    lda #1
    sta T_ONES
twb_bit:
    lsr T_BYTE
    lda #0
    rol a
    jsr t_wbit
    dec T_CNT
    bne twb_bit
    lda T_ONES              ; 1 when the count of 1s so far is even
    and #1
t_wbit:                     ; A = bit: 0 = S M, 1 = M S (t_put keeps X)
    tax
    beq twbit_0
    inc T_ONES
twbit_0:
    jsr t_put
    txa
    eor #1
    tax
    jmp t_put

; T_LEAD/T_LEADH short pulses
; T_RUN at the block's first byte, the checksum 0; A = 0
t_first:
    lda T_BEG
    sta T_RUN
    lda T_BEG+1
    sta T_RUN+1
    lda #0
    sta T_CHK
    rts
t_wlead:                    ; T_LEAD + 256 * T_LEADH short pulses (T_LEAD 0:
    ldx #0                  ; 256 more)
    jsr t_put
    dec T_LEAD
    bne t_wlead
    dec T_LEADH
    bpl t_wlead
    rts

; --- one block out, both copies: T_BEG..T_END, first leader T_LEAD --------
; C set if STOP was pressed
t_wblock:
    lda #$89
    sta T_CD
twk_copy:
    jsr t_wlead
twk_cd:
    lda T_CD
    jsr tape_write_byte
    dec T_CD
    lda T_CD
    and #$0F
    bne twk_cd
    jsr t_first
twk_data:
    lda T_RUN
    cmp T_END
    lda T_RUN+1
    sbc T_END+1
    bcs twk_sum
    lda $91                 ; (within 190 cycles of the byte before, or its
    cmp #$7F                ; first pulse gets the wrong length)
    beq twk_stop            ; (C set)
    ldy #0
    lda (T_RUN),y
    eor T_CHK
    sta T_CHK
    lda (T_RUN),y
    jsr tape_write_byte
    jsr $FCDB               ; T_RUN + 1 (never 0)
    bne twk_data            ; (always: the block ends at or below $FFFF)
twk_sum:
    lda T_CHK
    jsr tape_write_byte
    ldx #2                  ; end of data: L S
    jsr t_put
    ldx #0
    jsr t_put
    lda #0
    sta T_LEADH
    lda T_CD                ; $80 after the first copy, $00 after the repeat
    beq twk_trail
    lda #$09
    sta T_CD
    lda #79
    sta T_LEAD
    bne twk_copy            ; (always)
twk_trail:
    lda #78
    sta T_LEAD
    jsr t_wlead
    clc
twk_stop:
    rts

; --- one byte in, after its L pulse --------------------------------------
; C clear: A = byte. C set: Z set for the end-of-data marker, clear for bad
; pulses
t_rmark:                    ; the long pulse that starts a byte, then the byte
    jsr tape_read_pulse
t_rmark2:
    cmp #2
    bne trb_bad
t_rbyte:
    jsr tape_read_pulse
    beq trb_sec
    cmp #1
    beq trb_data
trb_bad:
    lda #1
trb_sec:
    sec
    rts
trb_data:
    lda #9
    sta T_CNT
    lda #0
    sta T_ONES
trb_bit:                    ; a pair: S M = 0, M S = 1
    jsr tape_read_pulse
    asl a
    asl a
    pha
    jsr tape_read_pulse
    tsx
    ora $0101,x             ; first * 4 + second
    tay
    pla
    cpy #1
    beq trb_0
    cpy #4
    bne trb_bad
    inc T_ONES
    sec
    .byte $24               ; BIT zp: skip the CLC
trb_0:
    clc
    dec T_CNT
    beq trb_check           ; the 9th is the check bit: not stored
    ror T_BYTE
    jmp trb_bit
trb_check:
    lda T_ONES
    lsr a
    bcc trb_bad             ; even count of 1s
    lda T_BYTE
    clc
    rts

; --- one block copy in --------------------------------------------------
; Into T_BEG..T_END (T_MODE 0) or compared with it (T_MODE 1).
; T_CD: $89 = only a first copy, $09 = only a repeat copy.
; C set: STOP. Else T_ERR = 0 or ST bits: $04 short block, $08 long block,
; $10 bad pulses, $20 checksum; bit 0 = VERIFY found a difference.
t_rblock:
trk_sync:
    lda #0
    sta T_CNT               ; leader pulses in a row
trk_s:
    jsr t_stopkey
    bcc trk_rd
    rts                     ; STOP: carry set
trk_rd:
    jsr tape_read_pulse
    cmp #3
    beq trk_sync
    lda T_AVG               ; a leader pulse is within 1/4 of the average
    lsr a
    lsr a
    sta T_TMP
    clc                     ; pulse + 1/4 < average: too short
    adc T_EL
    bcs trk_long
    cmp T_AVG
    bcc trk_jump
trk_long:                   ; pulse - 1/4 >= average: too long (C is set)
    lda T_EL
    sbc T_TMP
    bcc trk_near
    cmp T_AVG
    bcs trk_jump
trk_near:                   ; the average follows the pulses by 1/16 at a
    lda T_AVG               ; time (whole steps would let jitter pull it off
    cmp T_EL                ; too far): up if it is below this one, else down
    lda T_AVG+1             ; its fraction
    bcc trk_up
    sbc #$10
    bcs trk_avg
    dec T_AVG
    bcc trk_avg             ; (always)
trk_up:
    adc #$10
    bcc trk_avg
    inc T_AVG
trk_avg:
    sta T_AVG+1
trk_more:
    inc T_CNT               ; (stays at 255)
    bne trk_s
    dec T_CNT
    bne trk_s               ; (always)
trk_rs:
    jmp trk_sync
trk_jump:
    lda T_CNT               ; a first pulse unlike the last leader's starts a
    bne trk_lend            ; new average; else that one goes on (the 79
    lda T_EL                ; pulses before a repeat are too few to find it)
    sta T_AVG
    bne trk_more            ; (always)
trk_lend:                   ; the leader ends: a long pulse starts a byte
    cmp #16
    bcc trk_rs
    lda T_AVG               ; thresholds from the average. About 14 cycles of
                            ; each pulse go uncounted while timer B is read
                            ; and the divisions drop fractions: 2 and 5 units
                            ; on top put them half-way again
    lsr a
    sta T_ML                ; 1/2
    lsr a
    lsr a
    sta T_SM                ; 1/8
    lsr a
    clc
    adc T_AVG               ; 1 + 1/16
    adc #2
    tax
    adc T_SM
    sta T_SM
    txa
    adc #3
    adc T_ML
    sta T_ML
    jsr t_class
    jsr t_rmark2
    bcs trk_rs
    cmp T_CD                ; the copy we want?
    bne trk_rs
    sta T_CHK               ; countdown byte expected next, + 1
trk_cd:
    jsr t_rmark
    bcs trk_rs
    clc
    adc #1
    cmp T_CHK
    bne trk_rs
    dec T_CHK
    lda T_CHK
    and #$0F
    cmp #1
    bne trk_cd
    jsr t_first
    sta T_ERR
    sta T_XTRA
    jmp trk_data            ; (a routine cut in two finds room more easily)
trk_data:
    jsr t_rmark
    bcc trk_byte
    beq trk_eod
trk_bad:
    lda #$10
trk_err:                    ; A = error bits to add
    ora T_ERR
    sta T_ERR
trk_ok:
    clc
trk_ret:
    rts
trk_byte:
    eor T_CHK
    sta T_CHK
    lda T_RUN
    cmp T_END
    lda T_RUN+1
    sbc T_END+1
    bcs trk_over
    ldy #0
    lda T_BYTE
    ldx T_MODE
    bne trk_cmp
    sta (T_RUN),y
    jmp trk_adv
trk_cmp:
    cmp (T_RUN),y
    beq trk_adv
    lda #$01
    jsr trk_err
trk_adv:
    jsr $FCDB               ; T_RUN + 1
trk_stop:                   ; after each byte: a file loaded over $0328 may
    lda T_RUN               ; start itself through the STOP vector (but not
    cmp #$29                ; with only one half of it in)
    beq trk_data
    jsr t_stopkey
    bcc trk_data
    rts
trk_over:
    inc T_XTRA
    bne trk_data
    dec T_XTRA
    jmp trk_data
trk_eod:                    ; data + checksum XOR to zero
    lda T_CHK
    beq trk_sum_ok
    lda #$20
    jsr trk_err
trk_sum_ok:
    lda T_XTRA              ; exactly one byte past the end: the checksum
    cmp #1
    beq trk_ok
    lda #$04
    bcc trk_err
    lda #$08
    bne trk_err             ; (always)

; a block into the tape buffer
t_rbuf:
    jsr t_bufptr
    lda #0
    sta T_MODE
; read a block, first copy, else its repeat. C set: STOP. T_ERR as above.
t_rboth:
    lda #$89
    sta T_CD
    jsr t_rblock
    bcs trb2_ret
    lda T_ERR
    and #$3C
    beq t_skip
    lda #$09
    sta T_CD
    jmp t_rblock
; the first copy was good: let the repeat go by all the same. A program that
; starts from the file and reads the tape itself expects what comes after it.
; 276 pulses and 20 for each byte of the block, or until a gap
t_skip:
    jsr t_first             ; T_RUN counts them; A = 0
    sta T_CNT
tsk_loop:
    jsr t_stopkey
    bcs trb2_ret
    jsr tape_read_pulse
    cmp #3
    beq tsk_done
    dec T_CNT
    bne tsk_loop
    lda #20
    sta T_CNT
    jsr $FCDB               ; T_RUN + 1
tsk_more:
    lda T_END
    cmp T_RUN
    lda T_END+1
    sbc T_RUN+1
    bcs tsk_loop
tsk_done:
    clc
trb2_ret:
    rts

; --- messages (only when MSGFLG bit 7 is set: direct mode) ---------------
t_msgs:                     ; bit 7 marks each one's last character
    .byte $0D
    .text "PRESS"
    .byte $A0
    .text "RECORD & PLAY ON TAP"
    .byte $C5
    .byte $0D
    .text "O"
    .byte $CB
    .byte $0D
    .text "SEARCHING"
    .byte $A0
    .text "FOR"
    .byte $A0
    .byte $0D
    .text "FOUND"
    .byte $A0
    .byte $0D
    .text "LOADIN"
    .byte $C7
    .byte $0D
    .text "VERIFYIN"
    .byte $C7
    .byte $0D
    .text "SAVING"
    .byte $A0

t_lmsg:                     ; LOADING or VERIFYING
    ldy #m_load
    lda VERCK
    beq t_msg
    ldy #m_verify
t_msg:                      ; Y = offset in t_msgs (scr_chrout keeps X and Y,
                            ; and callers of $F5AF and $F5D2 count on X)
    bit MSGFLG
    bpl tmsg_done
tmsg_loop:
    lda t_msgs,y
    pha
    and #$7F
    jsr scr_chrout
    iny
    pla
    bpl tmsg_loop
tmsg_done:
    rts

; "SEARCHING [FOR name]" and "LOADING" / "VERIFYING" (VERCK), for the tape
; and for serial devices
t_srch:                     ; (t_msg and t_name test MSGFLG)
    ldy #m_search
    jsr t_msg
    lda FNLEN
    beq tname_done
    ldy #m_for
    jsr t_msg
    jmp t_name

t_name:                     ; the file name from SETNAM
    bit MSGFLG
    bpl tname_done
    ldy #0
tname_loop:
    cpy FNLEN
    beq tname_done
    lda (FNADR),y
    jsr scr_chrout
    iny
    bne tname_loop
tname_done:
    rts

t_hname:                    ; the 16-character name in the tape buffer
    bit MSGFLG
    bpl thn_done
    ldy #0
thn_loop:
    lda TAPE_BUF+5,y
    jsr scr_chrout
    iny
    cpy #16
    bne thn_loop
thn_done:
    rts

; wait for a datasette button; X = prompt. C set if STOP was pressed.
t_button:
    lda $01
    and #$10
    beq tbt_ok
    txa
    pha
    ldy #0                  ; "PRESS "
    jsr t_msg
    pla
    tay
    jsr t_msg
tbt_wait:
    jsr t_stopkey
    bcs tbt_ret
    lda $01
    and #$10
    bne tbt_wait
    ldy #m_ok
    jsr t_msg
tbt_ok:
    clc
tbt_ret:
    rts

; Z set when the header name starts with the FNLEN characters of SETNAM
t_match:
    ldy #0
tm_loop:
    cpy FNLEN
    beq tm_no               ; (Z set: all the same)
    lda (FNADR),y
    cmp TAPE_BUF+5,y
    bne tm_no
    iny
    bne tm_loop
tm_no:
    rts

; --- LOAD / VERIFY from tape (do_load with FA = 1) --------------------------
; --- header search ----------------------------------------------------
; Prompts for PLAY, then reads headers until one of the wanted kind
; (T_WANT: 3 program, 6 data file) whose name starts with the SETNAM name.
; Leaves the tape running (t_begin done) and returns C clear; or C set, the
; tape off and A = 0: STOP, 5: the end-of-tape header came first.
t_search:
    jsr t_play
    bcs t_break
    jsr t_srch
tsr_any:
    jsr t_begin
tsr_find:
    jsr t_rbuf
    bcs tl_stop
    lda T_ERR
    bne tsr_find
    lda TAPE_BUF
    cmp #5
    beq tl_eot
    ora #2                  ; 1 or 3 -> 3 (program), 4 -> 6 (data file)
    cmp T_WANT
    bne tsr_find
tsr_cand:
    ldy #m_found
    jsr t_msg
    jsr t_hname
    jsr t_pause             ; every FOUND pauses, the stock ROM's too
    bcs tl_stop
    jsr t_match
    bne tsr_find
    clc
    rts
tl_eot:                     ; end-of-tape header: the stock ROM answers 5 here
    jsr t_end
    jmp err_not_present
tl_stop:
    jsr t_end
t_break:
    lda #0                  ; error 0: stopped by the STOP key
    sec
tl_ret:
    rts

t_bufptr:                   ; T_BEG..T_END = the tape buffer (A kept)
    ldx #<TAPE_BUF
    stx T_BEG
    ldx #<TAPE_END
    stx T_END
    ldx #>TAPE_BUF          ; (= >TAPE_END)
    stx T_BEG+1
    stx T_END+1
    rts

; --- LOAD / VERIFY from tape (do_load with FA = 1) --------------------------
tape_load:
    lda #3
    sta T_WANT
    jsr t_search
    bcs tl_ret
    ldx TAPE_BUF+1          ; where it goes
    ldy TAPE_BUF+2
    lda TAPE_BUF
    cmp #3                  ; type 3: always at its own address
    beq tl_abs
    lda SA
    bne tl_abs
    ldx MEMUSS
    ldy MEMUSS+1
tl_abs:
    stx T_BEG
    sty T_BEG+1
    lda TAPE_BUF+3          ; end = start + (header end - header start)
    sec
    sbc TAPE_BUF+1
    tax
    lda TAPE_BUF+4
    sbc TAPE_BUF+2
    tay
    txa
    clc
    adc T_BEG
    sta T_END
    tya
    adc T_BEG+1
    sta T_END+1
    jsr t_lmsg
tl_read:
    lda VERCK
    sta T_MODE
    jsr t_rboth
    bcs tl_stop
    lda T_ERR               ; both copies bad, or a difference: bit 4 too
    beq tl_st
    ora #$10
    and #$3C
tl_st:
    jsr st_or
    jsr t_end
    ldx T_END
    ldy T_END+1
    stx EAL
    sty EAL+1
    clc
    rts

; Tape loaders reach past the jump table for these (documented in
; memory maps): PRESS PLAY and wait for it; one block from the tape to
; STAL..EAL, errors into ST; the address at $AC/$AD against the end at
; $AE/$AF (C clear: below it), and one more
.org $F817
t_play:
    ldx #m_play
    jmp t_button
.org $F84A
    jsr t_begin
    jsr t_range
    jmp tl_read
.org $F82E                  ; Z set: a datasette button is down
    lda #$10
    bit $01
    rts
.org $F92C                  ; the stock tape IRQ: loaders put this address
    jmp irq_ack_exit        ; back into $0314, so it has to end an IRQ
.org $E68E                  ; (a loader's STOP vector, 37 of the collection's
    lda #1                  ; tapes: never pressed)
    rts
.org $FCD1
    lda $AC
    cmp $AE
    lda $AD
    sbc $AF
    rts
.org $FCDB
    inc $AC
    bne ti_same
    inc $AD
ti_same:
    rts

t_range:                    ; STAL..EAL as the block to read or write
    ldx #1
ts_addr:
    lda STAL,x
    sta T_BEG,x
    lda EAL,x
    sta T_END,x
    dex
    bpl ts_addr
    rts

t_saving:                   ; SAVING name
    ldy #m_save
    jsr t_msg
    jmp t_name

; --- SAVE to tape (do_save with FA = 1): STAL..EAL ---------------------------
; header type 1 (relocatable) or 3 when SA bit 0 is set; an end-of-tape
; header follows when SA bit 1 is set

t_mkhdr:                    ; A = type
    sta TAPE_BUF
    ldx #1                  ; start and end address
tmh_addr:
    lda STAL,x
    sta TAPE_BUF+1,x
    lda EAL,x
    sta TAPE_BUF+3,x
    dex
    bpl tmh_addr
    ldy #0
tmh_loop:
    lda #$20
    cpy FNLEN
    bcs tmh_put
    lda (FNADR),y
tmh_put:
    sta TAPE_BUF+5,y
    iny
    cpy #187
    bne tmh_loop
    rts

; header A: build it, start the motor and write it (C set: stopped)
t_hdr_go:
    jsr t_mkhdr
    jsr t_begin
t_whdr:                     ; the tape buffer as a block after a header leader
    lda #$69
    .byte $2C               ; BIT abs: skip the next two bytes
t_wbuf:                     ; the tape buffer as a block after a data leader
    lda #$14
    jsr t_bufptr            ; (keeps A)
t_wlen:                     ; T_BEG..T_END after a leader of A * 256 shorts
    sta T_LEADH
    lda #0
    sta T_LEAD
    jmp t_wblock

tape_save:
    ldx #m_rec
    jsr t_button
    bcs ts_nogo
    jsr t_saving
    lda SA
    and #1
    asl a
    ora #1
    jsr t_hdr_go
    bcs ts_stop
    jsr t_range
    lda #$14
    jsr t_wlen
    bcs ts_stop
    lda SA
    and #2
    beq ts_done
    lda #5
    jsr t_mkhdr
    jsr t_whdr
    bcs ts_stop
ts_done:
    jsr t_end
    clc
ts_nogo:                    ; (C set: STOP leaves A = 0)
    rts
ts_stop:
    jmp tl_stop

