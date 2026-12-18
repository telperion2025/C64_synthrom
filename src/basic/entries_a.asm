; Adapters for entry points compiled BASIC calls (pinned in entries.asm);
; they fill the room between the pins at $AB25 and $AB3B.
e_prstr:                    ; PRINTSTRS ($AB25): print X characters from (INDEX)
    txa
    jmp str_print
e_ti2fac:                   ; ($AF84) the jiffy clock into FAC's mantissa
    jsr $FFDE
e_copyt:                    ; COPYTIME ($AF87): $63-$65 = Y X A, $62 = 0
    sta $65
    stx $64
    sty $63
    ldy #0
    sty $62
    rts
e_sngflt:                   ; SNGFLT ($B3A2): FAC = Y
    tya
    jmp fac_byte
