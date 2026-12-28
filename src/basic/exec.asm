; Running statements: the statement loop (NEWSTT), the IGONE default and the
; statements that steer the program (END, STOP, CONT, RUN, GOTO, GOSUB,
; RETURN, IF, FOR, NEXT, REM, DATA, LET, CLR, NEW, PRINT, INPUT).

; next statement: TXTPTR on the colon or the 0 that ended the last one
;
; HOW A STATEMENT IS RUN
; newstt checks for STOP, steps over the ":" or into the next line and jumps
; through IGONE to entries_a.asm's code, which fetches the first character and
; calls exec_stmt. That pushes the handler's address (minus 1) and leaves
; through CHRGET, so the handler starts with the character after the token in
; A and the flags set: Z = nothing follows, C clear = a digit. A handler
; returns with RTS, which leads back to newstt.
newstt:
    jsr save_cont           ; (programs find the statement they are in by it)
    jsr stop_stmt
ns_go:                      ; ($A7B1)
    lda #TEMPST             ; no temporary strings outlive a statement
    sta TEMPPT
    ldy #0
    lda (TXTPTR),y          ; what ended the last statement
    beq ns_eol              ; the end of the line
    cmp #$3A                ; a colon: the next one is on this line
    beq ns_gone
    jmp syntax_err          ; anything else should not be here
ns_eol:
    ldx CURLIN+1
    inx                     ; $FF: direct mode
    beq ns_ready            ; direct mode: the line is done
    ldy #2                  ; (+0 is the 0, +1/+2 the link, +3/+4 the number)
    lda (TXTPTR),y          ; next line's link, high byte: 0 ends the program
    beq ns_end
    iny
    lda (TXTPTR),y          ; the line number of the new line
    sta CURLIN
    iny
    lda (TXTPTR),y
    sta CURLIN+1
    jsr add_txtptr          ; TXTPTR + 4: just before its text
ns_gone:
    jmp (IGONE)             ; run it (ns_exec) unless a program changed it
ns_end:                     ; the program ran out: as END
ns_ready:
    jmp ready               ; READY.

; A = the statement's first character (flags from CHRGET)
exec_stmt:
    beq es_done             ; empty statement
    eor #$80                ; tokens become $00-$7F
    bmi es_let              ; not a token: a variable, LET left out
    cmp #$23                ; $80-$A2 have handlers
    bcs es_go
    asl a                   ; two bytes for each
    tay
    nop                     ; (keeps $B560 as Beat It! needs it: test_entries)
    lda stmt_tab+1,y        ; (the table holds each address - 1)
    pha                     ; high byte first
    lda stmt_tab,y
    pha
    jmp CHRGET              ; whose RTS enters the handler on the next
                            ; character
; not a plain statement token
es_go:
    cmp #$4B                ; GO TO
    bne es_syn
    jsr CHRGET
    cmp #$A4                ; TO has to follow
    bne es_syn              ; GO alone is an error
    jsr CHRGET              ; the line number
    jmp do_goto             ; GO TO is GOTO
es_let:
    jmp do_let              ; no token: an assignment
es_syn:
    jmp syntax_err          ; ?SYNTAX ERROR
es_done:
    rts

; --- END, STOP, CONT, RUN/STOP ---------------------------------------------------
; the STOP key, asked between statements: Z set ends the program as STOP
; does, else back to the caller (a tape loader asks between two blocks)
stop_stmt:
    jsr STOP                ; Z set: pressed
do_stop:
    bne es_done             ; something follows: ?SYNTAX ERROR
    sec                     ; C set: with the BREAK message
    bcs end_go              ; (always)
do_end:
    bne es_done
    clc                     ; C clear: silently
end_go:
    pla                     ; back to READY. without returning to NEWSTT
    pla
    php
    jsr save_cont           ; for CONT
    plp
    bcc ns_ready            ; END: only READY.
do_break:
brk_ready:
    jsr brk_msg             ; BREAK IN line
    jmp ready

