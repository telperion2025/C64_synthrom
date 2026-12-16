; ON expr GOTO / GOSUB (in free KERNAL space: see kernal.asm)

; --- ON expr GOTO / GOSUB line[,line...] ------------------------------------------
do_on:
    jsr getbyt
    stx CNT
    jsr CHRGOT
    cmp #$89                ; GOTO
    beq on_tok
    cmp #$8D                ; GOSUB
    beq on_tok
    jmp syntax_err
on_tok:
    pha
on_loop:
    jsr CHRGET
    dec CNT
    beq on_go
    jsr linget
    cmp #$2C
    beq on_loop
    pla                     ; past the list: the next statement
    rts
on_go:
    pla
    cmp #$8D
    bne on_goto
    jmp do_gosub
on_goto:
    jmp do_goto
