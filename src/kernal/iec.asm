.above $E500              ; see tools/README.md
.timing                 ; cycle-counted: asm6502 warns if a routine here moves across a page
; Clean-room IEC serial bus (M3), rewritten against the documented bus
; protocol (bug 4). Lines on CIA 2 port A, $DD00:
;   outputs (through inverters): bit 3 ATN, bit 4 CLK, bit 5 DATA.
;     Writing 1 PULLS THE LINE LOW (asserts it); 0 releases it.
;   inputs (not inverted): bit 6 CLK, bit 7 DATA. 1 = line high (released).
; Bits 0-1 (VIC bank) and 2 (RS-232 TXD) are preserved on every write.
;
; Byte transfer, talker -> listener(s):
;   talker releases CLK ("ready to send"); listeners release DATA when ready.
;   EOI: talker waits > 200 us without pulling CLK; a listener answers by
;   pulling DATA low for >= 60 us. Talker pulls CLK; 8 bits LSB first, each
;   placed on DATA (released = 1) while CLK is low and valid while CLK is
;   released. After the 8th bit the talker holds CLK low and releases DATA;
;   the listener acknowledges the byte by pulling DATA low within 1 ms.
; Commands go under ATN; devices answer ATN by pulling DATA within 1 ms.



; --- line primitives ---------------------------------------------------
; assert (pull low) or release one output line, keeping the other bits
; (.byte $2C: BIT abs skips the next LDA; it reads RAM or ROM only)
; Pull a line low. The three entries load a different mask and share the rest.
; Out: A = the port as written; X, Y kept.
clk_lo:
    lda #IEC_CLK_OUT        ; CLK
    .byte $2C
data_lo:
    lda #IEC_DATA_OUT       ; DATA
    .byte $2C
atn_lo:
    lda #IEC_ATN            ; ATN
port_set:
    ora IEC_PORT            ; add the bit: the line goes low
    sta IEC_PORT
    rts
; Let a line go; it rises when no device holds it either.
data_hi:
    lda #$DF                ; all but bit 5: DATA
    .byte $2C
clk_hi:
    lda #$EF                ; all but bit 4: CLK
    .byte $2C
atn_hi:
    lda #$F7                ; all but bit 3: ATN
port_clear:
    and IEC_PORT            ; take the bit out: the line is released
    sta IEC_PORT
    rts
; read the inputs until two reads agree: C = DATA, N = CLK (1 = released)
lines_in:                   ; (no RAM used: a program may keep things in $9F)
    lda IEC_PORT            ; one look
    cmp IEC_PORT            ; and another
    bne lines_in            ; lines still settling
    asl a                   ; DATA (bit 7) into C, CLK (bit 6) into N
    rts

; wait A*5+ cycles (roughly A*5 us)
delay:                      ; A = count: about 5 cycles each; X and Y kept
    sec                     ; (LISTEN, SECOND, UNLISTEN and the rest keep
dly_loop:                   ; X and Y, which programs rely on)
    sbc #1                  ; 2 cycles
    bne dly_loop            ; 3 cycles while it loops
    rts                     ; A = 0, Z set
delay_1ms:                  ; ($EEB3) with the JSR, as long as stock's
    lda #182                ; 182 * 5 = 910 cycles, and the calls around it
    jsr delay
    txa                     ; (programs use A = X)
    rts

; --- send one byte (A); EOI if C3PO bit 6 is set by the caller ----------
; Entry: we hold CLK low, DATA released. Exit: CLK low, DATA released.
; In: A = the byte. X and Y are kept, and so is the interrupt state.
; the last byte of a transfer: C set asks for the EOI signal
iec_tx_eoi:
    sec                     ; C set: with EOI
    .byte $24               ; (BIT zp: skips the CLC)
iec_tx:
    clc                     ; C clear: an ordinary byte
iec_tx_go:
    php                     ; X and Y are not touched (CIOUT and friends
    sei                     ; keep them)
tx_masked:
    sta IECBYT              ; the bits are shifted out of here
    ror IECEOI              ; bit 7 = send with EOI
    jsr data_hi             ; DATA is the listeners' line now
    jsr lines_in            ; C = DATA
    bcc tx_present          ; a listener holds DATA low: someone is there
    lda #$80                ; device not present
    bmi tx_error            ; (always)
