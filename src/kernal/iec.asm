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
clk_lo:
    lda #IEC_CLK_OUT
    .byte $2C
data_lo:
    lda #IEC_DATA_OUT
    .byte $2C
atn_lo:
    lda #IEC_ATN
port_set:
    ora IEC_PORT
    sta IEC_PORT
    rts
data_hi:
    lda #$DF
    .byte $2C
clk_hi:
    lda #$EF
    .byte $2C
atn_hi:
    lda #$F7
port_clear:
    and IEC_PORT
    sta IEC_PORT
    rts
; read the inputs until two reads agree: C = DATA, N = CLK (1 = released)
lines_in:                   ; (no RAM used: a program may keep things in $9F)
    lda IEC_PORT
    cmp IEC_PORT
    bne lines_in            ; lines still settling
    asl a
    rts

; wait A*5+ cycles (roughly A*5 us)
delay:                      ; A = count: about 5 cycles each; X and Y kept
    sec                     ; (LISTEN, SECOND, UNLISTEN and the rest keep
dly_loop:                   ; X and Y, which programs rely on)
    sbc #1
    bne dly_loop
    rts
delay_1ms:                  ; ($EEB3) with the JSR, as long as stock's
    lda #182
    jsr delay
    txa                     ; (programs use A = X)
    rts

; --- send one byte (A); EOI if C3PO bit 6 is set by the caller ----------
; Entry: we hold CLK low, DATA released. Exit: CLK low, DATA released.
iec_tx_eoi:
    sec
    .byte $24               ; (BIT zp: skips the CLC)
iec_tx:
    clc
iec_tx_go:
    php                     ; X and Y are not touched (CIOUT and friends
    sei                     ; keep them)
tx_masked:
    sta IECBYT
    ror IECEOI              ; bit 7 = send with EOI
    jsr data_hi
    jsr lines_in
    bcc tx_present          ; a listener holds DATA low: someone is there
    lda #$80                ; device not present
    bmi tx_error            ; (always)
tx_present:
    jsr clk_hi              ; ready to send
tx_wait_ready:
    jsr lines_in
    bcc tx_wait_ready       ; until every listener released DATA
    bit IECEOI
    bpl tx_noeoi
tx_eoi_ack:                 ; hold off > 200 us: listener pulses DATA low
    bit IEC_PORT            ; (tight loops: the pulse is as short as 60 us,
    bmi tx_eoi_ack          ; and the VIC takes 40 of them now and then)
tx_eoi_end:
    bit IEC_PORT
    bpl tx_eoi_end
tx_noeoi:
    jsr clk_lo
    lda #6                  ; the first CLK low phase as long as the others: a
    jsr delay               ; drive that also times the EOI looks at CLK only
    lda #8                  ; every 60 us, and would miss a short one
    sta IECCNT
tx_bit:
    lda IEC_PORT
    and #$DF                ; DATA released = 1
    lsr IECBYT
    bcs tx_bit_set
    ora #IEC_DATA_OUT       ; DATA low = 0
tx_bit_set:
    sta IEC_PORT
    jsr clk_hi              ; bit valid while CLK is released: 26 us (the
    jsr clk_lo              ; protocol asks for 20), low for about 80. Copy
                            ; protections count on a command's duration
    jsr data_hi
    dec IECCNT
    bne tx_bit
    lda #93                 ; frame handshake: DATA low within 1 ms. (A drive
    sec                     ; that has no use for the byte lets go of DATA after
tx_ack:                     ; some 60 us, so the loop is tight: Bazooka Bill)
    bit IEC_PORT
    bpl tx_done
    sbc #1
    bne tx_ack
    lda #$03                ; write timeout
tx_error:
    jsr st_or
    jsr clk_hi
    jsr atn_hi
tx_done:
    plp
    rts

; --- receive one byte (ACPTR) ------------------------------------------
; Entry: talker holds CLK low, we hold DATA low. Exit: A = byte, DATA low.
iec_acptr:
    php                     ; (interrupts off before anything is pushed;
    sei                     ; X and Y are not touched)
    lda #0
    sta IECEOI
    jsr clk_hi              ; (a program that holds CLK itself would wait for
rx_wait_talker:             ; ever; so it gets a read timeout)
    jsr lines_in
    bpl rx_wait_talker      ; talker releases CLK: ready to send
