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
RS_B15 = $029F          ; $029F/$02A0 latch for 1.5 bit times (first sample)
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
RS_WL  = $B5            ; word length
RS_RXN = $A7            ; bits per received frame after the start bit
RS_RXC = $A9            ; bits still to sample
RS_RXD = $AA            ; byte being received
RS_RXM = $A8            ; mask of the next data bit
RS_RX1 = $AB            ; 1 bits seen (parity)
RS_PORT_A = $DD00
RS_PORT_B = $DD01

; user-rate form of the standard rates, index 1-10 (entry 0 unused):
; value = clock / (2 * baud) - 100, so bit time = (value + 100) * 2 cycles
rs_ntsc_lo:
    .byte $00,$8F,$3E,$C5,$76,$ED,$45,$F0,$46,$B8,$71
rs_ntsc_hi:
    .byte $00,$27,$1A,$11,$0E,$0C,$06,$02,$01,$00,$00
rs_pal_lo:
    .byte $00,$18,$44,$1A,$EB,$70,$06,$D1,$37,$AE,$69
rs_pal_hi:
    .byte $00,$26,$19,$11,$0D,$0C,$06,$02,$01,$00,$00
rs_wl_mask:                 ; data bits above the word length read as 1s
    .byte $00,$80,$C0,$E0

rs_par_bit:                 ; the parity bit's place for word length 7, 6, 5
    .byte $00,$80,$40,$20

; --- OPEN (do_open, FA = 2) -------------------------------------------------
rs232_open:
    ldy #3
    lda #0
rso_clr:
    sta M51CTR,y
    dey
    bpl rso_clr
    iny
rso_name:                   ; up to 4 parameter bytes from the name
    cpy RS_FNLEN
    beq rso_named
    lda (RS_FNADR),y
    sta M51CTR,y
    iny
    cpy #4
    bne rso_name
rso_named:
    lda M51CTR              ; word length: 8 - control bits 6-5
    asl a
    rol a
    rol a
    rol a
    and #3
    eor #$FF
    sec
    adc #8
    sta RS_WL
    sta RS_RXN
    lda M51CDR              ; + a parity bit
    and #$20
    beq rso_nopar
    inc RS_RXN
rso_nopar:
    ldx RS_RXN
    inc RS_RXN              ; receive: + one stop bit
    inx
    lda M51CTR
    bpl rso_onestop
    inx                     ; send: one or two stop bits
rso_onestop:
    stx BITNUM
    lda M51CTR              ; a standard rate: its user-rate value
    and #$0F
    beq rso_user
    tax
    lda PALNTS
    bne rso_pal
    lda rs_ntsc_lo,x
    sta M51AJB
    lda rs_ntsc_hi,x
    sta M51AJB+1
    jmp rso_user
rso_pal:
    lda rs_pal_lo,x
    sta M51AJB
    lda rs_pal_hi,x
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
rso_baud:                   ; first sample: 1.5 bit times less the NMI's way in
    lda BAUDOF+1
    lsr a
    sta RS_B15+1
    lda BAUDOF
    ror a
    clc
    adc BAUDOF
    sta RS_B15
    lda RS_B15+1
    adc BAUDOF+1
    sta RS_B15+1
    lda RS_B15
    sec
    sbc #40
    sta RS_B15
    bcs rso_b15
    dec RS_B15+1
rso_b15:
    lda #0
    sta RSSTAT
    sta RIDBE
    sta RIDBS
    sta RODBS
    sta RODBE
    lda RIBUF+1             ; buffers from the top of memory, once
    bne rso_have_buf
    ldx $0284
    dex
    stx RIBUF+1
    dex
    stx ROBUF+1
    stx $0284
    lda #0
    sta RIBUF
    sta ROBUF
rso_have_buf:
    lda RS_PORT_A           ; TXD idle (mark)
    ora #$04
    sta RS_PORT_A
    lda #$06                ; RTS and DTR out, both on
    sta $DD03
    ora RS_PORT_B
    sta RS_PORT_B
    lda #$00                ; timers stopped, then the receiver listens
    sta $DD0E
    sta $DD0F
    lda #$10
    jsr rs_enable
    lda M51CDR              ; x-line: is the other end there (DSR)?
    lsr a
    bcc rso_open_ok
    lda RS_PORT_B
    bmi rso_open_ok
    lda #$40
    jsr rs_status
rso_open_ok:
    clc
    rts

; status bits in A on
rs_status:
    ora RSSTAT
    sta RSSTAT
    rts

; x-line: C set (and status bit 6 or 4) unless DSR and CTS are both present
rs_lines:
    lda M51CDR
    lsr a
    bcc rsl_ok
    lda RS_PORT_B
    bmi rsl_dsr
    lda #$40
    bne rsl_no
rsl_dsr:
    and #$40
    bne rsl_ok
    lda #$10
rsl_no:
    jsr rs_status
    sec
    rts
rsl_ok:
    clc
    rts

; turn CIA 2 NMI sources in A on (rs_enable) or off (rs_disable), keeping
; ENABL in step. All sources are masked while ENABL changes, so an NMI
; cannot change it under us; a flag that latched meanwhile fires afterwards.
rs_enable:
    ldx #$7F
    stx $DD0D
    ora ENABL
    jmp rs_set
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

; --- CLOSE ------------------------------------------------------------------
rs232_close:
    lda #$13                ; timer A, timer B, FLAG off
    jsr rs_disable
    lda #$00
    sta $DD0E
    sta $DD0F
    lda RS_PORT_A
    ora #$04
    sta RS_PORT_A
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
    jmp rs_enable