tx_present:
    jsr clk_hi              ; ready to send
tx_wait_ready:
    jsr lines_in            ; C = DATA
    bcc tx_wait_ready       ; until every listener released DATA
    bit IECEOI              ; bit 7: signal EOI with this byte?
    bpl tx_noeoi            ; no: straight on with the bits
tx_eoi_ack:                 ; hold off > 200 us: listener pulses DATA low
    bit IEC_PORT            ; (tight loops: the pulse is as short as 60 us,
    bmi tx_eoi_ack          ; and the VIC takes 40 of them now and then)
tx_eoi_end:
    bit IEC_PORT
    bpl tx_eoi_end
tx_noeoi:
    jsr clk_lo              ; the first bit is being prepared
    lda #6                  ; the first CLK low phase as long as the others: a
    jsr delay               ; drive that also times the EOI looks at CLK only
    lda #8                  ; every 60 us, and would miss a short one
    sta IECCNT              ; eight bits, lowest first
; One bit: put it on DATA while CLK is low, let CLK go (the listener reads
; now), pull CLK again and free DATA.
tx_bit:
    lda IEC_PORT            ; the port as it is, other lines included
    and #$DF                ; DATA released = 1
    lsr IECBYT              ; the next bit into C
    bcs tx_bit_set
    ora #IEC_DATA_OUT       ; DATA low = 0
tx_bit_set:
    sta IEC_PORT            ; the bit is on the line
    jsr clk_hi              ; bit valid while CLK is released: 26 us (the
    jsr clk_lo              ; protocol asks for 20), low for about 80. Copy
                            ; protections count on a command's duration
    jsr data_hi
    dec IECCNT
    bne tx_bit
    lda #93                 ; frame handshake: DATA low within 1 ms. (A drive
    sec                     ; that has no use for the byte lets go of DATA after
tx_ack:                     ; some 60 us, so the loop is tight: Bazooka Bill)
    bit IEC_PORT            ; N = DATA
    bpl tx_done             ; low: the byte has been taken
    sbc #1                  ; 11 cycles a turn, 93 turns: about 1 ms
    bne tx_ack
    lda #$03                ; write timeout
; No device, or no acknowledge: note it in ST and leave the bus free.
tx_error:
    jsr st_or               ; add it to ST
    jsr clk_hi              ; let go of CLK
    jsr atn_hi              ; and of ATN
tx_done:
    plp                     ; the interrupt state of the caller
    rts

; --- receive one byte (ACPTR) ------------------------------------------
; Entry: talker holds CLK low, we hold DATA low. Exit: A = byte, DATA low.
; Out: A = the byte, C clear. ST bit 6 is set with the last byte (EOI), bits 6
; and 1 when the talker sent nothing at all. X and Y are kept.
iec_acptr:
    php                     ; (interrupts off before anything is pushed;
    sei                     ; X and Y are not touched)
    lda #0
    sta IECEOI              ; no EOI so far
    jsr clk_hi              ; (a program that holds CLK itself would wait for
rx_wait_talker:             ; ever; so it gets a read timeout)
    jsr lines_in            ; N = CLK
    bpl rx_wait_talker      ; talker releases CLK: ready to send
rx_ready:
    jsr data_hi             ; we are ready
    lda #22                 ; the hold-off before the talker must pull CLK
    sta IECCNT
rx_wait_clk:
    jsr lines_in            ; N = CLK
    bpl rx_clk_low          ; low: the first bit is on its way
    dec IECCNT
    bne rx_wait_clk
    bit IECEOI              ; have we been here before?
    bmi rx_timeout          ; second hold-off: the talker is gone
    lda #$80
    sta IECEOI              ; EOI: acknowledge with a DATA pulse
    jsr data_lo
    lda #16                 ; ~80 us
    jsr delay
    beq rx_ready            ; (always: delay ends with A = 0)
rx_timeout:
    jsr data_lo             ; leave the bus as after a normal byte
    lda #0                  ; the byte is 0
    sta IECBYT
    lda #$42                ; read timeout
    bne rx_status           ; (always)
rx_clk_low:
    lda #8                  ; eight bits
    sta IECCNT
