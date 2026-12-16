; Running statements: the statement loop (NEWSTT), the IGONE default and the
; statements that steer the program (END, STOP, CONT, RUN, GOTO, GOSUB,
; RETURN, IF, FOR, NEXT, REM, DATA, LET, CLR, NEW, PRINT, INPUT).

; next statement: TXTPTR on the colon or the 0 that ended the last one
newstt:
    jsr STOP
    bne ns_go
    jmp do_break
ns_go:
    lda #TEMPST             ; no temporary strings outlive a statement
    sta TEMPPT
    ldy #0
    lda (TXTPTR),y
    beq ns_eol
    cmp #$3A
    beq ns_gone
    jmp syntax_err
ns_eol:
    ldx CURLIN+1
    inx
    beq ns_ready            ; direct mode: the line is done
    ldy #2
    lda (TXTPTR),y          ; next line's link, high byte: 0 ends the program
    beq ns_end
    iny
    lda (TXTPTR),y
    sta CURLIN
    iny
    lda (TXTPTR),y
    sta CURLIN+1
    tya
    clc
    adc TXTPTR
    sta TXTPTR
    bcc ns_gone
    inc TXTPTR+1
ns_gone:
    jmp (IGONE)
ns_ready:
    jmp ready
ns_end:                     ; the program ran out: as END
    jsr save_cont
    jmp ready

; IGONE default: fetch the statement and run it
gone_def:
    jsr CHRGET
    jsr exec_stmt
    jmp newstt

; A = the statement's first character (flags from CHRGET)
exec_stmt:
    beq es_done             ; empty statement
    sec
    sbc #$80
    bcc es_let
    cmp #$23                ; $80-$A2 have handlers
    bcs es_go
    asl a
    tay
    lda stmt_tab,y
    sta INDEX2
    lda stmt_tab+1,y
    sta INDEX2+1
    jsr CHRGET              ; the handler starts on the next character
    jmp (INDEX2)
es_go:
    cmp #$4B                ; GO TO
    bne es_syn
    jsr CHRGET
    cmp #$A4
    bne es_syn
    jsr CHRGET
    jmp do_goto
es_let:
    jmp do_let
es_syn:
    jmp syntax_err
es_done:
    rts

; --- END, STOP, CONT, RUN/STOP ---------------------------------------------------
do_stop:
    bne es_done             ; something follows: ?SYNTAX from NEWSTT
    lda #$FF
    bne end_go
do_end:
    bne es_done
    lda #0
end_go:
    tax
    pla                     ; back to READY. with FOR/GOSUB frames kept
    pla
    txa
    pha
    jsr save_cont
    pla
    beq ns_ready
    jsr brk_msg
    jmp ready

; RUN/STOP between statements: BREAK [IN <line>]
do_break:
    jsr save_cont
    jsr brk_msg
    jmp ready

; in a program: CONT goes on from TXTPTR
save_cont:
    ldy CURLIN+1
    iny
    beq scn_done
    ldx #1
scn_loop:
    lda TXTPTR,x
    sta OLDTXT,x
    lda CURLIN,x
    sta OLDLIN,x
    dex
    bpl scn_loop
scn_done:
    rts

brk_msg:
    jsr CLRCHN
    lda #0
    sta CHANNL
    lda #<brk_txt
    ldy #>brk_txt
    jsr strout
    jmp print_in

do_cont:
    bne es_done
    lda OLDTXT+1
    bne dc_go
    ldx #ERR_CONT
    jmp basic_error
dc_go:
    sta TXTPTR+1
    lda OLDTXT
    sta TXTPTR
    lda OLDLIN
    sta CURLIN
    lda OLDLIN+1
    sta CURLIN+1
    rts

; --- RUN, GOTO, GOSUB, RETURN ---------------------------------------------------
do_run:
    php
    jsr linget
    jsr clr_vars
    pla                     ; Z from CHRGET: no line number
    tay
    ldx #STKTOP             ; drop the frames and the return address
    txs
    tya
    and #$02
    bne run_top
    jsr goto_line
    jmp newstt
run_top:
    lda TXTTAB
    sec
    sbc #1
    sta TXTPTR
    lda TXTTAB+1
    sbc #0
    sta TXTPTR+1
    lda #0
    sta CURLIN+1
    jmp newstt

do_goto:
    jsr linget
; continue at line LINNUM: TXTPTR on the 0 before it
goto_line:
    jsr find_line
    bcs gl_found
    ldx #ERR_UNDEF
    jmp basic_error
gl_found:
    lda PTRA
    sec
    sbc #1
    sta TXTPTR
    lda PTRA+1
    sbc #0
    sta TXTPTR+1
    lda LINNUM
    sta CURLIN
    lda LINNUM+1
    sta CURLIN+1
    rts

