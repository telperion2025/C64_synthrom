.timing                 ; cycle-counted: asm6502 warns if a routine here moves across a page
; Clean-room RS-232 (M5), written from the documented interface (PRG,
; "RS-232 interface description"; user-port pin-out).
;
; Lines: TXD = CIA 2 port A bit 2 ($DD00, idle 1). RXD = CIA 2 port B bit 0
; ($DD01) and the FLAG pin (a start bit's falling edge). RTS = PB1, DTR = PB2
; (outputs); RI PB3, DCD PB4, CTS PB6, DSR PB7 (inputs).
; Timing: CIA 2 timer A clocks the bits out, timer B samples the bits in;
; both, and FLAG, raise NMIs. CIA 1 (the jiffy clock) is never touched.
;
; OPEN lf,2,sa,"<control><command>[<baud lo><baud hi>]":
;   control $0293: bit 7 two stop bits; bits 6-5 word length (0 = 8 .. 3 = 5);
;                  bits 3-0 baud (1-10 = 50 75 110 134.5 150 300 600 1200
;                  1800 2400; 0 = user rate from $0295/$0296)
;   command $0294: bits 7-5 parity (xx0 none, 001 odd, 011 even, 101 mark,
;                  111 space); bit 0 handshake: 0 3-line, 1 x-line. With
;                  x-line, OPEN notes a missing DSR (status bit 6), and the
;                  transmitter starts only with DSR and CTS present (else
;                  status bit 6 or 4; the bytes wait in the buffer)
; Status $0297 (READST on device 2 returns it and clears it): bit 0 parity
; error, 1 framing error, 2 receive buffer overrun, 3 receive buffer empty,
; 4 CTS missing, 6 DSR missing, 7 break. Buffers: 256 bytes each, receive at ($F7), transmit at ($F9),
; taken from the top of memory by OPEN and given back by CLOSE.

M51CTR = $0293
M51CDR = $0294
M51AJB = $0295
RSSTAT = $0297
BITNUM = $0298          ; bits sent after the start bit
BAUDOF = $0299          ; $0299/$029A cycles per bit (the timers' latch)
RIDBE  = $029B          ; receive buffer: next free index
RIDBS  = $029C          ; receive buffer: next byte to read
RODBS  = $029D          ; transmit buffer: next byte to send
RODBE  = $029E          ; transmit buffer: next free index
RS_B15 = $02A3          ; $02A3/$02A4 latch for 1.5 bit times (first sample)
ENABL  = $02A1          ; CIA 2 interrupt sources RS-232 has turned on
PALNTS = $02A6
RS_TMP = $02A2          ; scratch for the main-line routines
RS_FNLEN = $B7
RS_FNADR = $BB
RIBUF  = $F7
ROBUF  = $F9
RS_TXL = $B6            ; frame being sent, low / high
RS_TXH = $BD
RS_TXN = $B4            ; bits of it still to send
RS_WL  = $B5            ; 8 - word length (control bits 6-5)
RS_RXN = $A7            ; bits per received frame after the start bit
RS_RXC = $A9            ; bits still to sample
RS_RXD = $AA            ; byte being received
RS_RXM = $A8            ; mask of the next data bit (then: the parity bit due)
RS_RX1 = $AB            ; 1 bits seen (parity)
RS_PORT_A = $DD00
RS_PORT_B = $DD01

; user-rate form of the standard rates 1-10, NTSC then PAL:
; value = clock / (2 * baud) - 100, so bit time = (value + 100) * 2 cycles
rs_rate_lo:
    .byte $8F,$3E,$C5,$76,$ED,$45,$F0,$46,$B8,$71
    .byte $18,$44,$1A,$EB,$70,$06,$D1,$37,$AE,$69
; Questprobe patches its RAM copy of the KERNAL at $E701-$E706 and
; $E836-$E838 too (see clr_rows), for the cursor in its text windows. Only
; RS-232 parts, which it does not use, are there
.org $E701
rs_rate_hi:
    .byte $27,$1A,$11,$0E,$0C,$06,$02,$01,$00,$00
    .byte $26,$19,$11,$0D,$0C,$06,$02,$01,$00,$00
.org $FF43                  ; (Rollin tests the joystick with single bytes of
    .byte $08               ; the ROM: 8 here, 2 at $FF09, 4 at $FF4F, 1 at $FF50)
rs_wl_mask:                 ; data bits above the word length read as 1s
    .byte $00,$80,$C0,$E0
.table
rs_par_bit:                 ; the parity bit's place for word length 7, 6, 5
    .byte $00,$80,$40,$20

; --- OPEN (do_open, FA = 2) -------------------------------------------------
rs232_open:
    ldy #0                  ; the name's first 4 bytes are the control and
rso_name:                   ; command registers and the user rate, else 0
    lda #0
    cpy RS_FNLEN
    bcs rso_put
    lda (RS_FNADR),y
rso_put:
    sta M51CTR,y
    iny
    cpy #4
    bne rso_name
    lda M51CTR              ; control bits 6-5 = 8 - word length
    asl a
    rol a
    rol a
    rol a
    and #3
    sta RS_WL
    eor #$FF                ; receive: word length + one stop bit
    sec
    adc #9
    tax
    lda M51CDR              ; + a parity bit
    and #$20
    beq rso_nopar
    inx
rso_nopar:
    stx RS_RXN
    lda M51CTR              ; send: one or two stop bits
    bpl rso_onestop
    inx
rso_onestop:
    stx BITNUM
    and #$0F                ; a standard rate: its user-rate value
    beq rso_user
    tax
    lda PALNTS
    beq rso_ntsc
    txa
    clc
    adc #10
    tax
rso_ntsc:
    lda rs_rate_lo+$FFFF,x
    sta M51AJB
    lda rs_rate_hi+$FFFF,x
    sta M51AJB+1
rso_user:                   ; bit time = (value + 100) * 2 cycles
    lda M51AJB
    clc
    adc #100
    sta BAUDOF
    lda M51AJB+1
    adc #0
    asl BAUDOF
    rol a
    sta BAUDOF+1
    lda M51AJB              ; first sample: 1.5 bit times less the NMI's
    clc                     ; way in = bit time + value + 80
    adc #80
    tax
    lda M51AJB+1
    adc #0
    tay
    txa
    clc
    adc BAUDOF
    sta RS_B15
    tya
    adc BAUDOF+1
    sta RS_B15+1
    lda #0
    sta RSSTAT
    ldx #3                  ; RIDBE, RIDBS, RODBS, RODBE
rso_ptrs:
    sta RIDBE,x
    dex
    bpl rso_ptrs
    lda RIBUF+1             ; buffers from the top of memory, once
    bne rso_have_buf
    sta RIBUF               ; (A = 0)
    sta ROBUF
    ldx $0284
    dex
    stx RIBUF+1
    dex
    stx ROBUF+1
    stx $0284
rso_have_buf:
    jsr rs_idle
    lda #$06                ; RTS and DTR out, both on
    sta $DD03
    ora RS_PORT_B
    sta RS_PORT_B
    lda #$10                ; the receiver listens
    jsr rs_enable
    lda M51CDR              ; x-line: is the other end there (DSR)?
    lsr a
    bcc rso_open_ok
    bit RS_PORT_B
    bmi rso_open_ok
    lda #$40
    jsr rs_status
rso_open_ok:
    clc
    rts

; timers stopped, TXD idle (mark)
rs_idle:
    lda #$00
    sta $DD0E
    sta $DD0F
    lda RS_PORT_A
    ora #$04
    sta RS_PORT_A
    rts

; x-line: C set (and status bit 6 or 4) unless DSR and CTS are both present
rs_lines:
    lda M51CDR
    lsr a
    bcc rsl_ok
    bit RS_PORT_B           ; N = DSR, V = CTS
    bpl rsl_dsr
    bvs rsl_ok
    lda #$10
    .byte $2C               ; (BIT abs: skips the LDA)
rsl_dsr:
    lda #$40
    jsr rs_status
    sec
    rts
rsl_ok:
    clc
    rts

; --- CLOSE ------------------------------------------------------------------
rs232_close:
    lda #$13                ; timer A, timer B, FLAG off
    jsr rs_disable
    jsr rs_idle
    lda RIBUF+1             ; give the buffers back
    beq rsc_nobuf
    inc $0284
    inc $0284
    lda #0
    sta RIBUF+1
    sta ROBUF+1
rsc_nobuf:
    rts

; --- CHROUT (DFLTO = 2): queue A, start the transmitter if it is idle --------
rs232_out:
    pha
rso_full:
    ldy RODBE
    iny
    cpy RODBS
    beq rso_full            ; buffer full: the NMIs are emptying it
    dey
    pla
    sta (ROBUF),y
    inc RODBE
    lda ENABL
    lsr a
    bcs rso_running
    jsr rs_lines            ; x-line: the byte waits until DSR and CTS are on
    bcs rso_running
    ldx BAUDOF
    stx $DD04
    ldx BAUDOF+1
    stx $DD05
    lda #$11                ; force load, continuous, start
    sta $DD0E
    lda #$01
; (into rs_enable)
; turn CIA 2 NMI sources in A on (rs_enable) or off (rs_disable), keeping
; ENABL in step. All sources are masked while ENABL changes, so an NMI
; cannot change it under us; a flag that latched meanwhile fires afterwards.
rs_enable:
    ldx #$7F
    stx $DD0D
    ora ENABL
    bne rs_set              ; (always)
rs_disable:
    eor #$FF
    ldx #$7F
    stx $DD0D
    and ENABL
rs_set:
    sta ENABL
    ora #$80
    sta $DD0D
    rts
rso_running:
    rts

; --- GETIN / CHRIN (DFLTN = 2): next received byte, or 0 and status bit 3 ---
rs232_in:
    sty RS_TMP
    ldy RIDBS
    cpy RIDBE
    bne rsi_have
    lda #$08
    jsr rs_status
    lda #0
    beq rsi_ret             ; (always)
rsi_have:
    lda (RIBUF),y
    inc RIDBS
rsi_ret:
    ldy RS_TMP
    clc
    rts

; --- the NMI side -----------------------------------------------------------
; timer A: one bit out
rs_tx_bit:
    ldy RS_TXN
    beq rtx_next
    lsr RS_TXH
    ror RS_TXL
rtx_put:                    ; C = the bit
    lda RS_PORT_A
    and #$FB
    bcc rtx_low
    ora #$04
rtx_low:
    sta RS_PORT_A
    dec RS_TXN
    rts
rtx_next:                   ; frame done: next byte with its start bit
    ldy RODBS
    cpy RODBE
    beq rtx_idle
    lda (ROBUF),y
    inc RODBS
    jsr rs_frame
    clc                     ; the start bit
    bcc rtx_put
rtx_idle:
    lda #$01
    jsr rs_disable
    lda #$00
    sta $DD0E
    rts

; A = count of 1 bits -> A = the parity bit (0/1) for the command's parity
; (bits 7-6: 00 odd, 01 even, 10 mark, 11 space)
rs_parity:
    and #1
    bit M51CDR
    bmi rsp_fixed
    bvs rsp_ret             ; even: 1 when the count is odd
    eor #1                  ; odd: 1 when the count is even
rsp_ret:
    rts
rsp_fixed:
    lda #1
    bvc rsp_ret             ; mark
    lsr a                   ; space
    rts

; A = byte -> RS_TXL/RS_TXH (data, parity, stop bits; LSB first), RS_TXN
; (the stop bits and its start bit)
rs_frame:
    ldx RS_WL
    ora rs_wl_mask,x
    sta RS_TXL
    lda #$FF
    sta RS_TXH
    lda M51CDR
    and #$20
    beq rsf_done
    lda RS_TXL              ; count the data's 1 bits
    eor rs_wl_mask,x
    ldy #0
rsf_cnt:
    lsr a
    bcc rsf_c0
    iny
rsf_c0:
    cmp #0
    bne rsf_cnt
    tya
    jsr rs_parity
    lsr a
    bcs rsf_done            ; a 1 parity bit: already there
    txa
    bne rsf_low
    dec RS_TXH              ; word length 8: bit 0 of the high byte ($FF -> $FE)
    bne rsf_done            ; (always)
rsf_low:
    lda RS_TXL
    eor rs_par_bit,x
    sta RS_TXL
rsf_done:
    ldx BITNUM
    inx
    stx RS_TXN
    rts

; FLAG: a start bit began. Sample its bits from 1.5 bit times on.
rs_rx_start:
    lda RS_B15
    sta $DD06
    lda RS_B15+1
    sta $DD07
    lda #$11
    sta $DD0F
    lda BAUDOF
    sta $DD06
    lda BAUDOF+1
    sta $DD07
    lda #$10                ; FLAG off, timer B on
    jsr rs_disable
    lda #$02
    jsr rs_enable
    lda RS_RXN
    sta RS_RXC
    ldx #0
    stx RS_RXD
    stx RS_RX1
    inx
    stx RS_RXM
    rts

; timer B: one bit in (data bits, the parity bit, the stop bit)
.org $E836                  ; (see rs_rate_hi)
rs_rx_bit:
    lda RS_PORT_B
    and #$01
    tax                     ; X = RXD
    dec RS_RXC
    beq rrx_stop
    ldy RS_RXC
    dey
    bne rrx_data
    lda M51CDR
    and #$20
    bne rrx_parity
rrx_data:
    txa
    beq rrx_d0
    lda RS_RXM
    ora RS_RXD
    sta RS_RXD
    inc RS_RX1
rrx_d0:
    asl RS_RXM
rrx_ret:
    rts
rrx_parity:
    lda RS_RX1
    jsr rs_parity
    sta RS_RXM
    txa
    beq rrx_p0
    inc RS_RX1              ; (a 1 here: the frame is not a break)
rrx_p0:
    eor RS_RXM
    beq rrx_ret             ; (an RTS above)
    lda #$01                ; parity error
; status bits in A on
rs_status:
    ora RSSTAT
    sta RSSTAT
    rts
rrx_stop:
    txa
    bne rrx_store
    lda #$02                ; no stop bit: framing error,
    ldx RS_RX1
    bne rrx_frame
    lda #$80                ; or a break if the whole frame was 0
rrx_frame:
    jsr rs_status
rrx_store:
    ldy RIDBE
    iny
    cpy RIDBS
    bne rrx_room
    lda #$04                ; receive buffer overrun
    jsr rs_status
    bne rrx_end             ; (always)
rrx_room:
    dey
    lda RS_RXD
    sta (RIBUF),y
    inc RIDBE
rrx_end:                    ; sampling off; listen for the next start bit
    lda #$02
    jsr rs_disable
    lda #$00
    sta $DD0F
    lda $DD0D               ; drop the edges the data bits latched on FLAG,
    and ENABL               ; but not a transmit tick that came meanwhile
    lsr a
    bcc rrx_listen
    jsr rs_tx_bit
rrx_listen:
    lda #$10
    jmp rs_enable

