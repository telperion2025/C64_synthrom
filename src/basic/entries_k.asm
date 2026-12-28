.pin $E097, fn_rnd          ; RND: FAC = RND(FAC) (stock address)
; Adapter for an entry point compiled BASIC calls (pinned in entries.asm)
e_givayf:                   ; GIVAYF ($B391): FAC = A (high) / Y (low), a number
    ldx #0
    stx VALTYP              ; the result is a number
    jmp fp_from_ay
.pin $E264, fn_cos          ; FAC = COS(FAC) (stock address)
.pin $E26B, fn_sin          ; FAC = SIN(FAC)
.pin $E2B4, fn_tan          ; FAC = TAN(FAC)
.pin $E30E, fn_atn          ; FAC = ATN(FAC)