rx_bit:                     ; tight loops: the talker's bit window is short.
    bit IEC_PORT            ; BIT: V = CLK in, N = DATA in
    bvc rx_bit              ; wait CLK released: bit valid (DATA set up before)
    lda IEC_PORT            ; read DATA again while it is valid
    asl a                   ; C = DATA
    ror IECBYT              ; lowest bit first: shift in from the left
rx_bit_end:
    bit IEC_PORT            ; V = CLK
    bvs rx_bit_end          ; wait CLK low again
    dec IECCNT
    bne rx_bit
    jsr data_lo             ; byte acknowledge
    bit IECEOI              ; was it announced as the last one?
    bpl rx_done
    lda #$40                ; EOI
rx_status:
    jsr st_or               ; EOI or timeout into ST
rx_done:
    plp                     ; the interrupt state of the caller
    lda IECBYT              ; A = the byte received
    clc                     ; no error
    rts

; --- commands under ATN --------------------------------------------------
; flush a byte CIOUT is still holding, with EOI (it was the last one)
iec_flush:
    bit C3PO                ; bit 7: a byte is waiting
    bpl iflush_done         ; nothing held back
    lda BSOUR
    jsr iec_tx_eoi          ; the last one, so with EOI
    lda #0
    sta C3PO                ; the buffer is empty now
iflush_done:
    rts

; LISTEN: A = device number, sends $20|A under ATN (ATN stays asserted
; for SECOND). TALK: $40|A.
; In: A = device number 4-30. Every device on the bus receives the byte, but
; only the one addressed goes on listening (or talking).
iec_listen:
    ora #$20                ; the LISTEN command
    .byte $2C               ; (BIT abs: skips the ORA)
iec_talk:
    ora #$40                ; the TALK command
; send A under ATN, leaving ATN asserted
iec_atn_cmd:
    php                     ; taken back by tx_masked's PLP
    sei
    bit C3PO                ; is CIOUT holding a byte?
    bpl ac_go               ; (nothing pushed when nothing is held back)
    pha
    jsr iec_flush           ; it was the last of its transfer
    pla
ac_go:
    sta BSOUR               ; the command, until it is sent
    jsr data_hi             ; DATA free, so that the answer shows
    jsr atn_lo              ; attention: every device listens now
    jsr clk_lo              ; CLK low: we are the talker
    jmp cmd_wait            ; devices answer ATN by pulling DATA

; a byte under ATN, 1 ms after the one before, as from stock: a drive that is
; talked to in the middle of its own transfer needs the time. No interrupt in
; that time: it would reach further down the stack than stock's, into a loader
; that sits there (Shamus Case II)
; In: A = the byte to send under ATN.
cmd_tx:
    php
    sei
    sta BSOUR
cmd_wait:                   ; (P is on the stack)
    jsr delay_1ms           ; devices need up to 1 ms to answer
    lda BSOUR
    clc                     ; no EOI under ATN
    jmp tx_masked           ; send it; it restores P and returns

; SECOND: A is sent unchanged under ATN after LISTEN, then ATN released
; In: A = $60 + channel for data, $E0 + channel to close, $F0 + channel to
; open (the name follows as data).
do_second:
    jsr cmd_tx              ; the byte, ATN still low
    jmp atn_hi              ; the command phase is over

; TKSA: A sent unchanged after TALK, then turn the bus around: we pull
; DATA, release ATN and CLK, and wait for the device to take CLK
do_tksa:
    jsr cmd_tx              ; the secondary address
    bit STATUS              ; bit 7: device not present
    bmi tksa_ret            ; nobody answered: do not wait for a talker
    php
    sei                     ; no interrupt during the handover
    jsr data_lo             ; "not ready yet", as the listener we become
    jsr atn_hi              ; the device is to talk now
    jsr clk_hi              ; it takes CLK over
tksa_wait:
    jsr lines_in            ; N = CLK
    bmi tksa_wait           ; wait until it holds CLK low
    plp
tksa_ret:
    rts

; CIOUT: buffer one byte so the last one can go out with EOI
; In: A = the byte. Bytes run one behind: each call sends the byte of the call
; before. Out: A, X, Y kept, C clear.
iec_ciout:
    bit C3PO                ; is one waiting?
    bpl ciout_store         ; no: this is the first
    pha
    lda BSOUR
    jsr iec_tx              ; the byte before goes out without EOI
    pla
