; Clean-room number conversions on top of fp.asm: FAC to integer (QINT,
; INT), times / over ten, FAC to text (FOUT) and text to FAC (FIN), and the
; CHRGET routine that BASIC keeps at $73-$8A. Written from the documented
; behaviour; tools/cbm_float.py (fout, fin) is the reference model.


; --- FAC to integer -------------------------------------------------------

; $62-$65 = FAC rounded down to an integer (two's complement, 32 bits).
; FAC exponents above $A0 are taken as $A0.
fp_qint:
    ldx #0                  ; |x| < 1: 0, or -1 below zero
    lda FACEXP
    beq fq_fill
    cmp #$81
    bcs fq_big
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

; ARG = FAC rounded (MOVAF, $BC0C)
fp_movaf:
    jsr fp_round
; ARG = FAC (rounding byte 0)
fp_facarg:
    ldx #6
ffa_copy:
    lda FACEXP+$FFFF,x
    sta ARGEXP+$FFFF,x
    dex
    bne ffa_copy
    stx ARGOV
    stx FACOV
    rts

; --- FAC to text ----------------------------------------------------------

; STR$(x): x as PRINT shows it (a space or minus first)
fn_str:
    jsr fp_fout             ; A/Y = the text, ending in 0
; a new temporary string holding the zero-terminated text at A/Y
str_text:
    sta INDEX
    sty INDEX+1
    ldy #$FF
st_len:
    iny
    lda (INDEX),y
    bne st_len
    tya
    jsr str_alloc           ; (a collection keeps INDEX)
    jsr copy_str
    lda SALEN
    jmp str_made
