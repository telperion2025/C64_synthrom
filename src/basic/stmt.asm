; INPUT, READ, and DATA's RESTORE. GET, ON, DEF FN and the file statements are
; in get.asm, on.asm, deffn.asm and fileio.asm (placed in free KERNAL space).

; ?ILLEGAL DIRECT unless a program is running

; --- INPUT, READ --------------------------------------------------------------
; INPUT ["prompt";] var[,var...]: ? and the answer; ?? when more values are
; wanted, ?EXTRA IGNORED for values left over, ?REDO FROM START for a
; number that is not one (the statement starts again). An empty answer
; ends the statement.
do_input:
    jsr chk_direct
in_body:                    ; (INPUT# joins here)
    lda TXTPTR
    sta INSTMT
    lda TXTPTR+1
    sta INSTMT+1
in_restart:
    jsr CHRGOT
    cmp #$22
    bne in_ask
    jsr frmstr              ; the prompt
    jsr str_print
    lda #$3B
    jsr synchr
in_ask:
    lda #<in_q
    ldy #>in_q
    jsr in_line
    beq in_empty
    stx INPPTR              ; (X/Y = BUFM1 from read_line)
    sty INPPTR+1
    lda #0
    sta INPFLG
    jmp rd_core
in_empty:
    jmp do_data

; print the prompt at A/Y (not when reading a file) and read an answer
; into BUF, with a comma before it; Z set when it is empty
in_line:
    ldx CHANNL
    bne il_read
    jsr strout
il_read:
    jsr read_line
    lda #$2C
    sta BUFM1
    lda BUF
    rts

; exchange TXTPTR and INPPTR
in_swap:
    ldx #1
is_loop:
    lda TXTPTR,x
    ldy INPPTR,x
    sta INPPTR,x
    sty TXTPTR,x
    dex
    bpl is_loop
    rts

rd_line:
    iny
    lda (TXTPTR),y
    sta DATLIN
    iny
    lda (TXTPTR),y
    sta DATLIN+1
    jsr add_txtptr
rd_stmt:
    jsr CHRGET
    cmp #$83                ; DATA
    beq rc_item
    cmp #$8F                ; REM: the rest of the line
    bne rd_skip
    jsr do_rem
    jmp rc_data
rd_skip:
    jsr do_data
; READ: TXTPTR on the 0 or colon after a statement; on to the next DATA
rc_data:
    ldy #0
    lda (TXTPTR),y
    bne rd_stmt
    ldy #2
    lda (TXTPTR),y          ; next line's link high: 0 ends the program
    bne rd_line
    ldx #ERR_DATA
    jmp basic_error

; READ var[,var...]: the next items of the DATA statements
do_read:
    lda DATPTR
    sta INPPTR
    lda DATPTR+1
    sta INPPTR+1
    lda #$98
    sta INPFLG
; READ and INPUT: the variables at TXTPTR take the items at INPPTR, which
; is on the comma (or DATA) before the next item, or on the colon or 0
; after the last one
rd_core:
    jsr gv_forpnt
    lda RSVD
    bne rc_syn
    jsr in_swap             ; TXTPTR walks the items
rc_item:
    jsr CHRGOT
    bne rc_get
    bit INPFLG              ; none left here
    bmi rc_data
    lda #<in_qq
    ldy #>in_qq
    jsr in_line
    bne rc_more
    jsr in_swap
    jmp do_data
rc_more:
    jsr txt_buf
rc_get:
    jsr CHRGET
    lda VALTYP
    bmi rc_str
    jsr fp_fin
    jmp rc_sep
rc_str:
    jsr in_string
rc_sep:
    jsr CHRGOT
    beq rc_store
    cmp #$2C
    beq rc_store
    bit INPFLG              ; not an item of that type
    bmi rc_dsyn
    ldx #ERR_FDATA
    lda CHANNL
    bne rc_err
    jsr in_swap
    lda #<redo_txt
    ldy #>redo_txt
    jsr strout
    lda INSTMT
    sta TXTPTR
    lda INSTMT+1
    sta TXTPTR+1
    jmp in_restart
rc_dsyn:                    ; READ: ?SYNTAX ERROR IN the DATA's line
    lda DATLIN
    sta CURLIN
    lda DATLIN+1
    sta CURLIN+1
rc_syn:
    ldx #ERR_SYNTAX
rc_err:
    jmp basic_error
rc_store:
    jsr in_swap
    jsr assign
    jsr lsv_comma
    bne rc_end
    jmp rd_core
rc_end:
    bit INPFLG
    bmi rc_rdend
    ldy #0
    lda (INPPTR),y
    beq rc_done
    lda CHANNL
    bne rc_done
e_extra:                    ; ($ACF4) print ?EXTRA IGNORED
    lda #<extra_txt
    ldy #>extra_txt
; --- STROUT and LINPRT ----------------------------------------------------------
strout:
    sta INDEX
    sty INDEX+1
    ldy #0
so_loop:
    lda (INDEX),y
    beq so_done
    jsr CHROUT
    iny
    bne so_loop
so_done:
    tax                     ; (X = 0: programs that print count on it)
    rts
rc_rdend:
    lda INPPTR
    sta DATPTR
    lda INPPTR+1
    sta DATPTR+1
rc_done:
    rts

; RESTORE: READ starts again at the first DATA

; DIM name(size[,size...])[,name(...)...]
do_dim:
    jsr parse_name
    jsr CHRGOT
    cmp #$28
    bne dd_syn
    jsr K_ary_dim
    jsr lsv_comma
    beq do_dim
    rts
dd_syn:
    jmp syntax_err

; CLOSE lfn
bas_close:
    jsr getbyt
    txa
    jmp $FFC3