; stack room for a frame, else ?OUT OF MEMORY
stk_check:
    tsx
    cpx #STKMIN
    bcc sc_oom
    rts
sc_oom:
    jmp out_of_mem

; GOSUB frame (5 bytes, token on top): $8D, text pointer after the line
; number, line
do_gosub:
    jsr stk_check
    jsr linget
    pla
    pla
    lda CURLIN+1
    pha
    lda CURLIN
    pha
    lda TXTPTR+1
    pha
    lda TXTPTR
    pha
    lda #$8D
    pha
    jsr goto_line
    jmp newstt

do_return:
    pla
    pla
rt_scan:
    tsx
    cpx #STKTOP
    bcs rt_err
    lda $0101,x
    cmp #$8D
    beq rt_found
    cmp #$81
    bne rt_err
    txa                     ; a FOR frame inside the subroutine: drop it
    clc
    adc #18
    tax
    txs
    jmp rt_scan
rt_found:
    pla
    ldx #0
rt_pop:
    pla
    sta TXTPTR,x
    inx
    cpx #2
    bne rt_pop
    pla
    sta CURLIN
    pla
    sta CURLIN+1
    jmp newstt
rt_err:
    ldx #ERR_RETURN
    jmp basic_error

; --- IF, REM, DATA ---------------------------------------------------------------
do_if:
    jsr frmevl
    lda VALTYP
    bpl if_num
    jsr str_free            ; a string is true when it is not empty
    jmp if_test
if_num:
    lda FACEXP
if_test:
    sta CNT
    jsr CHRGOT
    cmp #$89                ; GOTO
    beq if_tok
    cmp #$A7                ; THEN
    beq if_tok
    jmp syntax_err
if_tok:
    ldx CNT
    beq do_rem              ; false: the rest of the line is skipped
    jsr CHRGET
    bcs if_stmt
    jmp do_goto             ; THEN <line>
if_stmt:
    jmp exec_stmt

do_rem:
    ldy #0
rem_loop:
    lda (TXTPTR),y
    beq add_txtptr
    iny
    bne rem_loop
do_data:
    jsr data_end
; TXTPTR += Y
add_txtptr:
    tya
    ldx #TXTPTR
; the zero-page word at X += A
add16:
    clc
    adc $00,x
    sta $00,x
    bcc at_done
    inc $01,x
at_done:
    rts

; Y = offset of the end of this statement: a colon outside quotes, or 0
data_end:
    ldx #0
    ldy #0
de_loop:
    lda (TXTPTR),y
    beq de_done
    cmp #$22
    bne de_q
    txa
    eor #$FF
    tax
    jmp de_next
de_q:
    cpx #0
    bne de_next
    cmp #$3A
    beq de_done
de_next:
    iny
    bne de_loop
de_done:
    rts

; --- LET -------------------------------------------------------------------------
; [LET] var = expression. FORPNT = the variable afterwards.
do_let:
    jsr parse_name
    lda RSVD
    beq let_var
    cmp #2
    bne let_syn
    jmp ti_let              ; TI$ = "hhmmss"
let_syn:
    jmp syntax_err
let_var:
    jsr var_create
    lda VARPNT
    pha
    lda VARPNT+1
    pha
    lda INTFLG
    pha
    lda VALTYP
    pha
    jsr CHRGOT
    cmp #$B2                ; =
    bne let_syn
    jsr CHRGET
    jsr frmevl
    pla
    eor VALTYP
    bmi tm_err
    pla
    sta INTFLG
    pla
    sta FORPNT+1
    pla
    sta FORPNT
; store the expression's value in the variable at FORPNT (INTFLG, VALTYP
; give its type)
assign:
    lda VALTYP
    bpl as_num
    jmp str_assign
as_num:
    bit INTFLG
    bmi as_int
    ldx FORPNT
    ldy FORPNT+1
    jmp fp_stfac
as_int:
    jsr facint16
    pha
    tya
    ldy #1
    sta (FORPNT),y
    pla
    dey
    sta (FORPNT),y
    rts

tm_err:
    ldx #ERR_TYPE
    jmp basic_error

; --- CLR, NEW ----------------------------------------------------------------------
do_clr:
    bne cl_rts
    jsr clr_vars
    pla
    pla
    ldx #STKTOP
    txs
    jmp newstt
cl_rts:
    rts

do_new:
    bne cl_rts
    jsr scrub
    pla
    pla
    ldx #STKTOP
    txs
    lda TXTTAB
    sec
    sbc #1
    sta TXTPTR
    lda TXTTAB+1
    sbc #0
    sta TXTPTR+1
    jmp newstt

; --- FOR / NEXT ------------------------------------------------------------------
; FOR frame on the stack, 18 bytes, token on top:
;   +0 $81  +1/+2 variable  +3 step sign  +4..+8 step  +9..+13 limit
;   +14/+15 text pointer at the end of the FOR statement  +16/+17 line
for_syn:
    jmp syntax_err
