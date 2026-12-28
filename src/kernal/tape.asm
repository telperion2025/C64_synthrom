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
; (tape_irq_motor, tape_motor_on and tape_motor_off: clock.asm)

; --- begin / end of a tape operation --------------------------------------
; Set the machine up for tape: interrupts off, screen blank, timer B running
; freely as the stopwatch, motor on.
t_begin:
    sei
    lda $0315               ; the IRQ vector, kept where loaders expect it:
    sta IRQTMP+1            ; a file loaded over $029F starts its program so
    lda $0314
    sta IRQTMP
    lda $D011               ; blank the screen
    and #$EF                ; bit 4 off: the VIC-II fetches no characters
    sta $D011
    lda #$7F                ; no CIA 1 interrupts; the flags still latch
    sta $DC0D
    lda #$FF                ; timer B from $FFFF
    sta $DC06
    sta $DC07
    lda #$11                ; timer B: force load, continuous, start
    sta $DC0F
    lda $DC0D               ; throw away flags from before
    jmp tape_motor_on       ; (the motor needs a moment to reach speed)

; motor and timer B off, the jiffy interrupt and the screen back on
; ($FC93: programs with their own tape routines end with it)
tape_off:
    jsr tape_motor_off
    lda #$08                ; stop timer B
    sta $DC0F
    lda $DC0D               ; clear what the tape left in the flags
    jsr timer_on            ; timer A on again, and its interrupt
    lda $D011
    ora #$10                ; bit 4 on: the screen is back
    sta $D011
    ldx IRQTMP+1            ; the IRQ vector back (page 0: nothing was kept)
    beq to_noirq            ; nothing was kept
    lda IRQTMP              ; low byte
    sta $0314               ; back into $0314/$0315
    stx $0315               ; high byte
to_noirq:
    rts

; End of a tape operation as LOAD, SAVE and the file routines use it.
t_end:
    lda #1                  ; the motor stays off until the buttons
    sta T_LOCK              ; have been let go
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
    lda #$7F                ; only column 7
    sta $DC00
    jmp stop_in             ; (also stores it in $91)

; C set if the STOP key (alone) is down
t_stopkey:
    jsr stop_row
    jsr $FFE1               ; (through its vector: Z set when pressed)
    clc
    bne tst_ret             ; Z clear: not pressed
    sec
tst_ret:
    rts

; --- one pulse in: A = 0 short, 1 medium, 2 long, 3 no edge for 65 ms -----
;
; Timer B counts down from $FFFF. At each falling edge from the tape (CIA 1's
; FLAG input) it is read and started again, so the count tells the time since
; the edge before.
trp_tick:                   ; only the jiffy timer: count it and look again at
    inc T_TICK              ; once, or an edge now would be seen late
    bne tape_read_pulse
    inc T_TICKH
tape_read_pulse:
    lda $DC0D               ; (a tight loop: its length is the error of the
    beq tape_read_pulse     ; measurement)
    cmp #1                  ; bit 0 alone: timer A
    beq trp_tick
    jsr t_flags             ; C = timer B, A = the flags >> 2
    bcs trp_gap             ; timer B ran out: a gap
    and #$04                ; FLAG: an edge from the read line
    beq tape_read_pulse
    ldx #$08                ; freeze timer B, read it, restart it
    stx $DC0F               ; bit 3: one-shot, and not running
    ldx $DC07               ; high byte of the count
    lda $DC06               ; low byte
    ldy #$11                ; start, and load $FFFF again
    sty $DC0F
    eor #$FF                ; cycles since the restart = $FFFF - count
    sta T_EL                ; low byte of the length
    txa
    eor #$FF                ; high byte
    lsr a                   ; / 4, at most 255
    ror T_EL
    lsr a
    ror T_EL
    tax                     ; what is left of the high byte
    beq t_class             ; 0: it fits in one byte
    lda #$FF
    sta T_EL
; T_SM and T_ML are the limits between short, medium and long.
t_class:                    ; A = class of the pulse in T_EL
    ldx #0
    lda T_EL
    cmp T_SM
    bcc trp_cls             ; short
    inx
    cmp T_ML
    bcc trp_cls             ; medium
    inx                     ; long
trp_cls:
    txa                     ; A = 0 short, 1 medium, 2 long
    rts