; in a program: CONT goes on from TXTPTR
save_cont:
    ldy CURLIN+1
    iny                     ; $FF + 1: direct mode has nothing to continue
    beq scn_done
    ldx #1                  ; two bytes of each
scn_loop:
    lda TXTPTR,x            ; the text pointer
    sta OLDTXT,x
    lda CURLIN,x            ; the line number
    sta OLDLIN,x            ; for CONT
    dex
    bpl scn_loop            ; two bytes
scn_done:
    rts

brk_msg:
    jsr chan_off            ; to the screen
    lda #<brk_txt
    ldy #>brk_txt
    jsr strout              ; BREAK
    jmp print_in            ; IN line

; CONT: go on where STOP, END or the STOP key left off.
do_cont:
    bne es_done             ; nothing may follow
    lda OLDTXT+1
    bne dc_go               ; 0: there is nothing to continue
    ldx #ERR_CONT
    jmp basic_error         ; ?CAN'T CONTINUE
dc_go:
    sta TXTPTR+1
    lda OLDTXT              ; low byte
    sta TXTPTR              ; TXTPTR goes back there
    lda OLDLIN              ; the line
    sta CURLIN
    lda OLDLIN+1
    sta CURLIN+1            ; so messages name it again
    rts

; --- RUN, GOTO, GOSUB, RETURN ---------------------------------------------------
;
; RUN: with a line number it starts there, else at the first line; either way
; the variables are cleared.
do_run:
    bne run_line            ; (Z from CHRGET: no line number)
    lda #0                  ; no KERNAL messages while a program runs
    sta $9D
    jmp run_clr             ; TXTPTR to the start, CLR
run_line:
    lda #0
    sta $9D
    jsr linget              ; LINNUM
    jsr clr_stack           ; (with RESTORE; drops the frames)
go_line:
    jsr goto_line
    jmp newstt              ; (the stack was emptied: no RTS here)

; GOTO line
do_goto:
    jsr linget              ; LINNUM = the number
; continue at line LINNUM: TXTPTR on the 0 before it
goto_line:
    lda CURLIN              ; compare with the current line
    cmp LINNUM
    lda CURLIN+1
    sbc LINNUM+1
    bcs gl_first            ; not later: search from the start
    jsr do_rem              ; a later line: look from the end of this one (a
    lda TXTPTR              ; program may run away from TXTTAB)
    ldx TXTPTR+1
    sec
    adc #0                  ; one more (C set): the next line
    bcc gl_next
    inx
gl_next:
    jsr fl_loop             ; A/X = where to start
    bcs gl_found            ; (else look from the start)
gl_first:
    jsr find_line           ; from the first line on
    bcs gl_found            ; found
gl_undef:
    ldx #ERR_UNDEF          ; the line does not exist
    jmp basic_error         ; ?UNDEF'D STATEMENT
gl_found:
    lda PTRA                ; the address of the line - 1
    sbc #1                  ; (C set)
    sta TXTPTR
    lda PTRA+1
    sbc #0
    sta TXTPTR+1
    lda LINNUM              ; this is the line being run now
    sta CURLIN
    lda LINNUM+1
    sta CURLIN+1
    rts

; stack room for a frame, else ?OUT OF MEMORY
stk_check:
    tsx
    cpx #STKMIN             ; the stack pointer: how much is left
    bcc sc_oom
    rts
sc_oom:
    jmp out_of_mem

; GOSUB frame (5 bytes, token on top): $8D, text pointer after the line
; number, line
;
; GOSUB line. RETURN finds the frame by its token.
do_gosub:
    jsr stk_check
    jsr linget              ; the line to go to
    pla                     ; drop the return address to newstt
    pla
    lda CURLIN+1            ; the line we are in
    pha
    lda CURLIN
    pha
    lda TXTPTR+1            ; the text after the number
    pha
    lda TXTPTR
    pha
    lda #$8D                ; the token of GOSUB
    pha
    jmp go_line             ; GOTO, then newstt

