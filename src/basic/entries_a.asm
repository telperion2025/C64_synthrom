; Adapters for entry points compiled BASIC calls (pinned in entries.asm);
; they fill the room between the pins at $AB25 and $AB3B.
e_prstr:                    ; PRINTSTRS ($AB25): print X characters from (INDEX)
    txa                     ; the length, where str_print wants it
    jmp str_print
e_ti2fac:                   ; ($AF84) the jiffy clock into FAC's mantissa
    jsr $FFDE               ; RDTIM: A low, X middle, Y high
e_copyt:                    ; COPYTIME ($AF87): $63-$65 = Y X A, $62 = 0
    sta $65                 ; low byte
    stx $64                 ; middle
    sty $63                 ; high
    ldy #0
    sty $62                 ; the top byte of the 32 is 0
    rts
e_sngflt:                   ; SNGFLT ($B3A2): FAC = Y
    tya
    jmp fac_byte            ; 0-255, unsigned
