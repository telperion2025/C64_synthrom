; Text to FAC (FIN), CHRGET and the conversion constants; see fp_io.asm.

; --- text to FAC ----------------------------------------------------------

; FAC = the number at TXTPTR (read with CHRGET/CHRGOT: spaces skipped), as
; BASIC reads one: digits, a point, E with a sign and up to two digits; a
; leading minus or plus (character or token). TXTPTR ends on the first
; character that is not part of it.
fp_fin:
    jsr fp_zero
    sta FOIDX
    sta FOFLAG
    sta FOEXP
    jsr CHRGOT
    bcc fi_char
    cmp #$2D
    beq fi_minus
    cmp #$AB
    beq fi_minus
    cmp #$2B
    beq fi_sign
    cmp #$AA
    beq fi_sign
    bne fi_notdig           ; (always)
fi_minus:
    lda #$40
    sta FOFLAG
fi_sign:
    jsr CHRGET
fi_char:
    bcs fi_notdig
    pha                     ; a digit: FAC = FAC * 10 + digit
    jsr fp_mul10
    jsr fp_round
    jsr fp_facarg
    pla
    and #$0F
    tay
    lda #0
    jsr fp_from_ay
    jsr fp_add
    bit FOFLAG
    bpl fi_next
    inc FOIDX               ; after the point
fi_next:
    jsr CHRGET
    jmp fi_char
fi_notdig:
    cmp #$2E
    bne fi_e
    bit FOFLAG
    bmi fi_scale            ; a second point ends the number
    lda FOFLAG
    ora #$80
    sta FOFLAG
    bne fi_next
fi_e:
    cmp #$45
    bne fi_scale
    jsr CHRGET
    ldx #0                  ; X: $FF for a minus exponent
    bcc fi_edig
    cmp #$2D
    beq fi_eminus
    cmp #$AB
    beq fi_eminus
    cmp #$2B
    beq fi_esign
    cmp #$AA
    beq fi_esign
    bne fi_edone            ; (always)
fi_eminus:
    dex
fi_esign:
    jsr CHRGET
fi_edig:
    bcs fi_edone
    and #$0F                ; FOEXP = FOEXP * 10 + digit; past two digits
    sta FPTMP               ; it is held at 60 (beyond any float)
    lda FOEXP
    cmp #10
    bcc fi_emul
    lda #60
    sta FOEXP
    bne fi_enext
fi_emul:
    asl a
    asl a
    adc FOEXP
    asl a
    adc FPTMP
    sta FOEXP
fi_enext:
    jsr CHRGET
    jmp fi_edig
fi_edone:
    txa
    bpl fi_scale
    lda #0                  ; minus: FOEXP = -FOEXP
    sec
    sbc FOEXP
    sta FOEXP
fi_scale:
    lda FOEXP               ; places = exponent - digits after the point
    sec
    sbc FOIDX
    sta FOEXP
fi_up:
    lda FOEXP
    beq fi_sgn
    bmi fi_down
    jsr fp_mul10
    dec FOEXP
    jmp fi_up
fi_down:
    jsr fp_div10
    inc FOEXP
    bne fi_down
fi_sgn:
    bit FOFLAG
    bvc fin_done
    jsr fp_negop
fin_done:
    jmp CHRGOT

