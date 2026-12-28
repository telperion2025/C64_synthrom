; ON expr GOTO / GOSUB

; --- ON expr GOTO / GOSUB line[,line...] ------------------------------------------
; The line numbers are counted off; nothing happens when the value is 0 or
; larger than the list.
do_on:
    jsr getbyt              ; the value, 0 to 255
    stx CNT
    jsr CHRGOT
    cmp #$89                ; GOTO
    beq on_tok
    cmp #$8D                ; GOSUB
    beq on_tok
    jmp syntax_err
on_tok:
    pha                     ; which one
on_loop:
    dec CNT                 ; is it this number?
    bne on_next             ; 0-255, unsigned
    pla                     ; as if GOTO or GOSUB stood before this number
    jmp exec_stmt           ; (its handler reads the line number)
on_next:
    jsr CHRGET
    jsr linget              ; read a number and forget it
    cmp #$2C                ; more of them?
    beq on_loop
    pla                     ; past the list: the next statement
    rts