ciout_store:
    sta BSOUR               ; this one waits for the next call
    sec                     ; (A stays the byte: programs send it again)
    ror C3PO                ; bit 7 = the buffer is in use
    clc
    rts

; UNLSN: the last buffered byte (with EOI), then "all devices stop listening".
; Out: A changed; X, Y kept.
iec_unlsn:
    lda #$3F                ; the UNLISTEN command
    bne iec_letgo           ; (always)

; UNTLK: "the talker is to stop".
iec_untlk:
    php
    sei
    jsr clk_lo              ; take the clock back from the talker
    jsr atn_lo
    plp
    lda #$5F                ; the UNTALK command
; Send the command, then let go of all three lines.
iec_letgo:
    jsr iec_atn_cmd
iec_release:
    jsr atn_hi              ; end of the command
    lda #8                  ; some 40 us before CLK goes
    jsr delay
    jsr clk_hi
    jmp data_hi

; --- small setters -------------------------------------------------------
st_or:                      ; add the bits in A to ST
    ora STATUS
    sta STATUS
    rts

; --- error exits: carry set, A = KERNAL error number ----------------------
; (each .byte $2C is BIT abs, which skips the next LDX)
;
; The Programmer's Reference Guide lists the numbers.
err_too_many:
    ldx #1                  ; 1: too many open files
    .byte $2C
err_open:
    ldx #2                  ; 2: file already open
    .byte $2C
err_not_found:
    ldx #4                  ; 4: file not found
    .byte $2C
err_not_present:
    ldx #5                  ; 5: device not present
    .byte $2C
err_not_input:
    ldx #6                  ; 6: not an input file
    .byte $2C
err_not_output:
    ldx #7                  ; 7: not an output file
    txa                     ; A (and X) = the error number
    sec                     ; C set: failed
    rts

; --- file table ------------------------------------------------------------
; find LFN A in LAT: Z set and X = slot if found
find_lfn:
    ldx LDTND               ; from the newest file down
fl_loop:
    dex
    bmi fl_ret              ; (not found: X = $FF, Z clear)
    cmp LAT,x               ; the number of this entry
    bne fl_loop
fl_ret:
    rts

; OPEN: LFN/FA/SA from SETLFS, name from SETNAM
; Out: C clear, or C set and A = the error number.
do_open:
    lda #0
    sta STATUS              ; a fresh status for the new file
    lda LFN
    beq err_not_input       ; no file number 0
    jsr find_lfn            ; is the number in use already?
    beq err_open
    ldx LDTND               ; the first free place
    cpx #10                 ; the tables hold ten
    bcs err_too_many
    inc LDTND
    sta LAT,x               ; (A = LFN still)
    lda SA
    ora #$60                ; $60 = the "data" command for the channel
    sta SAT,x
    sta SA
    lda FA
    sta FAT,x               ; the device
    cmp #1
    bne open_not_tape
    jmp tape_open           ; (a failed OPEN leaves the file in the table, as
                            ; stock: a program may go on to CHKIN and CLOSE)
open_not_tape:
    cmp #2                  ; device 2: RS-232
    bne open_not_rs232      ; no
    jmp rs232_open          ; its own OPEN
open_not_rs232:
    cmp #4                  ; from 4 on it is a serial device
    bcc open_ok             ; keyboard, tape, screen: nothing on the bus
    jmp ser_open            ; send the name to the drive
open_ok:
    clc
    rts

; LISTEN FA, then SECOND A
;
; In: A = the secondary command.
fa_listen:
    sta T_TICK              ; (free here; the stack stays shallow, and X and Y
    lda FA                  ; are what the caller of $F3D5 or $F642 put there)
    jsr iec_listen
    lda T_TICK
    jmp do_second           ; and return from there

; LISTEN FA, SECOND A (a CLOSE), UNLISTEN
fa_close:
    jsr fa_listen
    jmp iec_unlsn           ; the command is all there is to say