; RETURN: drop what is on the stack down to the last GOSUB frame.
do_return:
    pla                     ; the return address to newstt
    pla
rt_scan:
    tsx
    cpx #STKTOP             ; the stack is empty
    bcs rt_err
    lda $0101,x             ; the token on top
    cmp #$8D                ; GOSUB
    beq rt_found
    cmp #$81                ; FOR
    bne rt_err
    jsr frame_up                     ; a FOR frame inside the subroutine: drop it
    txs
    bne rt_scan             ; (always)
rt_found:
    pla                     ; the token
    pla
    sta TXTPTR              ; the text pointer
    pla
    sta TXTPTR+1
    pla
    sta CURLIN              ; and the line
    pla
    sta CURLIN+1
    jsr do_data             ; (ON ... GOSUB: past the rest of the list)
    jmp newstt
rt_err:
    ldx #ERR_RETURN
    jmp basic_error         ; ?RETURN WITHOUT GOSUB

; --- IF, REM, DATA ---------------------------------------------------------------
; IF expression THEN statement or line, or IF expression GOTO line.
do_if:
    jsr frmevl              ; the condition
    lda VALTYP
    bpl if_num              ; bit 7: a string
    jsr str_free            ; a string is true when it is not empty
    sta FACEXP              ; as if it were an exponent: 0 = false
if_num:
    jsr CHRGOT
    cmp #$89                ; GOTO: a statement
    beq if_tok
    lda #$A7                ; THEN
    jsr synchr              ; ?SYNTAX ERROR unless it is there
if_tok:
    lda FACEXP              ; 0 only when the number is 0
    beq do_rem              ; false: the rest of the line is skipped
    jmp if_then             ; true: what follows THEN

; REM: skip to the 0 at the end of the line.
do_rem:
    ldy #0                  ; from here on
rem_loop:
    lda (TXTPTR),y          ; the next byte
    beq add_txtptr          ; the end of the line
    iny
    bne rem_loop
; DATA: does nothing when it is run; skip to the end of the statement.
do_data:
    jsr data_end
; TXTPTR += Y
add_txtptr:
    tya
    ldx #TXTPTR
; the zero-page word at X += A
add16:
    clc
    adc $00,x               ; + the low byte
    sta $00,x
    bcc at_done             ; no carry
    inc $01,x               ; carry
at_done:
    rts

; Y = offset of the end of this statement: a colon outside quotes, or 0
data_end:
    ldx #0                  ; X = $FF inside quotes, else 0
    ldy #0
de_loop:
    lda (TXTPTR),y
    beq de_done             ; the end of the line
    cmp #$22                ; a quote
    bne de_q
    txa                     ; turn X over
    eor #$FF
    tax
    bcs de_next             ; (always: C from the CMP)
de_q:
    cpx #0
    bne de_next             ; inside quotes nothing counts
    cmp #$3A                ; a colon
    beq de_done             ; yes: the end of the statement
de_next:
    iny                     ; the next character
    bne de_loop
de_done:
    rts

; --- LET -------------------------------------------------------------------------
; [LET] var = expression. FORPNT = the variable afterwards.
do_let:
    jsr parse_name          ; VARNAM and the type
    lda RSVD                ; a name that means something else?
    beq let_var             ; no
    cmp #2                  ; TI$ may be set, TI and ST may not
    bne let_syn
    jmp ti_let              ; TI$ = "hhmmss"
let_syn:
    jmp syntax_err
let_var:
    jsr gv_create           ; VARPNT = its value, created if it is new
    lda VARPNT              ; the expression may use other variables:
    pha                     ; keep everything about this one
    lda VARPNT+1            ; high byte
    pha
    lda INTFLG              ; integer?
    pha
    lda VALTYP              ; string?
    pha
    jsr CHRGOT              ; the character after the name
    cmp #$B2                ; =
    bne let_syn
    jsr CHRGET
    jsr frmevl              ; the value, in FAC
    pla
    eor VALTYP              ; number to string or string to number?
    bmi tm_err              ; ?TYPE MISMATCH
    pla
    sta INTFLG              ; as for the variable
    pla
    sta FORPNT+1            ; where the value goes
    pla
    sta FORPNT              ; low byte