do_for:
    jsr parse_name
    lda RSVD
    ora VALTYP
    ora INTFLG
    bne for_syn             ; a float variable only
    jsr let_var
    pla
    pla
    jsr find_for            ; FOR on a variable already looping: that loop
    bcc for_new             ; and the ones inside it end
    txa
    clc
    adc #18
    tax
    txs
for_new:
    jsr stk_check
    lda CURLIN+1
    pha
    lda CURLIN
    pha
    jsr data_end            ; where the statement ends
    tya
    clc
    adc TXTPTR
    tax
    lda TXTPTR+1
    adc #0
    pha
    txa
    pha
    jsr CHRGOT
    cmp #$A4                ; TO
    bne for_syn
    jsr CHRGET
    jsr frmnum
    jsr push_fac            ; limit
    jsr CHRGOT
    cmp #$A9                ; STEP
    bne for_one
    jsr CHRGET
    jsr frmnum
    jmp for_step
for_one:
    lda #<fc_one
    ldy #>fc_one
    jsr fp_ldfac
for_step:
    jsr fp_sign
    sta CNT
    jsr push_fac
    lda CNT
    pha
    lda FORPNT+1
    pha
    lda FORPNT
    pha
    lda #$81
    pha
    jmp newstt

; push FAC, rounded and packed (5 bytes, exponent on top)
push_fac:
    ldx #<TMPF
    ldy #>TMPF
    jsr fp_stfac
    pla
    sta RET
    pla
    sta RET+1
    ldx #4
pf_loop:
    lda TMPF,x
    pha
    dex
    bpl pf_loop
    lda RET+1
    pha
    lda RET
    pha
    rts

; the FOR frame for FORPNT (any frame when FORPNT high is 0): C set and X
; such that the frame's token is at $0101,X (relative to the caller's stack)
find_for:
    tsx
    inx
    inx
ff_loop:
    cpx #STKTOP
    bcs ff_none
    lda $0101,x
    cmp #$81
    bne ff_none
    lda FORPNT+1
    beq ff_yes
    cmp $0103,x
    bne ff_next
    lda FORPNT
    cmp $0102,x
    beq ff_yes
ff_next:
    txa
    clc
    adc #18
    tax
    bcc ff_loop
ff_none:
    clc
    rts
ff_yes:
    sec
    rts

do_next:
    pla
    pla
    lda #0
    sta FORPNT+1
    jsr CHRGOT
    beq nx_find
nx_var:
    jsr parse_name
    jsr var_create
    lda VARPNT
    sta FORPNT
    lda VARPNT+1
    sta FORPNT+1
nx_find:
    jsr find_for
    bcs nx_found
    ldx #ERR_NEXT
    jmp basic_error
nx_found:
    txs                     ; frames inside this loop end
    stx CNT
    lda $0102,x             ; variable + step
    ldy $0103,x
    jsr fp_ldfac
    lda CNT
    clc
    adc #5
    ldy #$01
    jsr fp_addmem
    ldx CNT
    lda $0102,x
    ldy $0103,x
    tax
    jsr fp_stfac            ; stored, and FAC rounded with it
    lda CNT
    clc
    adc #10
    ldy #$01
    jsr fp_cmpmem           ; against the limit
    ldx CNT
    cmp $0104,x             ; same sign as the step: done
    beq nx_done
    ldy #0
nx_back:
    lda $010F,x
    sta TXTPTR,y
    lda $0111,x
    sta CURLIN,y
    inx
    iny
    cpy #2
    bne nx_back
    jmp newstt
nx_done:
    txa
    clc
    adc #18
    tax
    txs
    jsr CHRGOT
    cmp #$2C                ; NEXT I,J
    bne nx_end
    jsr CHRGET
    jmp nx_var
nx_end:
    jmp newstt

; --- PRINT -----------------------------------------------------------------------
do_print:
pr_next:
    beq pr_cr
pr_item:
    cmp #$A3                ; TAB(
    beq pr_tab
    cmp #$A6                ; SPC(
    beq pr_tab
    cmp #$2C
    beq pr_comma
    cmp #$3B
    beq pr_semi
    jsr frmevl
    lda VALTYP
    bmi pr_str
    jsr fp_fout
    jsr strout
    jsr out_spc             ; after a number: cursor right (space to a file)
    jmp pr_after
pr_str:
    jsr str_free
    jsr str_print
pr_after:
    jsr CHRGOT
    jmp pr_next
pr_comma:                   ; to the next 10-column zone
    lda $D3
    sec
pc_mod:
    sbc #10
    bcs pc_mod
    eor #$FF
    adc #1
    jsr out_spcs
