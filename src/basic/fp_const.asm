; FIN / FOUT constants (data: kept away from pinned addresses)
; --- constants (packed) ---------------------------------------------------
;
; Packed numbers: exponent, then four mantissa bytes; see fp.asm.
fc_one:
    .byte $81, $00, $00, $00, $00 ; 1
fc_half:
    .byte $80, $00, $00, $00, $00 ; 0.5
fc_ten:
    .byte $84, $20, $00, $00, $00 ; 10
fc_e9:
    .byte $9E, $6E, $6B, $28, $00 ; 1000000000
fc_lo:                      ; 99999999.9
    .byte $9B, $3E, $BC, $1F, $FD
fc_hi:                      ; 999999999.5
    .byte $9E, $6E, $6B, $27, $FE
; integers, high byte first
fc_int9:
    .byte $3B, $9A, $CA, $00 ; 1000000000
; Powers of ten from 10^8 down to 1, which FOUT subtracts.
fc_int8:
fc_pow:
    .byte $05, $F5, $E1, $00 ; 100000000
    .byte $00, $98, $96, $80 ; 10000000
    .byte $00, $0F, $42, $40 ; 1000000
    .byte $00, $01, $86, $A0 ; 100000
    .byte $00, $00, $27, $10 ; 10000
    .byte $00, $00, $03, $E8 ; 1000
    .byte $00, $00, $00, $64 ; 100
    .byte $00, $00, $00, $0A ; 10
    .byte $00, $00, $00, $01 ; 1