rx_ready:
    jsr data_hi             ; we are ready
    lda #22                 ; the hold-off before the talker must pull CLK
    sta IECCNT
rx_wait_clk:
    jsr lines_in
    bpl rx_clk_low
    dec IECCNT
    bne rx_wait_clk
    bit IECEOI
    bmi rx_timeout          ; second hold-off: the talker is gone
    lda #$80
    sta IECEOI              ; EOI: acknowledge with a DATA pulse
    jsr data_lo
    lda #16                 ; ~80 us
    jsr delay
    beq rx_ready            ; (always: delay ends with A = 0)
rx_timeout:
    jsr data_lo
    lda #0
    sta IECBYT
    lda #$42                ; read timeout
    bne rx_status           ; (always)
rx_clk_low:
    lda #8
    sta IECCNT
rx_bit:                     ; tight loops: the talker's bit window is short.
    bit IEC_PORT            ; BIT: V = CLK in, N = DATA in
    bvc rx_bit              ; wait CLK released: bit valid (DATA set up before)
    lda IEC_PORT
    asl a                   ; C = DATA
    ror IECBYT
rx_bit_end:
    bit IEC_PORT
    bvs rx_bit_end          ; wait CLK low again
    dec IECCNT
    bne rx_bit
    jsr data_lo             ; byte acknowledge
    bit IECEOI
    bpl rx_done
    lda #$40                ; EOI
rx_status:
    jsr st_or
rx_done:
    plp
    lda IECBYT
    clc
    rts

; --- commands under ATN --------------------------------------------------
; flush a byte CIOUT is still holding, with EOI (it was the last one)
iec_flush:
    bit C3PO
    bpl iflush_done
    lda BSOUR
    jsr iec_tx_eoi
    lda #0
    sta C3PO
iflush_done:
    rts

; LISTEN: A = device number, sends $20|A under ATN (ATN stays asserted
; for SECOND). TALK: $40|A.
iec_listen:
    ora #$20
    .byte $2C               ; (BIT abs: skips the ORA)
iec_talk:
    ora #$40
; send A under ATN, leaving ATN asserted
iec_atn_cmd:
    php
    sei
    bit C3PO
    bpl ac_go               ; (nothing pushed when nothing is held back)
    pha
    jsr iec_flush
    pla
ac_go:
    sta BSOUR
    jsr data_hi
    jsr atn_lo
    jsr clk_lo
    jmp cmd_wait            ; devices answer ATN by pulling DATA

; a byte under ATN, 1 ms after the one before, as from stock: a drive that is
; talked to in the middle of its own transfer needs the time. No interrupt in
; that time: it would reach further down the stack than stock's, into a loader
; that sits there (Shamus Case II)
cmd_tx:
    php
    sei
    sta BSOUR
cmd_wait:                   ; (P is on the stack)
    jsr delay_1ms
    lda BSOUR
    clc
    jmp tx_masked

; SECOND: A is sent unchanged under ATN after LISTEN, then ATN released
do_second:
    jsr cmd_tx
    jmp atn_hi

; TKSA: A sent unchanged after TALK, then turn the bus around: we pull
; DATA, release ATN and CLK, and wait for the device to take CLK
do_tksa:
    jsr cmd_tx
    bit STATUS
    bmi tksa_ret            ; nobody answered: do not wait for a talker
    php
    sei
    jsr data_lo
    jsr atn_hi
    jsr clk_hi
tksa_wait:
    jsr lines_in
    bmi tksa_wait
    plp
tksa_ret:
    rts

; CIOUT: buffer one byte so the last one can go out with EOI
iec_ciout:
    bit C3PO
    bpl ciout_store
    pha
    lda BSOUR
    jsr iec_tx
    pla
ciout_store:
    sta BSOUR
    sec                     ; (A stays the byte: programs send it again)
    ror C3PO
    clc
    rts

iec_unlsn:
    lda #$3F
    bne iec_letgo           ; (always)

iec_untlk:
    php
    sei
    jsr clk_lo              ; take the clock back from the talker
    jsr atn_lo
    plp
    lda #$5F
iec_letgo:
    jsr iec_atn_cmd
iec_release:
    jsr atn_hi
    lda #8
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
err_too_many:
    ldx #1
    .byte $2C