trp_gap:
    lda #3                  ; 3: no pulse, but a gap
    rts

; A = CIA 1's flags: back with them >> 2 (so C = timer B ran out); a jiffy
; (timer A) is counted
t_flags:
    lsr a                   ; bit 0, timer A
    bcc ti_nt               ; timer A has not run out
    inc T_TICK              ; one more tick
    bne ti_nt               ; no carry
    inc T_TICKH             ; high byte of the ticks
ti_nt:
    lsr a                   ; bit 1, timer B
    rts

; --- one pulse out: X = 0 short, 1 medium, 2 long -------------------------
; timer B runs continuously; its latch holds the half period of the pulse
; being written, and each underflow toggles the write line
; (PAL and NTSC use the same counts)
t_half_lo:
    .byte 191, 7, 87        ; half periods - 1: 191, 263, 343
.table
t_half_hi:
    .byte 0, 1, 1           ; high bytes

; In: X = the kind of pulse. Out: X, Y kept.
t_put:
    lda t_half_lo,x         ; taken over at the next underflow
    sta $DC06
    lda t_half_hi,x
    sta $DC07
    jsr t_half              ; the first half, then fall into the second
t_half:
    lda $DC0D               ; wait for a flag
    beq t_half
    jsr t_flags             ; C = timer B's
    bcc t_half              ; it was the jiffy timer
    lda $01                 ; turn the write line over
    eor #$08                ; bit 3
    sta $01
    rts

; --- one byte out (A): marker, 8 bits, check bit ---------------------------
; Out: X changed. The caller must be back within the last half pulse.
tape_write_byte:
    sta T_BYTE
    ldx #2                  ; the marker: a long pulse,
    jsr t_put
    jsr stop_row            ; STOP into $91, after the long pulse: there is
    ldx #1                  ; least hurry here
    jsr t_put               ; then a medium one
    lda #8                  ; eight bits
    sta T_CNT
    lda #1                  ; starts at 1, so that the check bit
    sta T_ONES              ; comes out as 1 for an even count
twb_bit:
    lsr T_BYTE              ; lowest bit first, into C
    lda #0
    rol a                   ; A = the bit
    jsr t_wbit
    dec T_CNT
    bne twb_bit
    lda T_ONES              ; 1 when the count of 1s so far is even
    and #1                  ; falls into t_wbit for the check bit
t_wbit:                     ; A = bit: 0 = S M, 1 = M S (t_put keeps X)
    tax                     ; the first pulse: 0 short, 1 medium
    beq twbit_0
    inc T_ONES              ; one more 1 bit
twbit_0:
    jsr t_put
    txa
    eor #1                  ; the other kind second
    tax
    jmp t_put

; T_LEAD/T_LEADH short pulses
; T_RUN at the block's first byte, the checksum 0; A = 0
t_first:
    lda T_BEG               ; the first address, low byte
    sta T_RUN               ; T_RUN walks through the block
    lda T_BEG+1             ; high byte
    sta T_RUN+1
    lda #0                  ; the checksum
    sta T_CHK               ; starts at 0
    rts
