; Clean-room number conversions on top of fp.asm: FAC to integer (QINT,
; INT), times / over ten, FAC to text (FOUT) and text to FAC (FIN), and the
; CHRGET routine that BASIC keeps at $73-$8A. Written from the documented
; behaviour; tools/cbm_float.py (fout, fin) is the reference model.


; --- FAC to integer -------------------------------------------------------

; $62-$65 = FAC rounded down to an integer (two's complement, 32 bits).
; FAC exponents above $A0 are taken as $A0.
; The mantissa is shifted right until the point sits behind its last bit. For
; a negative number the result is one lower when a fraction was cut off:
; INT(-1.5) is -2.
fp_qint:
    ldx #0                  ; |x| < 1: 0, or -1 below zero
    lda FACEXP
    beq fq_fill
    cmp #$81                ; exponent $81: 1 or more
    bcs fq_big
    lda FACSGN              ; 0-255, unsigned
    bpl fq_fill
    dex                     ; X = $FF: -1
fq_fill:
    stx $62                 ; the same byte in all four
    stx $63
    stx $64
    stx $65
    rts
fq_big:
    lda #$A0                ; $A0: all 32 bits are before the point
    sec
    sbc FACEXP
    bcs fq_count
    lda #0                  ; larger: do not shift
fq_count:
    tax                     ; places to shift right
    lda FACOV               ; the bits below the mantissa
    sta FPTMP               ; nonzero when a fraction is dropped
fq_bytes:
    cpx #8                  ; whole bytes first
    bcc fq_bits
    lda $65
    ora FPTMP
    sta FPTMP               ; remember what falls out
    lda $64                 ; one byte to the right
    sta $65
    lda $63                 ; the next one
    sta $64
    lda $62                 ; and the next
    sta $63
    lda #0                  ; zeros come in at the top
    sta $62
    txa                     ; the places that are left
    sbc #8                  ; (C set from the CPX)
    tax
    jmp fq_bytes            ; a whole byte again?
fq_bits:
    dex                     ; one place less
    bmi fq_shifted          ; none left
    lsr $62                 ; all 32 bits one place right
    ror $63                 ; the bit that falls out
    ror $64                 ; of one byte
    ror $65                 ; goes into the next
    bcc fq_bits             ; a 0 fell out
    inc FPTMP
    bne fq_bits
    inc FPTMP               ; (it wrapped to 0: make it 1)
    bne fq_bits
fq_shifted:
    lda FACSGN
    bpl fq_done
    lda FPTMP               ; below zero: a dropped fraction rounds away
    beq fq_neg
    jsr fp_inc32
fq_neg:
fp_neg32:                   ; $62-$65 = -$62-$65
    sec                     ; 0 - the number
    lda #0
    sbc $65                 ; the lowest byte first
    sta $65
    lda #0
    sbc $64                 ; with the borrow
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
    cmp #$A0                ; all bits before the point: already whole
    bcs fint_done
    jsr fp_qint
    lda #0
    sta FACOV
    lda $62                 ; the sign of the integer
    asl a
    lda #0
    bcc fint_pos
    jsr fp_neg32            ; the mantissa has to be positive
    lda #$FF
fint_pos:
    sta FACSGN
    lda #$A0                ; the point after 32 bits
    sta FACEXP
    jmp fp_norm
fint_done:
    rts

; --- times and over ten --------------------------------------------------

; FAC = FAC * 10: FAC rounded, times 4 (exponent + 2) plus itself, times 2
fp_mul10:
    jsr fp_round
    jsr fp_facarg           ; ARG = FAC
    lda FACEXP
    beq fm10_done           ; 0 * 10 = 0
    clc
    adc #2                  ; the exponent + 2
    bcs fm10_over           ; too large
    sta FACEXP              ; FAC * 4
    jsr fp_add              ; FAC * 4 + FAC
    inc FACEXP              ; times 2
    beq fm10_over           ; past $FF: too large
fm10_done:
    rts
fm10_over:
    jmp fp_overflow         ; ?OVERFLOW

; FAC = FAC / 10 (FAC rounded first)
fp_div10:
    jsr fp_round
    jsr fp_facarg           ; ARG = the number
    lda #<fc_ten
    ldy #>fc_ten
    jsr fp_ldfac            ; FAC = 10
    jmp fp_div

; ARG = FAC rounded (MOVAF, $BC0C)
fp_movaf:
    jsr fp_round
; ARG = FAC (rounding byte 0)
fp_facarg:
    ldx #6                  ; exponent, mantissa, sign
ffa_copy:
    lda FACEXP+$FFFF,x      ; (FACEXP - 1 + X)
    sta ARGEXP+$FFFF,x      ; (ARGEXP - 1 + X)
    dex
    bne ffa_copy
    stx ARGOV               ; X = 0
    stx FACOV
    rts

; --- FAC to text ----------------------------------------------------------

; STR$(x): x as PRINT shows it (a space or minus first)
fn_str:
    jsr fp_fout             ; A/Y = the text, ending in 0
; a new temporary string holding the zero-terminated text at A/Y
str_text:
    sta INDEX               ; its address
    sty INDEX+1             ; high byte
    ldy #$FF                ; Y = 0 after the INY
st_len:
    iny                     ; look for the 0
    lda (INDEX),y
    bne st_len
    tya                     ; A = the length
    jsr str_alloc           ; (a collection keeps INDEX)
    jsr copy_str
    lda SALEN
    jmp str_made
