; INPUT, READ, and DATA's RESTORE. GET, ON, DEF FN and the file statements are
; in get.asm, on.asm, deffn.asm and fileio.asm (placed in free KERNAL space).

; ?ILLEGAL DIRECT unless a program is running

; --- INPUT, READ --------------------------------------------------------------
; INPUT ["prompt";] var[,var...]: ? and the answer; ?? when more values are
; wanted, ?EXTRA IGNORED for values left over, ?REDO FROM START for a
; number that is not one (the statement starts again). An empty answer
; ends the statement.
do_input:
    jsr chk_direct          ; only in a program
in_body:                    ; (INPUT# joins here)
    lda TXTPTR              ; remember where the statement starts
    sta INSTMT
    lda TXTPTR+1
    sta INSTMT+1            ; 0-255, unsigned
in_restart:
    jsr CHRGOT
    cmp #$22                ; a quote: there is a prompt
    bne in_ask
    jsr frmstr              ; the prompt
    jsr str_print
    lda #$3B
    jsr synchr              ; it has to be followed by ;
in_ask:
    lda #<in_q              ; "? "
    ldy #>in_q
    jsr in_line             ; the answer, into BUF
    beq in_empty            ; an empty one ends INPUT
    stx INPPTR              ; (X/Y = BUFM1 from read_line)
    sty INPPTR+1
    lda #0                  ; not READ
    sta INPFLG
    jmp rd_core             ; the variables take it from there
in_empty:
    jmp do_data             ; skip the variables

; print the prompt at A/Y (not when reading a file) and read an answer
; into BUF, with a comma before it; Z set when it is empty
in_line:
    ldx CHANNL              ; 0 = keyboard and screen
    bne il_read             ; a file gets no prompt
    jsr strout
il_read:
    jsr read_line           ; into BUF, X/Y = BUF - 1
    lda #$2C
    sta BUFM1               ; a comma, as before every later item
    lda BUF                 ; Z set: nothing was typed
    rts

; exchange TXTPTR and INPPTR
in_swap:
    ldx #1                  ; two bytes
is_loop:
    lda TXTPTR,x            ; one byte of each
    ldy INPPTR,x            ; the other pointer
    sta INPPTR,x
    sty TXTPTR,x            ; changed over
    dex
    bpl is_loop             ; both bytes
    rts

; The next line of the program: note its number, go to its text.
rd_line:
    iny                     ; (Y = 2: the link; now +3)
    lda (TXTPTR),y
    sta DATLIN              ; the line number
    iny
    lda (TXTPTR),y
    sta DATLIN+1
    jsr add_txtptr          ; TXTPTR + 4
rd_stmt:
    jsr CHRGET              ; the first character of a statement
    cmp #$83                ; DATA
    beq rc_item             ; found one
    cmp #$8F                ; REM: the rest of the line
    bne rd_skip
    jsr do_rem
    jmp rc_data
rd_skip:
    jsr do_data             ; to the end of the statement
; READ: TXTPTR on the 0 or colon after a statement; on to the next DATA
rc_data:
    ldy #0
    lda (TXTPTR),y
    bne rd_stmt             ; a colon: the next statement
    ldy #2
    lda (TXTPTR),y          ; next line's link high: 0 ends the program
    bne rd_line
    ldx #ERR_DATA           ; ?OUT OF DATA
    jmp basic_error

; READ var[,var...]: the next items of the DATA statements
do_read:
    lda DATPTR              ; go on where the last READ stopped
    sta INPPTR
    lda DATPTR+1
    sta INPPTR+1
    lda #$98                ; bit 7 set: READ
    sta INPFLG
; READ and INPUT: the variables at TXTPTR take the items at INPPTR, which
; is on the comma (or DATA) before the next item, or on the colon or 0
; after the last one
rd_core:
    jsr gv_forpnt           ; FORPNT = the variable
    lda RSVD                ; TI, TI$ or ST
    bne rc_syn              ; cannot be read into
    jsr in_swap             ; TXTPTR walks the items
rc_item:
    jsr CHRGOT
    bne rc_get              ; the comma before an item
    bit INPFLG              ; none left here
    bmi rc_data             ; READ: look for the next DATA
    lda #<in_qq             ; INPUT: ask for more, with "??"
    ldy #>in_qq
    jsr in_line
    bne rc_more
    jsr in_swap             ; an empty answer: leave
    jmp do_data
rc_more:
    jsr txt_buf             ; TXTPTR on the comma in front of the answer
rc_get:
    jsr CHRGET              ; the first character of the item
    lda VALTYP
    bmi rc_str              ; a string
    jsr fp_fin              ; a number into FAC
    jmp rc_sep
rc_str:
    jsr in_string           ; a temporary string
rc_sep:
    jsr CHRGOT              ; the item has to end here
    beq rc_store            ; the end of the line or statement
    cmp #$2C
    beq rc_store            ; or a comma
    bit INPFLG              ; not an item of that type
    bmi rc_dsyn             ; READ
    ldx #ERR_FDATA          ; from a file: ?FILE DATA
    lda CHANNL
    bne rc_err
    jsr in_swap             ; typed: TXTPTR back in the program
    lda #<redo_txt          ; ?REDO FROM START
    ldy #>redo_txt
    jsr strout
    lda INSTMT              ; and the whole statement again
    sta TXTPTR
    lda INSTMT+1
    sta TXTPTR+1
    jmp in_restart
rc_dsyn:                    ; READ: ?SYNTAX ERROR IN the DATA's line
    lda DATLIN              ; so the error names that line
    sta CURLIN              ; low byte
    lda DATLIN+1            ; high byte
    sta CURLIN+1
rc_syn:
    ldx #ERR_SYNTAX         ; ?SYNTAX ERROR
rc_err:
    jmp basic_error
rc_store:
    jsr in_swap             ; TXTPTR walks the program again
    jsr assign              ; the value into the variable
    jsr lsv_comma           ; another variable?
    bne rc_end              ; no: the end of the statement
    jmp rd_core             ; the next variable
rc_end:
    bit INPFLG              ; READ or INPUT?
    bmi rc_rdend            ; READ
    ldy #0                  ; is something left of the answer?
    lda (INPPTR),y
    beq rc_done
    lda CHANNL              ; not for a file
    bne rc_done
e_extra:                    ; ($ACF4) print ?EXTRA IGNORED
    lda #<extra_txt         ; fall into strout
    ldy #>extra_txt
; --- STROUT and LINPRT ----------------------------------------------------------
; Print the text at A (low) / Y (high) up to its 0 (255 characters at most).
strout:
    sta INDEX               ; low byte
    sty INDEX+1             ; high byte
    ldy #0
so_loop:
    lda (INDEX),y           ; the next character
    beq so_done             ; the 0 at the end
    jsr CHROUT              ; to the current output
    iny
    bne so_loop
so_done:
    tax                     ; (X = 0: programs that print count on it)
    rts
; READ: remember where it stopped.
rc_rdend:
    lda INPPTR              ; low byte
    sta DATPTR              ; where the next READ goes on
    lda INPPTR+1            ; high byte
    sta DATPTR+1
rc_done:
    rts

; RESTORE: READ starts again at the first DATA

; DIM name(size[,size...])[,name(...)...]
do_dim:
    jsr parse_name          ; VARNAM and the type
    jsr CHRGOT
    cmp #$28                ; a size has to follow
    bne dd_syn
    jsr K_ary_dim           ; make the array (in the KERNAL image)
    jsr lsv_comma           ; another one?
    beq do_dim
    rts
dd_syn:
    jmp syntax_err

; CLOSE lfn
bas_close:
    jsr getbyt              ; X = the file number
    txa
    jmp $FFC3               ; the KERNAL's CLOSE