err_open:
    ldx #2
    .byte $2C
err_not_found:
    ldx #4
    .byte $2C
err_not_present:
    ldx #5
    .byte $2C
err_not_input:
    ldx #6
    .byte $2C
err_not_output:
    ldx #7
    txa                     ; A (and X) = the error number
    sec
    rts

; --- file table ------------------------------------------------------------
; find LFN A in LAT: Z set and X = slot if found
find_lfn:
    ldx LDTND
fl_loop:
    dex
    bmi fl_ret              ; (not found: X = $FF, Z clear)
    cmp LAT,x
    bne fl_loop
fl_ret:
    rts

; OPEN: LFN/FA/SA from SETLFS, name from SETNAM
do_open:
    lda #0
    sta STATUS
    lda LFN
    beq err_not_input       ; no file number 0
    jsr find_lfn
    beq err_open
    ldx LDTND
    cpx #10
    bcs err_too_many
    inc LDTND
    sta LAT,x               ; (A = LFN still)
    lda SA
    ora #$60
    sta SAT,x
    sta SA
    lda FA
    sta FAT,x
    cmp #1
    bne open_not_tape
    jsr tape_open
    bcs open_absent
    rts
open_not_tape:
    cmp #2
    bne open_not_rs232
    jmp rs232_open
open_not_rs232:
    cmp #4
    bcc open_ok             ; keyboard, tape, screen: nothing on the bus
    jsr ser_open
    bcs open_absent
open_ok:
    clc
    rts
open_absent:                ; give the table entry back (A = the error, C set)
    dec LDTND
    rts

; LISTEN FA, then SECOND A
fa_listen:
    sta T_TICK              ; (free here; the stack stays shallow, and X and Y
    lda FA                  ; are what the caller of $F3D5 or $F642 put there)
    jsr iec_listen
    lda T_TICK
    jmp do_second

; LISTEN FA, SECOND A (a CLOSE), UNLISTEN
fa_close:
    jsr fa_listen
    jmp iec_unlsn

; ($F3D5) OPEN the file SA on the drive; nothing without a name or without a
; secondary address. C set when no device answered.
.org $F3D5
ser_open:
    lda #0
    sta STATUS
    lda FNLEN
    beq so_ret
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
    bit SA
    bmi sc_ret
    lda SA
    and #$EF                ; $6x -> $Ex: CLOSE channel
    ora #$E0
    jsr fa_close
sc_ret:
    clc
    rts

; LISTEN FA, SECOND A (an OPEN), the SETNAM name, UNLISTEN. C set (and the
; bus released) when no device answered.
fa_open:
    jsr fa_listen
    lda STATUS
    bmi fo_absent
    ldy #0
fo_name:
    lda (FNADR),y
    iny
    jsr iec_ciout           ; (keeps X and Y)
    cpy FNLEN
    bne fo_name
    jsr iec_unlsn
    clc
    rts
fo_absent:                  ; (A = the error, C set)
    jmp chkin_absent

; CLOSE: A = logical file number
do_close:
    jsr find_lfn
    bne close_done
    txa
    pha
    jsr slot_params
    cmp #1
    bne close_not_tape
    jsr tape_close
    bcc close_slot          ; (always)
close_not_tape:
    cmp #2
    bne close_not_rs232
    jsr rs232_close
    jmp close_slot
close_not_rs232:
    cmp #4
    bcc close_slot
    jsr ser_close
close_slot:
    pla
    tax
    dec LDTND
    ldy LDTND               ; move the last entry into the freed slot
    lda SAT,y
    sta SAT,x
    lda FAT,y
    sta FAT,x
    lda LAT,y
    sta LAT,x
close_done:
    clc
    rts

; CHKIN: X = logical file number
do_chkin:
    jsr chk_lfn
    cmp #4                  ; (A = the device: keyboard, RS-232 and screen
    bcs chkin_iec           ; need nothing done)
    cmp #1
    bne chkin_set
    bit T_FILE              ; tape: a file open for reading
    bmi chkin_set
    jmp err_not_input
chkin_iec:
    jsr iec_talk
    lda SA
    bmi chkin_nosa
    jsr do_tksa
    jmp chkin_check
chkin_nosa:
    jsr do_second
chkin_check:
    lda STATUS
    bpl chkin_set