; ($F3D5) OPEN the file SA on the drive; nothing without a name or without a
; secondary address. C set when no device answered.
.org $F3D5
ser_open:
    lda #0
    sta STATUS
    lda FNLEN
    beq so_ret              ; without a name there is nothing to open
    lda SA
    bmi so_ret              ; SA $FF: no secondary address
    ora #$F0                ; OPEN channel
    jmp fa_open
so_ret:
    clc
    rts

; ($F642) CLOSE the file open on the drive; ($F646) also without a secondary
; address. C clear.
.org $F642
ser_close:
    bit SA                  ; N = bit 7 of the secondary address
    bmi sc_ret              ; opened without one: nothing to close
    lda SA
    and #$EF                ; $6x -> $Ex: CLOSE channel
    ora #$E0                ; the CLOSE command, channel in the low bits
    jsr fa_close            ; LISTEN, the command, UNLISTEN
sc_ret:
    clc                     ; always without an error
    rts

; LISTEN FA, SECOND A (an OPEN), the SETNAM name, UNLISTEN. C set (and the
; bus released) when no device answered.
fa_open:
    jsr fa_listen
    lda STATUS
    bmi fo_absent           ; bit 7: nobody there
    ldy #0
fo_name:
    lda (FNADR),y           ; the name, one byte at a time
    iny
    jsr iec_ciout           ; (keeps X and Y)
    cpy FNLEN               ; the whole name?
    bne fo_name
    jsr iec_unlsn           ; sends the last byte with EOI
    clc
    rts
fo_absent:                  ; (A = the error, C set)
    jmp chkin_absent        ; the bus free, then error 5

; CLOSE: A = logical file number
;
; Closing a file that is not open is no error. Out: C clear.
do_close:
    jsr find_lfn
    bne close_done          ; not in the table
    txa                     ; X = its slot
    pha
    jsr slot_params         ; A = the device; LFN, FA and SA set
    cmp #1
    bne close_not_tape
    jsr tape_close          ; write out what is left in the buffer
    bcc close_slot          ; (always)
close_not_tape:
    cmp #2
    bne close_not_rs232
    jsr rs232_close         ; stop the transfer, give the buffers back
    jmp close_slot
close_not_rs232:
    cmp #4
    bcc close_slot          ; keyboard and screen: only the table entry
    jsr ser_close           ; tell the drive
close_slot:
    pla                     ; the slot
    tax
    dec LDTND               ; one file less
    ldy LDTND               ; move the last entry into the freed slot
    lda SAT,y               ; all three tables
    sta SAT,x               ; secondary address
    lda FAT,y               ; device number
    sta FAT,x               ; into the freed slot
    lda LAT,y               ; logical file number
    sta LAT,x
close_done:
    clc                     ; closing never fails
    rts

; CHKIN: X = logical file number
;
; Make an open file the input. Out: C clear, or C set and A = error.
do_chkin:
    jsr chk_lfn             ; A = its device
    cmp #4                  ; (A = the device: keyboard, RS-232 and screen
    bcs chkin_iec           ; need nothing done)
    cmp #1
    bne chkin_set           ; not the tape: nothing to prepare
    bit T_FILE              ; tape: a file open for reading
    bmi chkin_set           ; bit 7: reading
    jmp err_not_input
chkin_iec:
    jsr iec_talk            ; (A = the device number)
    lda SA
    bmi chkin_nosa          ; bit 7: no secondary address
    jsr do_tksa             ; the channel, and turn the bus around
    jmp chkin_check
chkin_nosa:
    jsr do_second           ; only ends the command phase
chkin_check:
    lda STATUS
    bpl chkin_set           ; bit 7 clear: the device answered
chkin_absent:
    jsr iec_release         ; let go of the bus
    jmp err_not_present     ; ?DEVICE NOT PRESENT
chkin_set:
    lda FA                  ; the file's device
    sta DFLTN               ; CHRIN and GETIN read from here now
    clc
    rts

; CHKOUT: X = logical file number
;
; Make an open file the output. Out: C clear, or C set and A = error.
do_chkout:
    jsr chk_lfn             ; A = its device
    beq chkout_bad          ; keyboard
    cmp #4
    bcs chkout_iec          ; the serial bus
    cmp #1
    bne chkout_set          ; RS-232 and screen: nothing to prepare
    lda T_FILE              ; tape: a file open for writing
    beq chkout_bad          ; no tape file
    bpl chkout_set          ; bit 7 clear: writing (set: reading)
