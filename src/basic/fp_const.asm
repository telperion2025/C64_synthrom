; FIN / FOUT constants (data: kept away from pinned addresses)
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
