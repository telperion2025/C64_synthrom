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
    cmp #$2D
    beq fi_minus
    cmp #$AB
    beq fi_minus
    cmp #$2B
    beq fi_sign
    cmp #$AA
    beq fi_sign
    jsr CHRGOT              ; CHRGOT's flags again
    jmp fi_char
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
    cmp #$2D
    beq fi_eminus
    cmp #$AB
    beq fi_eminus
    cmp #$2B
    beq fi_esign
    cmp #$AA
    beq fi_esign
    jsr CHRGOT
    jmp fi_edig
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

; CHRGET, copied to $73-$8A at cold start. $73: next character; $79:
; this one again (TXTPTR is the operand at $7A/$7B). Spaces are skipped;
; C is clear for a digit, Z is set for ":" and for the end of the line.
; As bytes, because it runs at $73 and uses zero-page forms:
;   $73 inc $7A / bne $79 / inc $7B
;   $79 lda $0200 (the operand is TXTPTR)
;   $7C cmp #" " / beq $73 / cmp #":" / bcs $8A
;   $84 clc / adc #$D0 / sec / sbc #$D0 (C set below "0", A unchanged)
;   $8A rts
chrget_rom:
    .byte $E6, $7A, $D0, $02, $E6, $7B
    .byte $AD, $00, $02
    .byte $C9, $20, $F0, $F3, $C9, $3A, $B0, $06
    .byte $18, $69, $D0, $38, $E9, $D0
    .byte $60
    .byte $80, $4F, $C7, $52, $58   ; RND's first seed ($8B-$8F)

; --- constants (packed) ---------------------------------------------------
fc_one:
    .byte $81, $00, $00, $00, $00
fc_half:
    .byte $80, $00, $00, $00, $00
fc_ten:
    .byte $84, $20, $00, $00, $00
fc_e9:
    .byte $9E, $6E, $6B, $28, $00
fc_lo:                      ; 99999999.9
    .byte $9B, $3E, $BC, $1F, $FD
fc_hi:                      ; 999999999.5
    .byte $9E, $6E, $6B, $27, $FE
; integers, high byte first
fc_int9:
    .byte $3B, $9A, $CA, $00
fc_int8:
fc_pow:
    .byte $05, $F5, $E1, $00
    .byte $00, $98, $96, $80
    .byte $00, $0F, $42, $40
    .byte $00, $01, $86, $A0
    .byte $00, $00, $27, $10
    .byte $00, $00, $03, $E8
    .byte $00, $00, $00, $64
    .byte $00, $00, $00, $0A
    .byte $00, $00, $00, $01