pr_semi:
    jsr CHRGET
    bne pr_item
    rts
pr_tab:
    pha
    jsr CHRGET
    jsr getbyt
    jsr CHRGOT
    cmp #$29
    bne pr_syn
    pla
    cmp #$A6
    beq pr_spc
    txa
    sec
    sbc $D3                 ; TAB: to column n, if it is still ahead
    bcc pr_semi
    tax
pr_spc:
    txa
    jsr out_spcs
    jmp pr_semi
pr_syn:
    jmp syntax_err
pr_cr:
    lda #$0D
    jmp CHROUT

; A cursor-rights (spaces to a file)
out_spcs:
    tax
    beq os_done
os_loop:
    jsr out_spc
    dex
    bne os_loop
os_done:
    rts
out_spc:
    lda CHANNL
    beq os_right
    lda #$20
    .byte $2C
os_right:
    lda #$1D
    jmp CHROUT

; print A characters from (INDEX)
str_print:
    sta CNT
    ldy #0
sp_loop:
    cpy CNT
    beq sp_done
    lda (INDEX),y
    jsr CHROUT
    iny
    bne sp_loop
sp_done:
    rts

; --- INPUT -------------------------------------------------------------------------
; INPUT ["prompt";] var[,var...]: ? and the answer; ?? when more values are
; wanted, ?EXTRA IGNORED for values left over, ?REDO FROM START for a
; number that is not one (the statement starts again).
do_input:
    ldx CURLIN+1
    inx
    bne in_prog
    ldx #ERR_DIRECT
    jmp basic_error
in_prog:
    lda TXTPTR
    sta INSTMT
    lda TXTPTR+1
    sta INSTMT+1
in_restart:
    jsr CHRGOT
    cmp #$22
    bne in_ask
    jsr frmevl              ; the prompt
    jsr chkstr
    jsr str_free
    jsr str_print
    jsr CHRGOT
    cmp #$3B
    bne pr_syn
    jsr CHRGET
in_ask:
    lda #<in_q
    ldy #>in_q
    jsr in_line
    beq in_empty
    lda #<BUFM1
    sta INPPTR
    lda #>BUFM1
    sta INPPTR+1
in_var:
    jsr parse_name
    lda RSVD
    beq in_v2
    jmp syntax_err
in_v2:
    jsr var_create
    lda VARPNT
    sta FORPNT
    lda VARPNT+1
    sta FORPNT+1
    jsr in_swap             ; TXTPTR now walks the answer
    jsr CHRGET
    bne in_have
    lda #<in_qq             ; nothing left: ask for more
    ldy #>in_qq
    jsr in_line
    bne in_more
    jsr in_swap
in_empty:                   ; an empty answer ends the statement
    jsr data_end
    jmp add_txtptr
in_more:
    lda #<BUFM1
    sta TXTPTR
    lda #>BUFM1
    sta TXTPTR+1
    jsr CHRGET
in_have:
    lda VALTYP
    bmi in_str
    jsr fp_fin
    jmp in_sep
in_str:
    jsr in_string
in_sep:
    jsr CHRGOT
    beq in_store
    cmp #$2C
    beq in_store
    jsr in_swap             ; not a number: ?REDO FROM START
    lda #<redo_txt
    ldy #>redo_txt
    jsr strout
    lda INSTMT
    sta TXTPTR
    lda INSTMT+1
    sta TXTPTR+1
    jmp in_restart
in_store:
    jsr in_swap
    jsr assign
    jsr CHRGOT
    cmp #$2C
    bne in_end
    jsr CHRGET
    jmp in_var
in_end:
    ldy #0
    lda (INPPTR),y
    beq in_done
    lda #<extra_txt
    ldy #>extra_txt
    jsr strout
in_done:
    rts

; print the prompt at A/Y and read an answer; Z set when it is empty
in_line:
    jsr strout
    jsr read_line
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

; a string answer at TXTPTR (current character): "quoted", or up to a comma
; or colon. Leaves a temporary descriptor and TXTPTR on what follows.
in_string:
    jsr CHRGOT
    ldx #$2C
    cmp #$22
    bne is_scan
    ldx #$22
    inc TXTPTR
    bne is_scan
    inc TXTPTR+1
is_scan:
    stx CNT
    ldy #0
is_len:
    lda (TXTPTR),y
    beq is_end
    cmp CNT
    beq is_end
    cpx #$22
    beq is_more
    cmp #$3A
    beq is_end
is_more:
    iny
    bne is_len
is_end:
    sty SCR1
    tya
    ldx TXTPTR
    ldy TXTPTR+1
    jsr str_mktemp
    ldy SCR1
    lda (TXTPTR),y
    cmp #$22
    bne is_skip
    iny
is_skip:
    jmp add_txtptr