rso_running:
    rts

; --- GETIN / CHRIN (DFLTN = 2): next received byte, or 0 and status bit 3 ---
rs232_in:
    tya
    pha
    ldy RIDBS
    cpy RIDBE
    beq rsi_empty
    lda (RIBUF),y
    inc RIDBS
    jmp rsi_ret
rsi_empty:
    lda RSSTAT
    ora #$08
    sta RSSTAT
    lda #0
rsi_ret:
    sta RS_TMP
    pla
    tay
    lda RS_TMP
    clc
    rts

; --- the NMI side -----------------------------------------------------------
; timer A: one bit out
rs_tx_bit:
    lda RS_TXN
    beq rtx_next
    lsr RS_TXH
    ror RS_TXL
    lda RS_PORT_A
    and #$FB
    bcc rtx_put
    ora #$04
rtx_put:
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
    lda RS_PORT_A
    and #$FB
    sta RS_PORT_A
    rts
rtx_idle:
    lda #$01
    sta $DD0D
    lda ENABL
    and #$FE
    sta ENABL
    lda #$00
    sta $DD0E
    rts

; A = byte -> RS_TXL/RS_TXH (data, parity, stop bits; LSB first), RS_TXN
rs_frame:
    pha
    lda #8
    sec
    sbc RS_WL
    tax
    pla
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
    and #1                  ; 1: odd count
    tay
    lda M51CDR
    and #$C0
    beq rsf_odd
    cmp #$40
    beq rsf_even
    cmp #$80
    beq rsf_done            ; mark: the bit stays 1
    bne rsf_zero            ; space
rsf_odd:
    tya
    bne rsf_zero
    beq rsf_done
rsf_even:
    tya
    bne rsf_done
rsf_zero:                   ; parity bit 0
    txa
    bne rsf_low
    lda RS_TXH
    and #$FE
    sta RS_TXH
    jmp rsf_done
rsf_low:
    lda RS_TXL
    eor rs_par_bit,x
    sta RS_TXL
rsf_done:
    lda BITNUM
    sta RS_TXN
    rts

; FLAG: a start bit began. Sample its bits from 1.5 bit times on.
rs_rx_start:
    lda #$10
    sta $DD0D
    lda ENABL
    and #$EF
    ora #$02
    sta ENABL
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
    lda #$82
    sta $DD0D
    lda RS_RXN
    sta RS_RXC
    lda #0
    sta RS_RXD
    sta RS_RX1
    lda #1
    sta RS_RXM
    rts

; timer B: one bit in (data bits, the parity bit, the stop bit)
rs_rx_bit:
    lda RS_PORT_B
    and #$01
    tax                     ; X = RXD
    dec RS_RXC
    beq rrx_stop
    lda RS_RXC
    cmp #1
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
    rts
rrx_parity:
    txa
    beq rrx_p0
    inc RS_RX1
rrx_p0:
    lda M51CDR
    and #$C0
    beq rrx_odd
    cmp #$40
    beq rrx_even
    cmp #$80
    beq rrx_mark
    txa                     ; space: must be 0
    beq rrx_pok
    bne rrx_pbad
rrx_mark:
    txa
    bne rrx_pok
    beq rrx_pbad
rrx_odd:
    lda RS_RX1
    lsr a
    bcs rrx_pok
    bcc rrx_pbad
rrx_even:
    lda RS_RX1
    lsr a
    bcc rrx_pok
rrx_pbad:
    lda RSSTAT
    ora #$01
    sta RSSTAT
rrx_pok:
    rts
rrx_stop:
    txa
    bne rrx_store
    lda #$02                ; no stop bit: framing error,
    ldx RS_RX1
    bne rrx_frame
    lda #$80                ; or a break if the whole frame was 0
rrx_frame:
    ora RSSTAT
    sta RSSTAT
rrx_store:
    ldy RIDBE
    iny
    cpy RIDBS
    beq rrx_over
    dey
    lda RS_RXD
    sta (RIBUF),y
    inc RIDBE
    jmp rrx_end
rrx_over:
    lda RSSTAT
    ora #$04
    sta RSSTAT
rrx_end:                    ; sampling off; listen for the next start bit
    lda #$02
    sta $DD0D
    lda #$00
    sta $DD0F
    lda $DD0D               ; drop the edges the data bits latched on FLAG,
    and ENABL               ; but not a transmit tick that came meanwhile
    lsr a
    bcc rrx_listen
    jsr rs_tx_bit
rrx_listen:
    lda ENABL
    and #$FD
    ora #$10
    sta ENABL
    lda #$90
    sta $DD0D
    rts

; default NMI handler ($0318): RS-232 sources; anything else is the RESTORE
; key (nmi_restore, kernal.asm)
nmi_handler:
    pha
    txa
    pha
    tya
    pha
    lda $DD0D               ; reading acknowledges CIA 2
    and ENABL
    bne nmi_rs
    jmp nmi_restore         ; not RS-232: the RESTORE key
nmi_rs:
    pha
    lsr a
    bcc nmi_no_tx
    jsr rs_tx_bit
nmi_no_tx:
    pla
    pha
    and #$02
    beq nmi_no_rx
    jsr rs_rx_bit
nmi_no_rx:
    pla
    and #$10
    beq nmi_done
    jsr rs_rx_start
nmi_done:
    pla
    tay
    pla
    tax
    pla
    rti
