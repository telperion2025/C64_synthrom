.above $E500              ; see tools/README.md
; Clean-room jiffy clock (M5): TI is a 24-bit little-endian jiffy count at
; $A2 (low) / $A1 / $A0 (high), rolling over at 5,184,000 ($4F1A00, 24 h).
; UDTIM also samples the STOP key column into $91 on every tick.
; No CIA TOD.

; SETTIM: set the jiffy clock.
; In: A = low byte, X = middle, Y = high. Out: all registers kept.
do_settim:
    sta $A2                 ; low byte (counts 60ths of a second)
    stx $A1                 ; middle byte
    sty $A0                 ; high byte
    rts

; RDTIM: read the jiffy clock.
; Out: A = low byte, X = middle, Y = high (the order SETTIM takes).
do_rdtim:
    lda $A2                 ; low byte (counts jiffies)
    ldx $A1                 ; middle byte (256 jiffies)
    ldy $A0                 ; high byte
    rts

; UDTIM: one tick. The IRQ calls this 60 times a second; a program that
; replaces the IRQ handler can call it through the jump table instead.
; Out: $91 = keyboard row byte for the STOP key; A changed.
do_udtim:
    inc $A2                 ; one more jiffy
    bne udt_day             ; no carry out of the low byte
    inc $A1                 ; carry into the middle byte
    bne udt_day
    inc $A0                 ; carry into the high byte
udt_day:
    lda $A2                 ; 24 hours is $4F1A00 jiffies: the clock
    cmp #1                  ; goes back to 0 when it passes that
    lda $A1                 ; three-byte compare: the borrow runs through
    sbc #$1A                ; from low to high, and after the last SBC C is
    lda $A0                 ; clear when the clock is still below $4F1A01
    sbc #$4F
    bcc udt_stop            ; below it: the time stands
; a full day has gone by: start again from midnight
udt_zero:
    lda #0                  ; midnight: all three bytes 0
    sta $A2
    sta $A1
    sta $A0
; Sample the STOP key. CIA 1 port A selects keyboard columns (0 = selected)
; and port B reads the rows (0 = key down). Column 7 is left selected between
; interrupts, so one read is enough; its bit 7 is RUN/STOP itself. The result
; is kept in $91, where the STOP routine looks: $7F means RUN/STOP and nothing
; else in the column.
udt_stop:                   ; ($F6BC)
stop_in:                    ; the row of column 7, which is selected; STOP with
    lda $DC01               ; SHIFT counts as not pressed: it is the RUN key,
    bmi stop_put            ; which must not break the LOAD it starts. (One
    lda #$BD                ; level of calls: the IRQ comes through here)
    sta $DC00               ; columns 1 and 6: the SHIFT keys
    lda $DC01               ; the rows of both SHIFT columns at once
    cmp #$FF                ; C clear: something is down there
    lda #$7F                ; back to column 7, as every scan leaves it
    sta $DC00
    lda $DC01               ; read its row again
    bcs stop_put            ; no key in the SHIFT columns: a real STOP
    ora #$80                ; with SHIFT: pretend RUN/STOP is up
stop_put:
    sta $91                 ; STKEY, which do_stop compares with $7F
    rts

; IRQ: the motor runs while a datasette button is down (so REWIND and
; FAST FORWARD work at READY), but not again after a tape operation
; until the buttons have been let go. (Here, above $E500, because it is part
; of every interrupt: Atomino copies the KERNAL to RAM from $E400 on only)
;
; The 6510's port at $01: bit 4 reads the datasette's button switch (0 = a
; button is down), bit 5 drives the motor (0 = running).
tape_irq_motor:
    lda $01                 ; the 6510 I/O port
    and #$10                ; bit 4: the button switch
    beq tim_down            ; 0: PLAY, REWIND or F.FWD is down
    lda #0                  ; all buttons are up: the interlock ends,
    sta T_LOCK              ; so the next press starts the motor again
; stop the motor (bit 5 = 1); the other port bits stay as they are
tape_motor_off:
    lda $01
    ora #$20                ; bit 5 high: motor off
    sta $01
    rts
tim_down:
    lda T_LOCK              ; a tape operation has finished and the buttons
    bne tim_done            ; have not been let go since: leave the motor alone
; start the motor (bit 5 = 0); the other port bits stay as they are
tape_motor_on:
    lda $01
    and #$DF                ; bit 5 low: motor on
    sta $01
tim_done:
    rts
