; ON expr GOTO / GOSUB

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
    dec CNT
    bne on_next
    pla                     ; as if GOTO or GOSUB stood before this number
    jmp exec_stmt
on_next:
    jsr CHRGET
    jsr linget
    cmp #$2C
    beq on_loop
    pla                     ; past the list: the next statement
    rts