; store the expression's value in the variable at FORPNT (INTFLG, VALTYP
; give its type)
assign:
    lda VALTYP
    bpl as_num
    jmp str_assign          ; strings: descriptor and heap
as_num:
    bit INTFLG
    bmi as_int
    jmp fac_forpnt          ; a float: pack FAC into the variable
; An integer variable (A%): the value is rounded down to -32768..32767 and
; stored high byte first.
as_int:
    jsr facint16            ; A = high, Y = low
    pha
    tya
    ldy #1
    sta (FORPNT),y          ; low byte second
    pla
    dey
    sta (FORPNT),y          ; high byte first
    rts

tm_err:
    ldx #ERR_TYPE
    jmp basic_error         ; ?TYPE MISMATCH

; --- CLR, NEW ----------------------------------------------------------------------
; CLR
do_clr:
    bne cl_rts              ; nothing may follow
    jmp clr_stack           ; (also RESTORE, and an empty stack)
cl_rts:
    rts

; NEW
do_new:
    bne cl_rts              ; nothing may follow
new_go:                     ; ($A644)
    jsr scrub               ; an empty program
    jmp run_clr             ; (back to a caller as well: programs call $A644)

; --- FOR / NEXT ------------------------------------------------------------------
; X = the stack pointer above the FOR frame at X; C clear
frame_up:
    txa                     ; 18 bytes per frame
    clc
    adc #18
    tax
    rts
; FOR frame on the stack, 18 bytes, token on top:
;   +0 $81  +1/+2 variable  +3 step sign  +4..+8 step  +9..+13 limit
;   +14/+15 text pointer at the end of the FOR statement  +16/+17 line
for_syn:
    jmp syntax_err
; FOR var = start TO limit [STEP step]. The variable is set first; the loop
; body always runs at least once, because the test is in NEXT.
do_for:
    jsr parse_name
    lda RSVD                ; TI, TI$ or ST
    ora VALTYP              ; a string
    ora INTFLG              ; an integer
    bne for_syn             ; a float variable only
    jsr let_var             ; var = start; FORPNT = the variable
    pla                     ; the return address to newstt
    pla
    jsr find_for            ; FOR on a variable already looping: that loop
    bcc for_new             ; and the ones inside it end
    jsr frame_up            ; X = the stack above that frame
    txs
for_new:
    jsr stk_check           ; ?OUT OF MEMORY when the stack is too full
    lda CURLIN+1            ; +16/+17: the line
    pha
    lda CURLIN
    pha
    jsr data_end            ; where the statement ends
    tya                     ; +14/+15: NEXT comes back here
    clc
    adc TXTPTR              ; TXTPTR + the length
    tax                     ; X = low byte
    lda TXTPTR+1            ; high byte
    adc #0                  ; with the carry
    pha                     ; on the stack: high byte first
    txa
    pha                     ; low byte
    jsr CHRGOT              ; TO has to follow the start value
    cmp #$A4                ; TO
    bne for_syn
    jsr CHRGET
    jsr frmnum              ; the limit
    jsr push_fac            ; limit
    jsr CHRGOT
    cmp #$A9                ; STEP
    bne for_one
    jsr CHRGET
    jsr frmnum              ; the step
    bpl for_step            ; (always: N clear after the type check)
; no STEP: 1
for_one:
    lda #<fc_one            ; low byte
    ldy #>fc_one            ; high byte
    jsr fp_ldfac            ; FAC = 1
for_step:
    jsr fp_sign             ; A = $FF, 0 or 1
    sta CNT
    jsr push_fac            ; the step
    lda CNT                 ; +3: its sign
    pha
    lda FORPNT+1            ; +1/+2: the variable
    pha
    lda FORPNT
    pha
    lda #$81                ; +0: the token of FOR
    pha
    jmp newstt

