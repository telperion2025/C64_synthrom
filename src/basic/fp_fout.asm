; FOUT ($BDDD): FAC as BASIC prints it, at $0100, ending in 0: a space or
; minus, then up to nine significant digits, in E notation outside
; 0.01 .. 999999999. Returns A/Y = $0100. Programs call $BDDF with Y set:
; the sign goes to $00FF+Y and the digits follow it (Y = 0: no sign in the
; text at $0100). Both entries are at the stock addresses.
fp_fouty:
    lda #$20
    ldx FACSGN
    bpl fo_sign
    lda #$2D
fo_sign:
    sta $00FF,y              ; (FOBUF - 1 + Y)
    sty FOIDX
    lda FACEXP
    bne fo_nz
    lda #$30
    jsr fo_put
    jmp fo_end
fo_nz:
    lda #0
    sta FACSGN
    sta FODEXP
    lda #<fc_one            ; below 1: times 10^9 first
    ldy #>fc_one
    jsr fp_cmpmem
    bpl fo_up
    lda #<fc_e9
    ldy #>fc_e9
    jsr fp_mulmem
    lda #$F7                ; -9
    sta FODEXP
fo_up:
    lda #<fc_lo             ; up past 99999999.9
    ldy #>fc_lo
    jsr fp_cmpmem
    beq fo_mul
    bpl fo_down
fo_mul:
    jsr fp_mul10
    dec FODEXP
    jmp fo_up
fo_down:
    lda #<fc_hi             ; down to 999999999.5 or less
    ldy #>fc_hi
    jsr fp_cmpmem
    bmi fo_round
    beq fo_round
    jsr fp_div10
    inc FODEXP
    jmp fo_down
fo_round:
    jsr fp_addhalf
    jsr fp_qint             ; nine digits (or exactly 10^9)
    ldx #3
fo_e9:
    lda $62,x
    cmp fc_int9,x
    bne fo_digits
    dex
    bpl fo_e9
    ldx #3                  ; 10^9: 10^8 and one place more
fo_e8:
    lda fc_int8,x
    sta $62,x
    dex
    bpl fo_e8
    inc FODEXP
fo_digits:
    ldx #0                  ; FPCNT: digit; Y: last byte of the power of ten
    ldy #3
fo_dig:
    lda #$2F
    sta FODIG,x
    stx FPCNT
fo_sub:
    ldx FPCNT
    inc FODIG,x
    ldx #3
    sec
fo_sl:                      ; $62-$65 -= the power
    lda $62,x
    sbc fc_pow,y
    sta $62,x
    dey
    dex
    bpl fo_sl
    iny
    iny
    iny
    iny
    bcs fo_sub
    ldx #3                  ; one too many: add it back
fo_al:
    lda $62,x
    adc fc_pow,y
    sta $62,x
    dey
    dex
    bpl fo_al
    tya                     ; the next power (C set: the add carried out)
    adc #7
    tay
    ldx FPCNT
    inx
    cpx #9
    bne fo_dig
    ldx #8                  ; FOEXP: index of the last digit that is not 0
fo_trim:
    lda FODIG,x
    cmp #$30
    bne fo_trimmed
    dex
    bne fo_trim
fo_trimmed:
    stx FOEXP
    lda FODEXP              ; decimal exponent of the first digit
    clc
    adc #8
    sta FODEXP
    bmi fo_small
    cmp #9
    bcs fo_sci
    ldx #0                  ; 0..8: digits, the point after digit FODEXP
fo_int:
    lda FODIG,x
    cpx FOEXP
    beq fo_intd
    bcc fo_intd
    lda #$30                ; past the last digit: zeros up to the point
fo_intd:
    jsr fo_put
    cpx FODEXP
    beq fo_intdone
    inx
    bne fo_int
fo_intdone:
    cpx FOEXP
    bcs fo_end
    inx
    jsr fo_frac
    beq fo_end              ; (always)
fo_small:
    cmp #$FE                ; -1, -2: a point, zeros, the digits
    bcc fo_sci
    lda #$2E
    jsr fo_put
    ldx FODEXP
fo_zeros:
    inx
    beq fo_alld
    lda #$30
    jsr fo_put
    jmp fo_zeros
fo_alld:
    ldx #0                  ; X = 0: all digits up to the last
    jsr fo_fracd
    beq fo_end              ; (always)
fo_frac:                    ; ".": digits X .. FOEXP; returns Z set
    lda #$2E
    jsr fo_put
fo_fracd:
    lda FODIG,x
    jsr fo_put
    cpx FOEXP
    beq fo_fret
    inx
    bne fo_fracd
fo_fret:
    rts
fo_sci:                     ; d[.ddd]E+nn / E-nn
    lda FODIG
    jsr fo_put
    ldx #0
    cpx FOEXP
    beq fo_exp
    inx
    jsr fo_frac             ; (FOEXP is not 0: it ends at the last digit)
fo_exp:
    lda #$45
    jsr fo_put
    ldy #$2B
    lda FODEXP
    bpl fo_esign
    eor #$FF                ; |exponent|
    clc
    adc #1
    ldy #$2D
fo_esign:
    pha
    tya
    jsr fo_put
    pla
    ldx #$2F
fo_etens:
    inx
    sec
    sbc #10
    bcs fo_etens
    adc #$3A
    pha
    txa
    jsr fo_put
    pla
    jsr fo_put
fo_end:
    lda #0
    jsr fo_put
    lda #<FOBUF
    ldy #>FOBUF
    rts

; FOBUF[FOIDX++] = A
fo_put:
    sty FPTMP
    ldy FOIDX
    sta FOBUF,y
    inc FOIDX
    ldy FPTMP
    rts
