; Running statements: the statement loop (NEWSTT), the IGONE default and the
; statements that steer the program (END, STOP, CONT, RUN, GOTO, GOSUB,
; RETURN, IF, FOR, NEXT, REM, DATA, LET, CLR, NEW, PRINT, INPUT).

; next statement: TXTPTR on the colon or the 0 that ended the last one
newstt:
    jsr save_cont           ; (programs find the statement they are in by it)
    jsr stop_stmt
ns_go:                      ; ($A7B1)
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
    jsr add_txtptr
ns_gone:
    jmp (IGONE)
ns_end:                     ; the program ran out: as END
ns_ready:
    jmp ready

; A = the statement's first character (flags from CHRGET)
exec_stmt:
    beq es_done             ; empty statement
    eor #$80
    bmi es_let
    cmp #$23                ; $80-$A2 have handlers
    bcs es_go
    asl a
    tay
    nop                     ; (keeps $B560 as Beat It! needs it: test_entries)
    lda stmt_tab+1,y        ; (the table holds each address - 1)
    pha
    lda stmt_tab,y
    pha
    jmp CHRGET              ; whose RTS enters the handler on the next
                            ; character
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
; the STOP key, asked between statements: Z set ends the program as STOP
; does, else back to the caller (a tape loader asks between two blocks)
stop_stmt:
    jsr STOP
do_stop:
    bne es_done             ; something follows: ?SYNTAX ERROR
    sec
    bcs end_go              ; (always)
do_end:
    bne es_done
    clc
end_go:
    pla                     ; back to READY. without returning to NEWSTT
    pla
    php
    jsr save_cont
    plp
    bcc ns_ready
do_break:
brk_ready:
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
    jsr chan_off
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
    bne run_line            ; (Z from CHRGET: no line number)
    lda #0                  ; no KERNAL messages while a program runs
    sta $9D
    jmp run_clr
run_line:
    lda #0
    sta $9D
    jsr linget
    jsr clr_stack           ; (with RESTORE; drops the frames)
go_line:
    jsr goto_line
    jmp newstt

do_goto:
    jsr linget
; continue at line LINNUM: TXTPTR on the 0 before it
goto_line:
    lda CURLIN
    cmp LINNUM
    lda CURLIN+1
    sbc LINNUM+1
    bcs gl_first
    jsr do_rem              ; a later line: look from the end of this one (a
    lda TXTPTR              ; program may run away from TXTTAB)
    ldx TXTPTR+1
    sec
    adc #0
    bcc gl_next
    inx
gl_next:
    jsr fl_loop
    bcs gl_found            ; (else look from the start)
gl_first:
    jsr find_line
    bcs gl_found
gl_undef:
    ldx #ERR_UNDEF
    jmp basic_error
gl_found:
    lda PTRA
    sbc #1                  ; (C set)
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
    jmp go_line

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
    jsr frame_up                     ; a FOR frame inside the subroutine: drop it
    txs
    bne rt_scan             ; (always)
rt_found:
    pla
    pla
    sta TXTPTR
    pla
    sta TXTPTR+1
    pla
    sta CURLIN
    pla
    sta CURLIN+1
    jsr do_data             ; (ON ... GOSUB: past the rest of the list)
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
    sta FACEXP
if_num:
    jsr CHRGOT
    cmp #$89                ; GOTO: a statement
    beq if_tok
    lda #$A7                ; THEN
    jsr synchr
if_tok:
    lda FACEXP
    beq do_rem              ; false: the rest of the line is skipped
    jmp if_then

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
    bcs de_next             ; (always: C from the CMP)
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
    jsr gv_create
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
    jmp fac_forpnt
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
    jmp clr_stack           ; (also RESTORE, and an empty stack)
cl_rts:
    rts

do_new:
    bne cl_rts
new_go:                     ; ($A644)
    jsr scrub
    jmp run_clr             ; (back to a caller as well: programs call $A644)

; --- FOR / NEXT ------------------------------------------------------------------
; X = the stack pointer above the FOR frame at X; C clear
frame_up:
    txa
    clc
    adc #18
    tax
    rts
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
    jsr frame_up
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
    bpl for_step            ; (always: N clear after the type check)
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
    eor $0103,x
    bne ff_next
    lda $0102,x
    cmp FORPNT
    beq ff_yes
ff_next:
    jsr frame_up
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
    jsr gv_forpnt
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
    jsr frame_up
    txs
    jsr lsv_comma           ; NEXT I,J
    bne nx_end
    jmp nx_var
nx_end:
    jmp newstt

; --- PRINT -----------------------------------------------------------------------
pr_after:
    jsr CHRGOT
do_print:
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
    jmp pr_after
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
    cmp #$A6                ; carry set for SPC(
    txa
    bcs pr_spc
    sec
    sbc $D3                 ; TAB: to column n, if it is still ahead
    bcc pr_semi
pr_spc:
    jsr out_spcs
    beq pr_semi             ; (always: X = 0 after it)
pr_syn:
    jmp syntax_err
.pin $AAD7, pr_cr
.pin $AB47, CHROUT          ; (the character in A)
pr_cr:
    lda #$0D
    jsr CHROUT
    bit CHANNL              ; files 128 and up: a line feed too
    bpl pc_done
    lda #$0A
    jmp CHROUT
pc_done:
    rts

; A cursor-rights (spaces to a file)

; print A characters from (INDEX)
str_print:
    ldy #0
    tax
    beq sp_done
sp_loop:
    lda (INDEX),y
    jsr CHROUT              ; (keeps X)
    iny
    dex
    bne sp_loop
sp_done:
    rts

; a string answer at TXTPTR (current character): "quoted", or up to a comma
; or colon. Leaves a temporary descriptor and TXTPTR on what follows.
in_string:
    jsr CHRGOT
    ldx #$2C
    cmp #$22
    bne is_scan
    ldx #TXTPTR
    jsr inc16
    ldx #$22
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
