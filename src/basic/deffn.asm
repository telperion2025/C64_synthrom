; DEF FN and FN (in free KERNAL space: see kernal.asm)

; --- DEF FN name(param) = expression; FN name(argument) ----------------------------
; The function is a variable with bit 7 set in its first name byte; its
; value holds the address of the expression and of the parameter's value.
do_def:
    jsr chk_direct
    jsr fn_name
    jsr var_create
    lda VARPNT
    pha
    lda VARPNT+1
    pha
    lda #$28
    jsr synchr
    jsr parse_name
    jsr var_create          ; the parameter
    jsr chkcls
    lda #$B2                ; =
    jsr synchr
    pla
    sta FORPNT+1
    pla
    sta FORPNT
    ldy #0
    lda TXTPTR              ; the expression starts at the current character
    sta (FORPNT),y
    iny
    lda TXTPTR+1
    sta (FORPNT),y
    iny
    lda VARPNT
    sta (FORPNT),y
    iny
    lda VARPNT+1
    sta (FORPNT),y
    jmp do_data

; FN and the name: VARNAM, marked as a function
fn_name:
    lda #$A5
    jsr synchr
    jsr parse_name
    lda VARNAM
    ora #$80
    sta VARNAM
    rts

; FN name(argument) as a term (TXTPTR on FN)
et_fn:
    jsr fn_name
    jsr var_find
    bcs ef_ok
    ldx #ERR_UNDEFN
    jmp basic_error
ef_ok:
    lda VARPNT
    pha
    lda VARPNT+1
    pha
    lda #$28
    jsr synchr
    jsr frmnum
    jsr chkcls
    pla
    sta PTRB+1
    pla
    sta PTRB
    ldy #2                  ; the parameter: its value kept on the stack
    lda (PTRB),y
    sta FORPNT
    iny
    lda (PTRB),y
    sta FORPNT+1
    ldy #4
ef_save:
    lda (FORPNT),y
    pha
    dey
    bpl ef_save
    lda FORPNT
    pha
    lda FORPNT+1
    pha
    lda TXTPTR
    pha
    lda TXTPTR+1
    pha
    ldx FORPNT              ; the parameter = the argument
    ldy FORPNT+1
    jsr fp_stfac
    ldy #0
    lda (PTRB),y
    sta TXTPTR
    iny
    lda (PTRB),y
    sta TXTPTR+1
    jsr frmnum              ; the function's expression
    pla
    sta TXTPTR+1
    pla
    sta TXTPTR
    pla
    sta FORPNT+1
    pla
    sta FORPNT
    ldy #0
ef_rest:
    pla
    sta (FORPNT),y
    iny
    cpy #5
    bne ef_rest
    rts