chkout_bad:
    jmp err_not_output      ; ?NOT OUTPUT FILE
chkout_iec:
    jsr iec_listen          ; LISTEN: the device takes the data
    lda SA                  ; its secondary address
    bmi chkout_nosa         ; bit 7: no secondary address
    jsr do_second           ; the channel
    jmp chkout_check
chkout_nosa:
    jsr atn_hi              ; the data phase begins
chkout_check:
    lda STATUS
    bmi chkin_absent        ; bit 7: nobody there
chkout_set:
    lda FA
    sta DFLTO               ; CHROUT writes there now
    clc
    rts

; LOAD and SAVE: STATUS cleared; Z set for the tape; a serial device with a
; name returns Z clear; anything else leaves with the error
ls_device:
    lda #0                  ; no errors yet
    sta STATUS
    lda FA                  ; the device asked for
    cmp #1                  ; 1: the tape
    beq lsd_ret             ; the tape: Z set
    cmp #4
    bcc lsd_bad             ; keyboard, RS-232, screen
    lda FNLEN               ; the serial bus needs a name
    beq lsd_noname
lsd_ret:
    rts
; the caller's caller gets the error: file not open, no file name, bad device
chk_none:
    ldx #3                  ; 3: file not open
    .byte $2C               ; (BIT abs: skips the LDX)
lsd_noname:
    ldx #8                  ; 8: missing file name
    .byte $2C
lsd_bad:
    ldx #9                  ; 9: illegal device number
    pla                     ; drop the return address of the routine
    pla                     ; that asked, so its caller gets the error
    txa                     ; A (and X) = the error number
    sec
    rts

; X = logical file number: its device and addresses, A = FA (Z from it);
; not open: the error, to CHKIN's or CHKOUT's caller
chk_lfn:
    lda #0
    sta STATUS
    txa                     ; the file number
    jsr find_lfn
    bne chk_none            ; not in the table
; X = slot: copy its LA/FA/SA into LFN/FA/SA
slot_params:                ; (ends with A = FA, Z from it)
    lda SAT,x               ; $60 + channel, or $FF
    sta SA                  ; secondary address
    lda LAT,x               ; logical file number
    sta LFN
    lda FAT,x               ; device
    sta FA
    rts

; CLALL: no files are open, then CLRCHN
; (The files are only forgotten, not closed: documented behaviour.)
do_clall:
    lda #0
    sta LDTND               ; the table is empty
; CLRCHN: end serial I/O, back to keyboard and screen
do_clrchn:
    lda DFLTO               ; where output went
    cmp #4
    bcc clrchn_in           ; not to the serial bus
    jsr iec_unlsn
clrchn_in:
    lda DFLTN               ; where input came from
    cmp #4
    bcc clrchn_set
    jsr iec_untlk
clrchn_set:
    lda #0                  ; 0 = the keyboard
    sta DFLTN
    ldx #3                  ; (programs use the 3 in X)
    stx DFLTO               ; 3 = the screen
    sec
    rts

; CHRIN / GETIN / CHROUT route by DFLTN / DFLTO
; CHRIN: one byte from the current input device. The keyboard waits for a
; whole line (kbd_chrin). Out: A = the byte, C clear.
do_chrin:
    lda DFLTN
    bne chrin_dev           ; 0 = the keyboard
    jmp kbd_chrin           ; a line from the screen editor
chrin_dev:
    cmp #1                  ; 1: the tape
    bne chrin_not_tape
    jmp tape_chrin          ; a byte from the tape buffer
chrin_not_tape:
    cmp #2                  ; 2: RS-232
    bne chrin_not_rs232
    jmp rs232_in            ; never waits: 0 and status bit 3 when empty
chrin_not_rs232:
    cmp #4
    bcc chrin_none          ; the screen: nothing to read here
    lda STATUS              ; anything in ST ends the transfer
    beq chrin_rx            ; ST still 0: read on
    jmp chrin_cr            ; else a RETURN comes back
chrin_rx:
    jmp iec_acptr           ; the next byte from the bus