chkin_absent:
    jsr iec_release
    jmp err_not_present
chkin_set:
    lda FA
    sta DFLTN
    clc
    rts

; CHKOUT: X = logical file number
do_chkout:
    jsr chk_lfn
    beq chkout_bad          ; keyboard
    cmp #4
    bcs chkout_iec
    cmp #1
    bne chkout_set
    lda T_FILE              ; tape: a file open for writing
    beq chkout_bad
    bpl chkout_set
chkout_bad:
    jmp err_not_output
chkout_iec:
    jsr iec_listen
    lda SA
    bmi chkout_nosa
    jsr do_second
    jmp chkout_check
chkout_nosa:
    jsr atn_hi
chkout_check:
    lda STATUS
    bmi chkin_absent
chkout_set:
    lda FA
    sta DFLTO
    clc
    rts

; LOAD and SAVE: STATUS cleared; Z set for the tape; a serial device with a
; name returns Z clear; anything else leaves with the error
ls_device:
    lda #0
    sta STATUS
    lda FA
    cmp #1
    beq lsd_ret
    cmp #4
    bcc lsd_bad             ; keyboard, RS-232, screen
    lda FNLEN
    beq lsd_noname
lsd_ret:
    rts
; the caller's caller gets the error: file not open, no file name, bad device
chk_none:
    ldx #3
    .byte $2C               ; (BIT abs: skips the LDX)
lsd_noname:
    ldx #8
    .byte $2C
lsd_bad:
    ldx #9
    pla
    pla
    txa                     ; A (and X) = the error number
    sec
    rts

; X = logical file number: its device and addresses, A = FA (Z from it);
; not open: the error, to CHKIN's or CHKOUT's caller
chk_lfn:
    lda #0
    sta STATUS
    txa
    jsr find_lfn
    bne chk_none
; X = slot: copy its LA/FA/SA into LFN/FA/SA
slot_params:                ; (ends with A = FA, Z from it)
    lda SAT,x
    sta SA
    lda LAT,x
    sta LFN
    lda FAT,x
    sta FA
    rts

; CLALL: no files are open, then CLRCHN
do_clall:
    lda #0
    sta LDTND
; CLRCHN: end serial I/O, back to keyboard and screen
do_clrchn:
    lda DFLTO
    cmp #4
    bcc clrchn_in
    jsr iec_unlsn
clrchn_in:
    lda DFLTN
    cmp #4
    bcc clrchn_set
    jsr iec_untlk
clrchn_set:
    lda #0
    sta DFLTN
    ldx #3                  ; (programs use the 3 in X)
    stx DFLTO
    sec
    rts

; CHRIN / GETIN / CHROUT route by DFLTN / DFLTO
do_chrin:
    lda DFLTN
    bne chrin_dev
    jmp kbd_chrin
chrin_dev:
    cmp #1
    bne chrin_not_tape
    jmp tape_chrin
chrin_not_tape:
    cmp #2
    bne chrin_not_rs232
    jmp rs232_in            ; never waits: 0 and status bit 3 when empty
chrin_not_rs232:
    cmp #4
    bcc chrin_none
    lda STATUS
    beq chrin_rx
    jmp chrin_cr
chrin_rx:
    jmp iec_acptr
chrin_none:
    lda #0
    clc
    rts

