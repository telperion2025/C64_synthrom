; DEF FN and FN (in free KERNAL space: see kernal.asm)

; --- DEF FN name(param) = expression; FN name(argument) ----------------------------
; The function is a variable with bit 7 set in its first name byte; its
; value holds the address of the expression and of the parameter's value.
;
; (Layout of the value: +0/+1 the text, +2/+3 the parameter's value.)
do_def:
    jsr chk_direct          ; only in a program: the text must stay
    jsr fn_name             ; FN and the name
    jsr var_create          ; make the variable
    lda VARPNT              ; keep its address
    pha
    lda VARPNT+1
    pha
    jsr chkopn
    jsr parse_name          ; the parameter is an ordinary variable
    jsr var_create          ; the parameter
    jsr chkcls              ; 0-255, unsigned
    lda #$B2                ; =
    jsr synchr
    pla                     ; FORPNT = the function's value
    sta FORPNT+1
    pla
    sta FORPNT
    ldy #0
    lda TXTPTR              ; the expression starts at the current character
    sta (FORPNT),y          ; +0/+1
    iny
    lda TXTPTR+1
    sta (FORPNT),y
    iny
    lda VARPNT              ; +2/+3
    sta (FORPNT),y
    iny
    lda VARPNT+1
    sta (FORPNT),y
    jmp do_data             ; skip the expression; it runs with FN

; FN and the name: VARNAM, marked as a function
fn_name:
    lda #$A5                ; FN
    jsr synchr
    jsr parse_name
    lda VARNAM
    ora #$80                ; bit 7 in the first byte only: no other kind
    sta VARNAM              ; of variable has that
    rts

; FN name(argument) as a term (TXTPTR on FN)
et_fn:
    jsr fn_name
    jsr var_find            ; the function
    bcs ef_ok
    ldx #ERR_UNDEFN         ; ?UNDEF'D FUNCTION
    jmp basic_error
ef_ok:
    lda VARPNT              ; keep its address during the argument
    pha
    lda VARPNT+1
    pha
    jsr chkopn
    jsr frmnum              ; FAC = the argument
    jsr chkcls
    pla                     ; PTRB = the function's value
    sta PTRB+1
    pla
    sta PTRB
    ldy #2                  ; the parameter: its value kept on the stack
    lda (PTRB),y            ; low byte of its address
    sta FORPNT              ; the parameter variable
    iny
    lda (PTRB),y            ; high byte
    sta FORPNT+1
    ldy #4                  ; its five bytes
ef_save:
    lda (FORPNT),y          ; from the last byte to the first
    pha                     ; on the stack
    dey
    bpl ef_save
    lda FORPNT              ; its address
    pha
    lda FORPNT+1
    pha
    lda TXTPTR              ; and where to go on after FN
    pha
    lda TXTPTR+1
    pha
    ldx FORPNT              ; the parameter = the argument
    ldy FORPNT+1
    jsr fp_stfac
    ldy #0                  ; TXTPTR = the expression
    lda (PTRB),y            ; low byte
    sta TXTPTR              ; where DEF left it
    iny
    lda (PTRB),y            ; high byte
    sta TXTPTR+1
    jsr frmnum              ; the function's expression
    pla                     ; back to the text after FN
    sta TXTPTR+1
    pla
    sta TXTPTR
    pla                     ; the parameter as it was
    sta FORPNT+1            ; its address, high byte
    pla
    sta FORPNT              ; low byte
    ldy #0                  ; the first byte
ef_rest:
    pla                     ; the bytes come off in order
    sta (FORPNT),y          ; back into the variable
    iny
    cpy #5                  ; all five
    bne ef_rest
    rts
