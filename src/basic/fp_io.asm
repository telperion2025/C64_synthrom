; Clean-room number conversions on top of fp.asm: FAC to integer (QINT,
; INT), times / over ten, FAC to text (FOUT) and text to FAC (FIN), and the
; CHRGET routine that BASIC keeps at $73-$8A. Written from the documented
; behaviour; tools/cbm_float.py (fout, fin) is the reference model.

FODEXP = $5D        ; decimal exponent while a number is converted
FOIDX  = $5E        ; FIN: digits after the point; FOUT: output index
FOFLAG = $5F        ; FIN: bit 7 point seen, bit 6 minus sign
FOEXP  = $60        ; FIN: the E exponent
FOBUF  = $0100      ; FOUT writes the text here (the documented place)
FODIG  = $0110      ; FOUT's nine digits before they are laid out
TXTPTR = $7A
CHRGET = $0073
CHRGOT = $0079

; --- FAC to integer -------------------------------------------------------

; $62-$65 = FAC rounded down to an integer (two's complement, 32 bits).
; FAC exponents above $A0 are taken as $A0.
fp_qint:
    lda FACEXP
    cmp #$81
    bcs fq_big
    ldx #0                  ; |x| < 1: 0, or -1 below zero
    cmp #0
    beq fq_fill
    lda FACSGN
    bpl fq_fill
    dex
fq_fill:
    stx $62
    stx $63
    stx $64
    stx $65
    rts
fq_big:
    lda #$A0
    sec
    sbc FACEXP
    bcs fq_count
    lda #0
fq_count:
    tax                     ; places to shift right
    lda FACOV
    sta FPTMP               ; nonzero when a fraction is dropped
fq_bytes:
    cpx #8
    bcc fq_bits
    lda $65
    ora FPTMP
    sta FPTMP
    lda $64
    sta $65
    lda $63
    sta $64
    lda $62
    sta $63
    lda #0
    sta $62
    txa
    sbc #8
    tax
    jmp fq_bytes
fq_bits:
    dex
    bmi fq_shifted
    lsr $62
    ror $63
    ror $64
    ror $65
    bcc fq_bits
    inc FPTMP
    bne fq_bits
    inc FPTMP
    bne fq_bits
fq_shifted:
    lda FACSGN
    bpl fq_done
    lda FPTMP               ; below zero: a dropped fraction rounds away
    beq fq_neg
    jsr fp_inc32
fq_neg:
fp_neg32:                   ; $62-$65 = -$62-$65
    sec
    lda #0
    sbc $65
    sta $65
    lda #0
    sbc $64
    sta $64
    lda #0
    sbc $63
    sta $63
    lda #0
    sbc $62
    sta $62
fq_done:
    rts

; FAC = INT(FAC): rounded down to a whole number
fp_int:
    lda FACEXP
    cmp #$A0
    bcs fint_done
    jsr fp_qint
    lda #0
    sta FACOV
    lda $62
    asl a
    lda #0
    bcc fint_pos
    jsr fp_neg32
    lda #$FF
fint_pos:
    sta FACSGN
    lda #$A0
    sta FACEXP
    jmp fp_norm
fint_done:
    rts

; --- times and over ten --------------------------------------------------

; FAC = FAC * 10: FAC rounded, times 4 (exponent + 2) plus itself, times 2
fp_mul10:
    jsr fp_round
    jsr fp_facarg
    lda FACEXP
    beq fm10_done
    clc
    adc #2
    bcs fm10_over
    sta FACEXP
    jsr fp_add
    inc FACEXP
    beq fm10_over
fm10_done:
    rts
fm10_over:
    jmp fp_overflow

; FAC = FAC / 10 (FAC rounded first)
fp_div10:
    jsr fp_round
    jsr fp_facarg
    lda #<fc_ten
    ldy #>fc_ten
    jsr fp_ldfac
    jmp fp_div

; ARG = FAC (rounding byte 0)
fp_facarg:
    ldx #5
ffa_copy:
    lda FACEXP,x
    sta ARGEXP,x
    dex
    bpl ffa_copy
    lda #0
    sta ARGOV
    rts

; --- FAC to text ----------------------------------------------------------

; FAC as BASIC prints it, at $0100, ending in 0: a space or minus, then up
; to nine significant digits, in E notation outside 0.01 .. 999999999.
; Returns A/Y = $0100.
fp_fout:
    ldy #$20
    lda FACSGN
    bpl fo_sign
    ldy #$2D
fo_sign:
    sty FOBUF
    lda #1
    sta FOIDX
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
    lda #<fc_half
    ldy #>fc_half
    jsr fp_addmem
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
    ldx #0                  ; X: digit, Y: power of ten (4 bytes each)
    ldy #0
fo_dig:
    lda #$2F
    sta FODIG,x
fo_sub:
    inc FODIG,x
    sec
    lda $65
    sbc fc_pow+3,y
    sta $65
    lda $64
    sbc fc_pow+2,y
    sta $64
    lda $63
    sbc fc_pow+1,y
    sta $63
    lda $62
    sbc fc_pow,y
    sta $62
    bcs fo_sub
    clc                     ; one too many: add it back
    lda $65
    adc fc_pow+3,y
    sta $65
    lda $64
    adc fc_pow+2,y
    sta $64
    lda $63
    adc fc_pow+1,y
    sta $63
    lda $62
    adc fc_pow,y
    sta $62
    iny
    iny
    iny
    iny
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
    jmp fo_frac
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
    beq fo_fracd
fo_frac:                    ; ".": digits X .. FOEXP
    lda #$2E
    jsr fo_put
fo_fracd:
    lda FODIG,x
    jsr fo_put
    cpx FOEXP
    beq fo_end
    inx
    bne fo_fracd
fo_sci:                     ; d[.ddd]E+nn / E-nn
    lda FODIG
    jsr fo_put
    ldx #0
    cpx FOEXP
    beq fo_exp
    inx
    lda #$2E
    jsr fo_put
fo_scid:
    lda FODIG,x
    jsr fo_put
    cpx FOEXP
    beq fo_exp
    inx
    bne fo_scid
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

