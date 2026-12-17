.pin $E097, fn_rnd          ; RND: FAC = RND(FAC) (stock address)
; Adapter for an entry point compiled BASIC calls (pinned in entries.asm)
e_givayf:                   ; GIVAYF ($B391): FAC = A (high) / Y (low), a number
    ldx #0
    stx VALTYP
    jmp fp_from_ay