; push FAC, rounded and packed (5 bytes, exponent on top)
push_fac:
    ldx #<TMPF
    ldy #>TMPF
    jsr fp_stfac            ; rounded and packed at TMPF
    pla                     ; the return address out of the way
    sta RET                 ; low byte
    pla
    sta RET+1               ; high byte
    ldx #4                  ; five bytes
pf_loop:
    lda TMPF,x              ; last byte first, so they lie in order
    pha
    dex
    bpl pf_loop
    lda RET+1               ; and back
    pha
    lda RET
    pha
    rts

; the FOR frame for FORPNT (any frame when FORPNT high is 0): C set and X
; such that the frame's token is at $0101,X (relative to the caller's stack)
;
; A FOR frame's variable: low byte at $0102,X, high byte at $0103,X.
find_for:
    tsx
    inx                     ; leave out our own return address
    inx
ff_loop:
    cpx #STKTOP             ; the stack is empty from here on
    bcs ff_none
    lda $0101,x             ; the token
    cmp #$81
    bne ff_none             ; a GOSUB frame hides the loops outside it
    lda FORPNT+1
    beq ff_yes              ; NEXT without a name: the innermost loop
    eor $0103,x             ; the variable's address, high byte
    bne ff_next             ; another variable
    lda $0102,x             ; low byte
    cmp FORPNT
    beq ff_yes              ; this is the loop
ff_next:
    jsr frame_up            ; the frame outside this one
    bcc ff_loop             ; (always)
ff_none:
    clc                     ; C clear: none
    rts
ff_yes:
    sec                     ; C set: X = the frame
    rts

; NEXT [var[,var...]]: add the step, then either back to the statement after
; FOR or, past the limit, drop the frame and go on.
do_next:
    pla                     ; the return address to newstt
    pla
    lda #0                  ; high byte 0: any variable
    sta FORPNT+1
    jsr CHRGOT
    beq nx_find             ; no name
nx_var:
    jsr gv_forpnt           ; FORPNT = the variable
nx_find:
    jsr find_for
    bcs nx_found
    ldx #ERR_NEXT
    jmp basic_error         ; ?NEXT WITHOUT FOR
nx_found:
    txs                     ; frames inside this loop end
    stx CNT                 ; the stack pointer: base of the frame
    lda $0102,x             ; variable + step
    ldy $0103,x
    jsr fp_ldfac            ; the variable's value
    lda CNT
    clc                     ; $0100 + SP + 5: the step on the stack
    adc #5                  ; the step is 5 bytes above the frame's start
    ldy #$01                ; page 1
    jsr fp_addmem           ; FAC = step + variable
    ldx CNT                 ; X = the frame again
    lda $0102,x             ; the variable's address, low byte
    ldy $0103,x             ; high byte
    tax                     ; back into the variable
    jsr fp_stfac            ; stored, and FAC rounded with it
    lda CNT
    clc                     ; $0100 + SP + 10: the limit
    adc #10
    ldy #$01
    jsr fp_cmpmem           ; against the limit
    ldx CNT
    cmp $0104,x             ; same sign as the step: done
    beq nx_done
; not done: TXTPTR and CURLIN from the frame
    ldy #0
nx_back:
    lda $010F,x             ; where the FOR statement ended
    sta TXTPTR,y
    lda $0111,x             ; and its line
    sta CURLIN,y
    inx                     ; the next byte of both
    iny
    cpy #2                  ; two bytes
    bne nx_back
    jmp newstt              ; the statement after FOR
nx_done:
    jsr frame_up            ; done: drop the frame
    txs
    jsr lsv_comma           ; NEXT I,J
    bne nx_end
    jmp nx_var              ; yes: the next variable
nx_end:
    jmp newstt

; --- PRINT -----------------------------------------------------------------------
; PRINT list. Items may follow each other without a separator; only "," or ";"
; at the end keeps the cursor on the line.
pr_after:
    jsr CHRGOT