t_wlead:                    ; T_LEAD + 256 * T_LEADH short pulses (T_LEAD 0:
    ldx #0                  ; 256 more)
    jsr t_put               ; one pulse
    dec T_LEAD              ; count them
    bne t_wlead
    dec T_LEADH             ; 256 of them done
    bpl t_wlead             ; and the last lot, too
    rts

; --- one block out, both copies: T_BEG..T_END, first leader T_LEAD --------
; C set if STOP was pressed
;
; One copy: leader, countdown $89-$81, the data, checksum, end marker. Then
; the same with a short leader and countdown $09-$01.
t_wblock:
    lda #$89                ; the first copy
    sta T_CD
twk_copy:
    jsr t_wlead             ; the leader
twk_cd:
    lda T_CD                ; the countdown byte
    jsr tape_write_byte
    dec T_CD
    lda T_CD                ; (written before it was counted down)
    and #$0F                ; until the low digit is 0
    bne twk_cd
    jsr t_first             ; T_RUN = start, checksum 0
twk_data:
    lda T_RUN               ; at the end?
    cmp T_END
    lda T_RUN+1
    sbc T_END+1
    bcs twk_sum             ; C set: all written
    lda $91                 ; (within 190 cycles of the byte before, or its
    cmp #$7F                ; first pulse gets the wrong length)
    beq twk_stop            ; (C set)
    ldy #0
    lda (T_RUN),y
    eor T_CHK               ; the checksum is the XOR of all bytes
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
    lda #0                  ; the leader of the repeat is 79 pulses
    sta T_LEADH
    lda T_CD                ; $80 after the first copy, $00 after the repeat
    beq twk_trail           ; (Z from the LDA) both copies are out
    lda #$09                ; countdown for the repeat
    sta T_CD
    lda #79
    sta T_LEAD
    bne twk_copy            ; (always)
; a last run of short pulses, so the reader is not cut off
twk_trail:
    lda #78
    sta T_LEAD
    jsr t_wlead
    clc                     ; C clear: no STOP
twk_stop:
    rts

; --- one byte in, after its L pulse --------------------------------------
; C clear: A = byte. C set: Z set for the end-of-data marker, clear for bad
; pulses
t_rmark:                    ; the long pulse that starts a byte, then the byte
    jsr tape_read_pulse
    cmp #2                  ; long?
    bne trb_bad
t_calib:                    ; the thresholds from this byte's long pulse, so that
    lda T_EL                ; they follow a tape whose speed changes: 7/8 of it,
    lsr a                   ; and 3/4 of that
    lsr a
    lsr a
    eor #$FF                ; T_EL - T_EL / 8
    sec
    adc T_EL
    sta T_ML                ; medium/long limit
    lsr a                   ; / 4
    lsr a
    eor #$FF                ; and minus a quarter
    sec
    adc T_ML
    sta T_SM                ; short/medium limit
; After the long pulse: medium = a byte follows, short = end of data.
t_rbyte:
    jsr tape_read_pulse
    beq trb_sec             ; short: the end marker (Z set)
    cmp #1
    beq trb_data
trb_bad:
    lda #1                  ; Z clear: a bad pulse
trb_sec:
    sec
    rts
trb_data:
    lda #9                  ; eight bits and the check bit
    sta T_CNT
    lda #0
    sta T_ONES              ; the 1 bits among them
trb_bit:                    ; a pair: S M = 0, M S = 1
    jsr tape_read_pulse     ; the first pulse
    asl a                   ; times 4
    asl a
    pha
    jsr tape_read_pulse     ; the second
    tsx
    ora $0101,x             ; first * 4 + second
    tay                     ; the pair as one number
    pla
    cpy #1                  ; short, medium
    beq trb_0
    cpy #4                  ; medium, short
    bne trb_bad             ; any other pair is an error
    inc T_ONES
    sec                     ; C = 1
    .byte $24               ; BIT zp: skip the CLC
trb_0:
    clc                     ; C = 0
    dec T_CNT               ; (does not touch C)
    beq trb_check           ; the 9th is the check bit: not stored
    ror T_BYTE              ; lowest bit first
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
; Three steps: find a leader and learn the tape's speed from it, check the
; countdown (which also tells the copies apart), then take in the data.
t_rblock:
trk_sync:
    lda #0
    sta T_CNT               ; leader pulses in a row
trk_s:
    lda T_CNT               ; the STOP key at every 8th pulse: with each one the
    and #7                  ; loop would be too slow for a tape that runs fast
    bne trk_rd
    jsr t_stopkey
    bcc trk_rd
    rts                     ; STOP: carry set
trk_rd:
    jsr tape_read_pulse
    cmp #3                  ; a gap: start counting again
    beq trk_sync
    lda T_AVG               ; a leader pulse is within 1/4 of the average
    lsr a
    lsr a
    sta T_TMP               ; the tolerance
    clc                     ; pulse + 1/4 < average: too short
    adc T_EL                ; the pulse just read
    bcs trk_long            ; over 255: certainly not too short
    cmp T_AVG
    bcc trk_jump
trk_long:                   ; pulse - 1/4 >= average: too long (C is set)
    lda T_EL
    sbc T_TMP
    bcc trk_near            ; below 0: not too long
    cmp T_AVG
    bcs trk_jump
trk_near:                   ; the average follows the pulses, a step at a time
    lda T_AVG
    cmp T_EL
    bcs trk_down
    inc T_AVG               ; the pulse was longer
    bcc trk_more            ; (always)
trk_down:
    dec T_AVG               ; the pulse was not longer
trk_more:
    inc T_CNT               ; (stays at 248 to 255)
    bne trk_s
    lda #$F8                ; keep the count from wrapping to 0
    sta T_CNT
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
    cmp #16                 ; fewer than 16: it was not a leader
    bcc trk_rs
    jsr t_calib             ; limits from this pulse, then the byte
    bcs trk_rs
    cmp T_CD                ; the copy we want?
    bne trk_rs              ; the other copy, or a stray byte
    sta T_CHK               ; countdown byte expected next, + 1
; $89 is in; now $88 to $81 have to follow, one after the other.
trk_cd:
    jsr t_rmark
    bcs trk_rs
    adc #1                  ; (C clear)
    cmp T_CHK               ; is what the counter still says
    bne trk_rs
    dec T_CHK
    lda T_CHK
    and #$0F                ; the digit
    cmp #1                  ; down to 1: the countdown is complete
    bne trk_cd
    jsr t_first             ; T_RUN = start, checksum 0, A = 0
    sta T_ERR               ; no errors yet
    sta T_XTRA
    jmp trk_data            ; (a routine cut in two finds room more easily)
trk_data:
    jsr t_rmark             ; A = the next byte
    bcc trk_byte
    beq trk_eod             ; the end marker
trk_bad:
    lda #$10                ; ST bit 4: unreadable
trk_err:                    ; A = error bits to add
    ora T_ERR               ; with those already seen
    sta T_ERR               ; stored
trk_ok:
    clc                     ; C clear: STOP was not pressed
trk_ret:
    rts
; A byte: into the checksum, then to memory (or compared).
trk_byte:
    eor T_CHK               ; (the checksum byte itself makes it 0)
    sta T_CHK
    lda T_RUN               ; past the end of the block?
    cmp T_END
    lda T_RUN+1
    sbc T_END+1
    bcs trk_over            ; yes: normally the checksum byte
    ldy #0
    lda T_BYTE
    ldx T_MODE              ; 0 = LOAD
    bne trk_cmp
    sta (T_RUN),y           ; store it
    jmp trk_adv
trk_cmp:
    cmp (T_RUN),y           ; VERIFY
    beq trk_adv
    lda #$01                ; bit 0: a difference
    jsr trk_err
trk_adv:
    jsr $FCDB               ; T_RUN + 1
trk_stop:                   ; after each byte: a file loaded over $0328 may
    lda T_RUN               ; start itself through the STOP vector (but not
    cmp #$29                ; with only one half of it in)
    beq trk_data
    jsr t_stopkey
    bcc trk_data
    rts                     ; C set: STOP
trk_over:
    inc T_XTRA              ; count it, up to 255
    bne trk_data
    dec T_XTRA              ; stay at 255
    bne trk_data            ; (always)
trk_eod:                    ; data + checksum XOR to zero
    lda T_CHK
    beq trk_sum_ok
    lda #$20                ; ST bit 5: checksum error
    jsr trk_err
trk_sum_ok:
    lda T_XTRA              ; exactly one byte past the end: the checksum
    cmp #1
    beq trk_ok              ; (C clear in that case: fine)
    lda #$04                ; ST bit 2: the block was too short
    bcc trk_err             ; (C from the CMP: fewer than one)
    lda #$08                ; ST bit 3: it was too long
    bne trk_err             ; (always)

; a block into the tape buffer
t_rbuf:
    jsr t_bufptr            ; the 192 bytes of the tape buffer
    lda #0                  ; store, not compare
    sta T_MODE
; read a block, first copy, else its repeat. C set: STOP. T_ERR as above.
t_rboth:
    lda #$89                ; look for the first copy
    sta T_CD
    jsr t_rblock
    bcs trb2_ret            ; STOP
    lda T_ERR
    and #$3C                ; bit 0 (VERIFY) is not a reading error
    beq t_skip              ; the first copy is good
    lda #$09                ; try the repeat
    sta T_CD
    jmp t_rblock            ; its result is the result
; the first copy was good: let the repeat go by all the same. A program that
; starts from the file and reads the tape itself expects what comes after it.
; 276 pulses and 20 for each byte of the block, or until a gap
t_skip:
    jsr t_first             ; T_RUN counts them; A = 0
    sta T_CNT               ; 256 pulses first
tsk_loop:
    jsr t_stopkey
    bcs trb2_ret
    jsr tape_read_pulse
    cmp #3                  ; a gap: the tape has nothing more
    beq tsk_done
    dec T_CNT
    bne tsk_loop
    lda #20                 ; the pulses of one byte
    sta T_CNT
    jsr $FCDB               ; T_RUN + 1
tsk_more:
    lda T_END               ; T_BEG + one for each byte, up to T_END
    cmp T_RUN               ; compare it with the running address
    lda T_END+1             ; high bytes
    sbc T_RUN+1             ; with the borrow
    bcs tsk_loop            ; not there yet
tsk_done:
    clc                     ; C clear: done
trb2_ret:
    rts

; --- messages (only when MSGFLG bit 7 is set: direct mode) ---------------
t_msgs:                     ; bit 7 marks each one's last character
    .byte $0D               ; RETURN
    .text "PRESS"           ; (t_button prints this one first)
    .byte $A0               ; space, the last character
    .text "RECORD & PLAY ON TAP" ; (the PLAY prompt starts at "PLAY")
    .byte $C5               ; E
    .byte $0D
    .text "O"
    .byte $CB               ; K
    .byte $0D
    .text "SEARCHING"
    .byte $A0               ; space
    .text "FOR"
    .byte $A0               ; space
    .byte $0D
    .text "FOUND"
    .byte $A0               ; space
    .byte $0D
    .text "LOADIN"
    .byte $C7               ; G
    .byte $0D
    .text "VERIFYIN"
    .byte $C7               ; G
    .byte $0D
    .text "SAVING"
    .byte $A0               ; space

t_lmsg:                     ; LOADING or VERIFYING
    ldy #m_load
    lda VERCK               ; 0 = LOAD, 1 = VERIFY
    beq t_msg
    ldy #m_verify
t_msg:                      ; Y = offset in t_msgs (scr_chrout keeps X and Y,
                            ; and callers of $F5AF and $F5D2 count on X)
    bit MSGFLG
    bpl tmsg_done           ; not in direct mode: say nothing
tmsg_loop:
    lda t_msgs,y
    pha                     ; keep bit 7
    and #$7F
    jsr scr_chrout
    iny
    pla                     ; N = it was the last character
    bpl tmsg_loop
tmsg_done:
    rts

; "SEARCHING [FOR name]" and "LOADING" / "VERIFYING" (VERCK), for the tape
; and for serial devices
t_srch:                     ; (t_msg and t_name test MSGFLG)
    ldy #m_search
    jsr t_msg
    lda FNLEN               ; without a name that is all
    beq tname_done
    ldy #m_for
    bne t_label             ; (always)
t_saving:                   ; SAVING name
    ldy #m_save
t_label:
    jsr t_msg
t_name:                     ; the file name from SETNAM
    bit MSGFLG              ; bit 7: messages on
    bpl tname_done          ; off: print nothing
    ldy #0                  ; from the first character
tname_loop:
    cpy FNLEN               ; all of them printed?
    beq tname_done
    lda (FNADR),y           ; the next character of the name
    jsr scr_chrout          ; on the screen
    iny                     ; (a name has no more than 255)
    bne tname_loop
tname_done:
    rts

t_hname:                    ; the 16-character name in the tape buffer
    bit MSGFLG
    bpl thn_done
    ldy #0
thn_loop:
    lda TAPE_BUF+5,y        ; bytes 5-20 of the header
    jsr scr_chrout          ; on the screen
    iny                     ; the next one
    cpy #16                 ; all 16?
    bne thn_loop
thn_done:
    rts

; wait for a datasette button; X = prompt. C set if STOP was pressed.
t_button:
    jsr t_down              ; a button may be down already
    beq tbt_ok
    txa                     ; keep the prompt
    pha
    ldy #0                  ; "PRESS "
    jsr t_msg
    pla
    tay
    jsr t_msg               ; PLAY ..., or RECORD & PLAY ...
tbt_wait:
    jsr t_stopkey
    bcs tbt_ret             ; C set
    jsr t_down
    bne tbt_wait
    ldy #m_ok               ; OK
    jsr t_msg               ; print it
tbt_ok:
    clc                     ; C clear: a button is down
tbt_ret:
    rts

; Z set when the header name starts with the FNLEN characters of SETNAM
t_match:
    ldy #0
tm_loop:
    cpy FNLEN
    beq tm_no               ; (Z set: all the same)
    lda (FNADR),y
    cmp TAPE_BUF+5,y        ; the name in the header
    bne tm_no               ; another file
    iny                     ; the next character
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
    jsr t_play              ; PRESS PLAY ON TAPE
    bcs t_break             ; STOP
    jsr t_srch              ; SEARCHING FOR name
tsr_any:
    jsr t_begin             ; motor on, interrupts off
tsr_find:
    jsr t_rbuf              ; the next block, into the tape buffer
    bcs tl_stop
    lda T_ERR
    bne tsr_find            ; unreadable: look further
    lda TAPE_BUF            ; its type
    cmp #5                  ; 5 = end of tape
    beq tl_eot
    ora #2                  ; 1 or 3 -> 3 (program), 4 -> 6 (data file)
    cmp T_WANT
    bne tsr_find            ; the other kind of file
tsr_cand:
    ldy #m_found
    jsr t_msg               ; FOUND
    jsr t_hname             ; and its name
    jsr t_pause             ; every FOUND pauses, the stock ROM's too
    bcs tl_stop             ; STOP
    jsr t_match             ; Z set: the wanted name (or none given)
    bne tsr_find            ; look for the next one
    clc                     ; found, C clear
    rts
tl_eot:                     ; end-of-tape header: the stock ROM answers 5 here
    jsr t_end               ; motor off, interrupts as before
    jmp err_not_present     ; A = 5, C set
tl_stop:
    jsr t_end               ; motor off, interrupts as before
t_break:
    lda #0                  ; error 0: stopped by the STOP key
    sec
tl_ret:
    rts

t_bufptr:                   ; T_BEG..T_END = the tape buffer (A kept)
    ldx #<TAPE_BUF          ; low bytes
    stx T_BEG
    ldx #<TAPE_END
    stx T_END
    ldx #>TAPE_BUF          ; (= >TAPE_END)
    stx T_BEG+1             ; high bytes
    stx T_END+1
    rts

; --- LOAD / VERIFY from tape (do_load with FA = 1) --------------------------
tape_load:
    lda #3                  ; a program header
    sta T_WANT
    jsr t_search
    bcs tl_ret              ; STOP or end of tape: A = the error
    ldx TAPE_BUF+1          ; where it goes
    ldy TAPE_BUF+2
    lda TAPE_BUF            ; its type
    cmp #3                  ; type 3: always at its own address
    beq tl_abs
    lda SA                  ; type 1: SA decides
    bne tl_abs
    ldx MEMUSS              ; SA = 0: to the caller's address
    ldy MEMUSS+1
tl_abs:
    stx T_BEG               ; the start
    sty T_BEG+1
    lda TAPE_BUF+3          ; end = start + (header end - header start)
    sec                     ; the length
    sbc TAPE_BUF+1          ; low byte of the header's start
    tax                     ; X = length, low byte
    lda TAPE_BUF+4          ; high bytes
    sbc TAPE_BUF+2          ; with the borrow
    tay                     ; Y = length, high byte
    txa                     ; low byte again
    clc                     ; added to the start
    adc T_BEG               ; + where it is to go
    sta T_END               ; T_END = the end address
    tya                     ; high byte
    adc T_BEG+1             ; with the carry
    sta T_END+1
    jsr t_lmsg              ; LOADING or VERIFYING
tl_read:
    lda VERCK
    sta T_MODE              ; 0 store, 1 compare
    jsr t_rboth
    bcs tl_stop
    lda T_ERR               ; both copies bad, or a difference: bit 4 too
    beq tl_st
    ora #$10
    and #$3C                ; only bits ST has
tl_st:
    jsr st_or
    jsr t_end
    ldx T_END               ; X/Y = the end address + 1
    ldy T_END+1             ; high byte
    stx EAL                 ; also left in $AE/$AF
    sty EAL+1
    clc                     ; no error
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
    jsr t_begin             ; $F84A: motor on, interrupts off
    jsr t_range             ; STAL..EAL
    jmp tl_read
.org $F82E
t_down:                     ; Z set: a datasette button is down
    lda #$10                ; bit 4 of the 6510 port
    bit $01
    rts
.org $F92C                  ; the stock tape IRQ: loaders put this address
    jmp irq_ack_exit        ; back into $0314, so it has to end an IRQ
.org $E68E                  ; (a loader's STOP vector, 37 of the collection's
    lda #1                  ; tapes: never pressed)
    rts
; $FCD1: compare the running address with the end. Out: C set = there.
.org $FCD1
    lda $AC                 ; low bytes
    cmp $AE
    lda $AD                 ; high bytes
    sbc $AF                 ; with the borrow
    rts
; $FCDB: the running address + 1. Out: Z clear unless it became $00xx.
.org $FCDB
    inc $AC                 ; low byte
    bne ti_same             ; no carry
    inc $AD                 ; high byte
ti_same:
    rts

t_range:                    ; STAL..EAL as the block to read or write
    ldx #1                  ; high bytes, then low bytes
ts_addr:
    lda STAL,x              ; start address
    sta T_BEG,x             ; = the block's first byte
    lda EAL,x               ; end address
    sta T_END,x             ; = one past its last
    dex
    bpl ts_addr             ; both bytes
    rts

; --- SAVE to tape (do_save with FA = 1): STAL..EAL ---------------------------
; header type 1 (relocatable) or 3 when SA bit 0 is set; an end-of-tape
; header follows when SA bit 1 is set

t_mkhdr:                    ; A = type
    sta TAPE_BUF            ; byte 0
    ldx #1                  ; start and end address
tmh_addr:
    lda STAL,x              ; bytes 1-2: start
    sta TAPE_BUF+1,x
    lda EAL,x               ; bytes 3-4: end
    sta TAPE_BUF+3,x
    dex
    bpl tmh_addr
; Bytes 5-191: the file name, filled up with spaces.
    ldy #0
tmh_loop:
    lda #$20                ; a space
    cpy FNLEN               ; past the end of the name?
    bcs tmh_put             ; yes: fill up with spaces
    lda (FNADR),y           ; else the next character
tmh_put:
    sta TAPE_BUF+5,y        ; into the header
    iny                     ; the next place
    cpy #187                ; 192 - 5
    bne tmh_loop
    rts

; header A: build it, start the motor and write it (C set: stopped)
t_hdr_go:
    jsr t_mkhdr             ; the header in the tape buffer
    jsr t_begin
t_whdr:                     ; the tape buffer as a block after a header leader
    lda #$69                ; $6900 pulses, about 10 seconds
    .byte $2C               ; BIT abs: skip the next two bytes
t_wbuf:                     ; the tape buffer as a block after a data leader
    lda #$14                ; $1400 pulses, about 2 seconds
    jsr t_bufptr            ; (keeps A)
t_wlen:                     ; T_BEG..T_END after a leader of A * 256 shorts
    sta T_LEADH
    lda #0
    sta T_LEAD
    jmp t_wblock

; The steps: prompt, header, the memory itself, and an end-of-tape header if
; the secondary address asks for one.
tape_save:
    ldx #m_rec              ; PRESS RECORD & PLAY ON TAPE
    jsr t_button
    bcs ts_nogo
    jsr t_saving            ; SAVING name
    lda SA
    and #1                  ; bit 0: 1 = load only where it came from
    asl a                   ; 0 or 2
    ora #1                  ; header type 1 or 3
    jsr t_hdr_go
    bcs ts_stop             ; STOP
    jsr t_range             ; STAL..EAL
    lda #$14
    jsr t_wlen
    bcs ts_stop
    lda SA
    and #2                  ; bit 1: mark the end of the tape
    beq ts_done
    lda #5                  ; header type 5
    jsr t_mkhdr             ; make the header
    jsr t_whdr              ; write it
    bcs ts_stop             ; STOP was pressed
ts_done:
    jsr t_end               ; motor off, interrupts as before
    clc                     ; no error
ts_nogo:                    ; (C set: STOP leaves A = 0)
    rts
ts_stop:
    jmp tl_stop