.org $F1B1                  ; (a loader's STOP vector: never pressed)
chrin_cr:
    lda #$0D                ; after EOI or an error: end of line
    clc
    rts
.org $F13E
do_getin:
    lda DFLTN
    bne getin_dev
    jmp kbd_getin           ; ($F142: programs come in here too)
getin_dev:
    jmp chrin_dev

do_chrout:
    pha
    lda DFLTO
    cmp #3
    bne chrout_dev
    pla
    jmp scr_chrout
chrout_dev:
    pla
    sta DATA
    txa
    pha
    tya
    pha
    lda DATA
    ldx DFLTO
    beq chrout_done         ; the keyboard: dropped
    cpx #1
    bne chrout_iec
    jsr tape_chrout
    bcc chrout_done         ; (always)
chrout_iec:
    cpx #2
    bne chrout_serial
    jsr rs232_out
    jmp chrout_done
chrout_serial:
    jsr iec_ciout
chrout_done:
    pla
    tay
    pla
    tax
    lda DATA
    clc
    rts

; --- LOAD / VERIFY (bug 5) -------------------------------------------------
; A = 0 load, 1 verify. SA = 0: load at X/Y; else at the file's own address.
; Returns X/Y = end address + 1, carry clear; or carry set, A = error.
do_load:
    sta VERCK
    jsr ls_device
    bne load_serial
    jmp tape_load
load_absent:
    rts
load_serial:
    jsr t_srch              ; (direct mode only, as on tape)
    ldx SA                  ; (X is kept until the address is known: programs
    lda #$60                ; load the next file without SETLFS, and then
    sta SA                  ; count on SA being $60)
    lda #$F0                ; OPEN channel 0 (load)
    jsr fa_open
    bcs load_absent
    lda FA
    jsr iec_talk
    lda #$60                ; data on channel 0
    jsr do_tksa
    jsr iec_acptr
    sta EAL
    lda STATUS
    and #$02
    beq load_hdr_hi
    jsr load_close          ; nothing came: file not found
    jmp err_not_found
load_hdr_hi:
    jsr t_lmsg
    jsr iec_acptr
    sta EAL+1
    txa                     ; the SA given
    bne load_data
    ldy MEMUSS+1
    lda MEMUSS
    sty EAL+1
    sta EAL
load_data:
    lda STATUS
    and #$42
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
    jsr $FFE1
    beq load_stop
load_rx:
    jsr iec_acptr
    tax
    lda STATUS
    and #$02
    bne load_end            ; timeout: no byte
    txa
    ldy VERCK
    bne load_verify
    sta (EAL),y
    beq load_next           ; (always: Z from LDY VERCK)
load_verify:
    ldy #0
    cmp (EAL),y
    beq load_next
    lda #$10                ; verify error
    jsr st_or
load_next:
    inc EAL
    bne load_eoi_chk
    inc EAL+1
load_eoi_chk:
    bit STATUS
    bvc load_byte
load_end:                   ; no interrupt from here to the return, and
    sei                     ; the stack no deeper than stock's ($01ED): a
    jsr iec_untlk           ; program loaded over page 1 relies on it
    lda #$E0
    jsr fa_listen           ; (not fa_close: the stack stays shallow)
    jsr iec_unlsn
    cli
    jmp load_done
load_stop:
    jsr load_close
    jmp t_break             ; A = 0, C set
load_close:
    jsr iec_untlk
    jmp ser_close           ; channel 0 (SA is $60)

.org $F5A9                  ; (programs end their own loaders here)
load_done:
    clc
    ldx EAL
    ldy EAL+1
    rts

; What LOAD and SAVE do before they go through their vectors: programs that
; put their own routine there find the address in MEMUSS, or the range in
; STAL and EAL, as after the stock entries
load_go:
    stx MEMUSS
    sty MEMUSS+1
    jmp ($0330)
save_go:
    stx EAL
    sty EAL+1
    tax
    lda $01,x
    sta STAL+1
    lda $00,x
    sta STAL
    jmp ($0332)

; --- SAVE -------------------------------------------------------------------
; (entered through $0332, with the range in STAL and EAL)
do_save:
    jsr ls_device
    bne save_serial
    jmp tape_save
save_serial:
    lda #$F1                ; OPEN channel 1 (save)
    jsr fa_open
    bcs save_ret            ; not present
    jsr t_saving
    lda #$61                ; data on channel 1
    sta SA
    jsr fa_listen
    lda STAL
    sta $AC                 ; the running address
    jsr iec_ciout
    lda STAL+1
    sta $AD
    jsr iec_ciout
save_byte:
    jsr $FCD1               ; at the end?
    bcs save_end
    ldy #0
    lda ($AC),y
    jsr iec_ciout
    jsr $FCDB               ; next address
    bne save_byte           ; (always)
save_end:
    jsr iec_unlsn
    jmp ser_close           ; channel 1 (SA is $61); C clear
save_ret:
    rts

; (its CMP #2 is the 2 at $FF09 that a game reads; see rs_wl_mask)
.org $FF06
do_readst:                  ; RS-232: its own status, cleared by reading
    lda FA
    cmp #2
    bne readst_st
    lda RSSTAT
    pha
    lda #0
    sta RSSTAT
    pla
    rts
readst_st:
    lda STATUS
    rts