do_print:
    beq pr_cr               ; the end of the list: a new line
pr_item:
    cmp #$A3                ; TAB(
    beq pr_tab
    cmp #$A6                ; SPC(
    beq pr_tab
    cmp #$2C                ; a comma
    beq pr_comma
    cmp #$3B                ; a semicolon
    beq pr_semi
    jsr frmevl              ; an expression
    lda VALTYP
    bmi pr_str              ; bit 7: a string
    jsr fp_fout             ; the number as text; A/Y = its address
    jsr strout
    jsr out_spc             ; after a number: cursor right (space to a file)
    jmp pr_after
pr_str:
    jsr str_free            ; A = length, INDEX = the text
    jsr str_print
    jmp pr_after
pr_comma:                   ; to the next 10-column zone
    lda $D3                 ; the cursor column
    sec
pc_mod:
    sbc #10                 ; column mod 10, minus 10
    bcs pc_mod
    eor #$FF                ; 10 - (column mod 10)
    adc #1
    jsr out_spcs            ; that many cursor rights
pr_semi:
    jsr CHRGET              ; the character after the separator
    bne pr_item             ; nothing: no new line
    rts
; TAB(n) and SPC(n); the token includes the bracket.
pr_tab:
    pha                     ; which one
    jsr CHRGET
    jsr getbyt              ; X = n, 0 to 255
    jsr CHRGOT
    cmp #$29                ; the closing bracket
    bne pr_syn
    pla
    cmp #$A6                ; carry set for SPC(
    txa                     ; A = n
    bcs pr_spc              ; SPC: as it is
    sec
    sbc $D3                 ; TAB: to column n, if it is still ahead
    bcc pr_semi             ; already past it: nothing
pr_spc:
    jsr out_spcs
    beq pr_semi             ; (always: X = 0 after it)
pr_syn:
    jmp syntax_err
.pin $AAD7, pr_cr
.pin $AB47, CHROUT          ; (the character in A)
pr_cr:
    lda #$0D                ; RETURN
    jsr CHROUT
    bit CHANNL              ; files 128 and up: a line feed too
    bpl pc_done
    lda #$0A                ; LF
    jmp CHROUT
pc_done:
    rts

; A cursor-rights (spaces to a file)

; print A characters from (INDEX)
str_print:
    ldy #0                  ; index
    tax                     ; X = the length
    beq sp_done
sp_loop:
    lda (INDEX),y
    jsr CHROUT              ; (keeps X)
    iny                     ; the next character
    dex                     ; count
    bne sp_loop
sp_done:
    rts

; a string answer at TXTPTR (current character): "quoted", or up to a comma
; or colon. Leaves a temporary descriptor and TXTPTR on what follows.
in_string:
    jsr CHRGOT
    ldx #$2C                ; a comma ends it
    cmp #$22                ; a quote?
    bne is_scan
    ldx #TXTPTR
    jsr inc16               ; the text starts after it
    ldx #$22                ; and the next quote ends it
is_scan:
    stx CNT                 ; the character that ends it
    ldy #0
is_len:
    lda (TXTPTR),y
    beq is_end              ; the end of the line ends it too
    cmp CNT
    beq is_end
    cpx #$22                ; inside quotes a colon is text
    beq is_more             ; (a quote: over to the other test)
    cmp #$3A                ; a colon
    beq is_end              ; the end of the item
is_more:
    iny                     ; one character more
    bne is_len
is_end:
    sty SCR1                ; the length (str_mktemp changes Y)
    tya
    ldx TXTPTR              ; X/Y = the text
    ldy TXTPTR+1
    jsr str_mktemp          ; a descriptor for it, copied if needed
    ldy SCR1
    lda (TXTPTR),y
    cmp #$22                ; the closing quote
    bne is_skip
    iny                     ; step over it
is_skip:
    jmp add_txtptr          ; TXTPTR past the string