chrin_none:
    lda #0                  ; a 0 byte
    clc                     ; no error
    rts

.org $F1B1                  ; (a loader's STOP vector: never pressed)
chrin_cr:
    lda #$0D                ; after EOI or an error: end of line
    clc
    rts
; GETIN: like CHRIN, but the keyboard answers at once: 0 if no key is waiting.
.org $F13E
do_getin:
    lda DFLTN
    bne getin_dev
    jmp kbd_getin           ; ($F142: programs come in here too)
getin_dev:
    jmp chrin_dev           ; no difference for the other devices

; CHROUT: one byte to the current output device. In: A = the byte. Out: A, X
; and Y kept, C clear.
do_chrout:
    pha
    lda DFLTO
    cmp #3                  ; the usual case first
    bne chrout_dev          ; not the screen
    pla                     ; the character again
    jmp scr_chrout          ; through the screen editor
chrout_dev:
    pla                     ; the character
    sta DATA                ; the byte, while X and Y are saved
    txa                     ; save X
    pha
    tya                     ; save Y
    pha
    lda DATA                ; A = the byte
    ldx DFLTO               ; X = the output device
    beq chrout_done         ; the keyboard: dropped
    cpx #1
    bne chrout_iec
    jsr tape_chrout         ; into the tape buffer
    bcc chrout_done         ; (always)
chrout_iec:
    cpx #2                  ; 2: RS-232
    bne chrout_serial       ; no: a serial device
    jsr rs232_out           ; into the transmit buffer
    jmp chrout_done
chrout_serial:
    jsr iec_ciout           ; into CIOUT's buffer
chrout_done:
    pla                     ; Y, X and A as they were
    tay                     ; Y back
    pla
    tax                     ; X back
    lda DATA                ; A = the byte, as at the start
    clc                     ; no error
    rts

; --- LOAD / VERIFY (bug 5) -------------------------------------------------
; A = 0 load, 1 verify. SA = 0: load at X/Y; else at the file's own address.
; Returns X/Y = end address + 1, carry clear; or carry set, A = error.
;
; The steps for a serial device: OPEN the name on channel 0, TALK, read two
; bytes of address, then data until EOI, then CLOSE. ST bits: 6 = end of file
; (normal), 1 = time-out, 4 = verify mismatch, 7 = no device.
do_load:
    sta VERCK
    jsr ls_device           ; Z set: tape; errors leave from there
    bne load_serial
    jmp tape_load
load_absent:
    rts                     ; (C set, A = 5 from fa_open)
load_serial:
    jsr t_srch              ; (direct mode only, as on tape)
    ldx SA                  ; (X is kept until the address is known: programs
    lda #$60                ; load the next file without SETLFS, and then
    sta SA                  ; count on SA being $60)
    lda #$F0                ; OPEN channel 0 (load)
    jsr fa_open             ; name to the drive
    bcs load_absent         ; no device
    lda FA
    jsr iec_talk            ; now the drive talks
    lda #$60                ; data on channel 0
    jsr do_tksa
    jsr iec_acptr           ; the first byte: address, low
    sta EAL
    lda STATUS
    and #$02                ; bit 1: time-out, the file does not exist
    beq load_hdr_hi
    jsr load_close          ; nothing came: file not found
    jmp err_not_found
load_hdr_hi:
    jsr t_lmsg              ; LOADING or VERIFYING
    jsr iec_acptr           ; address, high
    sta EAL+1
    txa                     ; the SA given
    bne load_data           ; not 0: keep the file's own address
    ldy MEMUSS+1            ; where the caller wants it
    lda MEMUSS              ; low byte
    sty EAL+1               ; the load address becomes
    sta EAL                 ; the running address
load_data:
    lda STATUS              ; anything wrong so far?
    and #$42                ; EOI or time-out already
    bne load_end            ; file shorter than its header
load_byte:                  ; STOP, through its vector: files that load over
    lda EAL                 ; $0328 start themselves here (but not with only
    eor #$29                ; one half of it in). As on stock A = 0, Z set, C
    bne load_stopchk        ; clear and X = the byte before: some loaders
    lda EAL+1               ; decode the file through this call, so it is
    eor #3                  ; left out at $0329 alone
    beq load_rx
load_stopchk:
    lda #0
    jsr $FFE1               ; STOP
    beq load_stop           ; Z set: pressed
load_rx:
    jsr iec_acptr           ; A = the next byte
    tax                     ; keep it
    lda STATUS
    and #$02
    bne load_end            ; timeout: no byte
    txa
    ldy VERCK               ; 0 = LOAD, and then also the index
    bne load_verify
    sta (EAL),y             ; store it
    beq load_next           ; (always: Z from LDY VERCK)
load_verify:
    ldy #0
    cmp (EAL),y             ; compare with memory
    beq load_next
    lda #$10                ; verify error
    jsr st_or
load_next:
    inc EAL                 ; the next address
    bne load_eoi_chk
    inc EAL+1
load_eoi_chk:
    bit STATUS              ; V = bit 6, EOI
    bvc load_byte           ; more to come
load_end:                   ; no interrupt from here to the return, and
    sei                     ; the stack no deeper than stock's ($01ED): a
    jsr iec_untlk           ; program loaded over page 1 relies on it
    lda #$E0                ; CLOSE channel 0
    jsr fa_listen           ; (not fa_close: the stack stays shallow)
    jsr iec_unlsn           ; UNLISTEN
    cli                     ; interrupts on again
    jmp load_done
load_stop:
    jsr load_close          ; close the file on the drive
    jmp t_break             ; A = 0, C set
; close the file after an error or STOP
load_close:
    jsr iec_untlk
    jmp ser_close           ; channel 0 (SA is $60)

.org $F5A9                  ; (programs end their own loaders here)
; Out: X/Y = the address after the last byte, C clear.
load_done:
    clc                     ; no error
    ldx EAL                 ; X = low byte of the end
    ldy EAL+1               ; Y = high byte
    rts

; What LOAD and SAVE do before they go through their vectors: programs that
; put their own routine there find the address in MEMUSS, or the range in
; STAL and EAL, as after the stock entries
load_go:
    stx MEMUSS              ; where to load, if SA is 0
    sty MEMUSS+1
    jmp ($0330)             ; do_load, unless a program changed it
; In: A = the zero-page address of a pointer to the start; X/Y = the end
; address + 1.
save_go:
    stx EAL
    sty EAL+1
    tax                     ; the pointer's own address
    lda $01,x               ; high byte of the start
    sta STAL+1
    lda $00,x               ; low byte
    sta STAL
    jmp ($0332)             ; do_save, unless a program changed it

; --- SAVE -------------------------------------------------------------------
; (entered through $0332, with the range in STAL and EAL)
; The first two bytes of the file are its load address; then the memory from
; STAL up to but not including EAL.
do_save:
    jsr ls_device           ; Z set: tape; errors leave from there
    bne save_serial
    jmp tape_save
save_serial:
    lda #$F1                ; OPEN channel 1 (save)
    jsr fa_open
    bcs save_ret            ; not present
    jsr t_saving            ; SAVING name
    lda #$61                ; data on channel 1
    sta SA
    jsr fa_listen           ; now the drive listens
    lda STAL
    sta $AC                 ; the running address
    jsr iec_ciout           ; the load address first
    lda STAL+1
    sta $AD
    jsr iec_ciout
save_byte:
    jsr $FCD1               ; at the end?
    bcs save_end            ; C set: past the end
    ldy #0
    lda ($AC),y
    jsr iec_ciout           ; out to the drive
    jsr $FCDB               ; next address
    bne save_byte           ; (always)
save_end:
    jsr iec_unlsn           ; the last byte goes with EOI
    jmp ser_close           ; channel 1 (SA is $61); C clear
save_ret:
    rts

; (its CMP #2 is the 2 at $FF09 that a game reads; see rs_wl_mask)
;
; READST. Out: A = the status of the last operation.
.org $FF06
do_readst:                  ; RS-232: its own status, cleared by reading
    lda FA                  ; the device last used
    cmp #2                  ; 2: RS-232
    bne readst_st           ; no: the common ST
    lda RSSTAT              ; its status byte
    pha                     ; keep it
    lda #0
    sta RSSTAT              ; reading it clears it
    pla
    rts
readst_st:
    lda STATUS              ; ST stays as it is
    rts
