; Text to FAC (FIN), CHRGET and the conversion constants; see fp_io.asm.

; --- text to FAC ----------------------------------------------------------

; FAC = the number at TXTPTR (read with CHRGET/CHRGOT: spaces skipped), as
; BASIC reads one: digits, a point, E with a sign and up to two digits; a
; leading minus or plus (character or token). TXTPTR ends on the first
; character that is not part of it.
; The digits are taken as one whole number, whatever the point; then it is
; multiplied or divided by ten as often as the point and the exponent ask.
fp_fin:
    jsr fp_zero             ; FAC = 0, A = 0
    sta FOIDX               ; no digits after the point
    sta FOFLAG              ; no point, no minus
    sta FOEXP               ; exponent 0
    jsr CHRGOT
    bcc fi_char             ; a digit
    cmp #$2D                ; -
    beq fi_minus            ; 0-255, unsigned
    cmp #$AB                ; - as a token
    beq fi_minus
    cmp #$2B                ; +
    beq fi_sign
    cmp #$AA                ; + as a token
    beq fi_sign
    bne fi_notdig           ; (always)
fi_minus:
    lda #$40                ; bit 6: negative
    sta FOFLAG
fi_sign:
    jsr CHRGET
fi_char:
    bcs fi_notdig           ; C set: not a digit
    pha                     ; a digit: FAC = FAC * 10 + digit
    jsr fp_mul10
    jsr fp_round
    jsr fp_facarg           ; ARG = FAC * 10
    pla
    and #$0F                ; "0"-"9" to 0-9
    tay
    lda #0
    jsr fp_from_ay          ; FAC = the digit
    jsr fp_add
    bit FOFLAG              ; bit 7: was there a point?
    bpl fi_next
    inc FOIDX               ; after the point
fi_next:
    jsr CHRGET
    jmp fi_char
fi_notdig:
    cmp #$2E                ; .
    bne fi_e
    bit FOFLAG
    bmi fi_scale            ; a second point ends the number
    lda FOFLAG
    ora #$80
    sta FOFLAG
    bne fi_next             ; (always)
fi_e:
    cmp #$45                ; E
    bne fi_scale
    jsr CHRGET
    ldx #0                  ; X: $FF for a minus exponent
    bcc fi_edig             ; a digit: no sign
    cmp #$2D                ; -
    beq fi_eminus
    cmp #$AB                ; - as a token
    beq fi_eminus
    cmp #$2B                ; +
    beq fi_esign
    cmp #$AA                ; + as a token
    beq fi_esign
    bne fi_edone            ; (always)
fi_eminus:
    dex                     ; X = $FF
fi_esign:
    jsr CHRGET
fi_edig:
    bcs fi_edone
    and #$0F                ; FOEXP = FOEXP * 10 + digit; past two digits
    sta FPTMP               ; it is held at 60 (beyond any float)
    lda FOEXP               ; the exponent so far
    cmp #10                 ; two digits already?
    bcc fi_emul             ; no
    lda #60                 ; enough to overflow, or to become 0
    sta FOEXP
    bne fi_enext
fi_emul:
    asl a                   ; * 2
    asl a                   ; * 4
    adc FOEXP               ; * 5 (C clear: small numbers)
    asl a                   ; * 10
    adc FPTMP               ; + the digit
    sta FOEXP
fi_enext:
    jsr CHRGET              ; the next character
    jmp fi_edig             ; a digit, too?
fi_edone:
    txa                     ; was there a minus?
    bpl fi_scale
    lda #0                  ; minus: FOEXP = -FOEXP
    sec
    sbc FOEXP
    sta FOEXP
; Bring the point to its place.
fi_scale:
    lda FOEXP               ; places = exponent - digits after the point
    sec
    sbc FOIDX               ; - the digits after the point
    sta FOEXP               ; how many tens are missing
fi_up:
    lda FOEXP               ; still to do
    beq fi_sgn              ; 0: it is in place
    bmi fi_down             ; negative: divide
    jsr fp_mul10            ; FAC * 10
    dec FOEXP
    jmp fi_up
fi_down:
    jsr fp_div10            ; FAC / 10
    inc FOEXP               ; up to 0
    bne fi_down
fi_sgn:
    bit FOFLAG              ; V = bit 6, the minus sign
    bvc fin_done
    jsr fp_negop
fin_done:
    jmp CHRGOT              ; the character that ended the number

