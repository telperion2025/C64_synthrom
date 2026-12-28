; Expressions. Precedence, lowest first: OR, AND, NOT, relations (< = >
; and their pairs), + -, * /, unary minus, ^. A number ends in FAC
; (VALTYP 0); a string as the address of its descriptor (length, address)
; in $64/$65 (VALTYP $FF). The left operand waits on the 6502 stack: a
; number rounded (as stock does before an operator), a string as its
; descriptor address.
;
; HOW IT WORKS
; ev_prec reads one term, then looks at the operator behind it. If that binds
; tighter than the operator the caller is working on, the left operand is
; pushed and ev_prec calls itself for the right one; otherwise it returns. The
; number passed in A (and kept on the stack) is the caller's precedence.
; Example, 2+3*4: the term 2, then + (precedence 5, more than 0): push 2 and
; evaluate the right side at level 5. There the term is 3, and * (6) binds
; tighter: push 3, evaluate 4 at level 6. Then 3*4, then 2+12.

; A numeric expression into FAC (?TYPE MISMATCH for a string).
frmnum:
    jsr frmevl
; The value just computed must be a number.
chknum:
    lda VALTYP
    bmi ck_tm               ; bit 7: a string
    rts
; The value just computed must be a string.
chkstr:
    lda VALTYP
    bpl ck_tm
    rts                     ; 0-255, unsigned
ck_tm:
    jmp tm_err              ; ?TYPE MISMATCH

; the expression starting at the current character; TXTPTR ends on the
; character after it
frmevl:
    ldx #TXTPTR             ; one character back: ev_term starts with
    jsr dec16               ; CHRGET, which steps forward first
    lda #0                  ; the lowest level: take every operator
; A = the lowest operator precedence that may be taken
ev_prec:
    pha                     ; the level, looked at after each term
    tsx
    cpx #STKMIN             ; room on the stack for another level?
    bcs ev_room
    jmp out_of_mem
ev_done:
    pla                     ; the level is no longer needed
    rts
ev_room:
    jsr ev_term             ; the first (or the right) operand
; After a term, and after each operation: is there an operator?
ev_loop:
    jsr CHRGOT
    ldx #0
    stx SCR2                ; no relations collected yet
    cmp #$B1                ; ">" is the first of the three tokens
    bcc ev_arith
    cmp #$B4                ; above "<": not an operator
    bcs ev_done
    ldx #4                  ; relations: precedence 4, checked before the
    stx SCR1                ; operator characters are taken
    pla                     ; our level
    pha
    cmp SCR1
    bcs ev_done             ; the caller's operator goes first
    jsr CHRGOT
; Relations may be combined (<=, <>, >=, also with a space between): each sign
; adds its bit.
ev_rel:                     ; > = <: bits 1 2 4 of the mask
    sec
    sbc #$B1                ; 0, 1 or 2
    tax
    lda rel_bits,x
    and SCR2
    bne ev_relsyn           ; the same one twice
    lda rel_bits,x
    ora SCR2
    sta SCR2
    jsr CHRGET              ; another one?
    cmp #$B1                ; the relation tokens are $B1, $B2 and $B3
    bcc ev_relend           ; below them
    cmp #$B4
    bcc ev_rel              ; one of them: take it, too
ev_relend:
    ldx #TXTPTR             ; the next CHRGET reads this character again
    jsr dec16
    ldx #7                  ; operator 7: compare
    bne ev_push             ; (always)
ev_relsyn:
    jmp syntax_err
ev_arith:
    cmp #$AA                ; "+" is the first of the arithmetic tokens
    bcc ev_done             ; below it: not an operator
    sbc #$AA                ; (C is set)
    tax                     ; 0 + 1 - 2 * 3 / 4 ^ 5 AND 6 OR
ev_op:
    lda op_prec,x           ; how tightly it binds
    sta SCR1
    pla                     ; our level
    pha
    cmp SCR1
    bcs ev_done             ; binds no tighter than what called us
; The operator is taken: save the left operand and get the right one.
ev_push:
    stx EVOP                ; 0-7
    lda #>ev_loop+$FFFF     ; the operator (below) returns to the loop
    pha
    lda #<ev_loop+$FFFF
    pha
    lda VALTYP
    bmi ev_pushs            ; a string
    jsr fp_round            ; fold the rounding byte in
    ldy #5                  ; sign, mantissa, exponent on top
ev_pushf:
    lda FACEXP,y            ; $66 down to $61
    pha
    dey
    bpl ev_pushf
    bmi ev_pusht            ; (always)
ev_pushs:
    lda $65                 ; the address of the descriptor
    pha
    lda $64
    pha
ev_pusht:
    lda VALTYP              ; its type
    pha
    lda SCR2                ; the relations asked for
    pha
    lda EVOP                ; the operator
    pha
    lda SCR1                ; the right side is evaluated at this level
    jsr ev_prec             ; the right operand
    pla
    sta SCR1                ; operator
    pla
    sta SCR2                ; relational mask
    pla
    eor VALTYP              ; both of the same type?
    bmi ev_tm
    lda VALTYP
    bmi ev_str              ; two strings
    ldy #0                  ; the left operand into ARG
ev_popf:
    pla                     ; exponent first, the sign last
    sta ARGEXP,y
    iny
    cpy #6                  ; six bytes
    bne ev_popf
    lda #0                  ; it was rounded when it was pushed
    sta ARGOV
    lda SCR1                ; the routine for the operator
    asl a
    tax
    lda num_ops+1,x         ; (address - 1)
    pha
    lda num_ops,x
    pha
    rts                     ; (enters the routine)
; Two strings: only + and the relations are defined.
ev_str:
    pla                     ; PTRB = the left descriptor
    sta PTRB
    pla
    sta PTRB+1
    lda SCR1
    beq ev_concat           ; operator 0: +
    cmp #7                  ; the relations
    bne ev_tm
    jsr str_cmp             ; A = $FF, 0 or 1
    jmp rel_set
ev_concat:
    jmp str_concat
ev_tm:
    jmp tm_err              ; ?TYPE MISMATCH

; numeric operators: FAC = ARG <op> FAC; RTS goes back to the operator
; loop (ev_push put its address under the operand). +, *, / and ^ are the
; float package's own routines.
op_sub:
    jmp fp_sub              ; FAC = ARG - FAC
; AND and OR work bit by bit on 16-bit integers; -1 (true) has all bits set,
; so they serve as logical operators too.
op_and:
    sec                     ; C set: AND
    .byte $24               ; (BIT zp: skips the CLC)
op_or:
    clc                     ; C clear: OR
    php
    jsr facint16            ; right
    sta CNT                 ; high byte
    sty CNT+1               ; low byte
    jsr fp_swap             ; the left operand into FAC
    jsr facint16            ; left
    plp                     ; which one?
    bcc oo_or               ; C clear: OR
    and CNT                 ; AND of the low bytes
    pha                     ; keep it
    tya                     ; the high byte
    and CNT+1               ; AND
    jmp oo_done
oo_or:
    ora CNT                 ; OR of the low bytes
    pha                     ; keep it
    tya                     ; the high byte
    ora CNT+1
oo_done:
    tay                     ; low byte in Y
    pla                     ; high byte in A
    jmp fp_from_ay
op_rel:
    lda $6A                 ; pack ARG in place, then compare FAC with it
    asl a                   ; as in a number in memory
    asl ARGSGN
    ror a
    sta $6A
    ldy #0                  ; A/Y = the address of ARG, page 0
    lda #ARGEXP
    jsr fp_cmpmem
rel_set:                    ; A = $FF left > right, 0 equal, 1 left < right
    clc                     ; 0, 1 or 2
    adc #1
    tax
    lda rel_bits,x          ; 1 for >, 2 for =, 4 for <
    and SCR2                ; was it asked for?
    beq rs_false            ; no: A = 0
    lda #$FF                ; yes: -1
rs_false:
    tay
    jsr fp_from_ay          ; -1 true, 0 false
    lda #0                  ; the result is a number
    sta VALTYP
    rts

; a string expression: A = its length, INDEX = its text (released)
frmstr:
    jsr frmevl
str_chk:
    jsr chkstr
    jmp str_free            ; A = length, INDEX = the text

; a string expression as the SETNAM name
frm_nam:
    jsr frmevl
nam_str:                    ; ($E25A) the string in FAC
    jsr str_chk
    ldx INDEX
    ldy INDEX+1
    jmp $FFBD               ; SETNAM

; --- terms -------------------------------------------------------------------
; One operand: a number, a string in quotes, a variable, a function, a
; bracket, or one of the signs in front of these.
ev_term:
    jmp (IEVAL)             ; eval_def unless a program changed it

; IEVAL default, after its first CHRGET (eval_def in entries.asm)
et_next:
    jmp eval_def
et_have:
    bcs et_nd               ; C clear: a digit
et_num:
    jmp fp_fin              ; read the number at TXTPTR
et_nd:
    cmp #$2E                ; ".5" is a number, too
    beq et_num
    cmp #$AB                ; unary minus
    beq et_neg
    cmp #$AA                ; unary plus: ignored
    beq et_next
    cmp #$22                ; "
    beq et_strlit
    cmp #$A8                ; NOT
    beq et_not
    cmp #$28                ; (
    beq et_paren
    cmp #$A5                ; FN
    bne et_nfn
    jmp et_fn
et_nfn:
    cmp #$FF                ; pi (the token, or the character typed)
    beq et_pi
    cmp #$DE
    beq et_pi
    cmp #$B4                ; the functions are $B4 to $CA
    bcc et_letter           ; an operator that cannot start a value
    cmp #$CB
    bcs et_letter           ; above the functions
    jmp et_func             ; a function
et_letter:
    jsr isletter            ; a letter starts a variable
    bcs et_var              ; a variable
    jmp syntax_err          ; nothing that can start a value
et_pi:
    lda #<K_c_pi            ; pi in the KERNAL: low byte
    ldy #>K_c_pi            ; high byte
    jsr fp_ldfac            ; FAC = pi
    jmp CHRGET              ; step past it
et_neg:
    lda #6                  ; only ^ binds tighter than a minus sign
    jsr ev_prec
    jsr chknum
; unary minus: zero stays positive
fp_negop:
    lda FACEXP
    beq fn_rts
; FAC = -FAC (the sign flips even on zero, as subtraction does)
fp_neg:
    lda FACSGN              ; the sign byte
    eor #$FF                ; the other way round
    sta FACSGN
fn_rts:
    rts
et_not:
    lda #3                  ; NOT binds looser than the relations
    jsr ev_prec
    jsr chknum
fac_not:                    ; NOT ($AED4): FAC = NOT FAC
    jsr facint16            ; A = high, Y = low
    eor #$FF                ; every bit the other way round
    pha
    tya
    eor #$FF
    jmp oo_done             ; back to a number
et_paren:
    lda #0                  ; inside brackets everything is allowed
    jsr ev_prec
; The current character must be ")"; then the next one.
chkcls:
    lda #$29
; the current character must be A; then the next one
synchr:
    ldy #0
    cmp (TXTPTR),y          ; the current character
    bne sy_syn              ; something else
sy_get:
    jmp CHRGET              ; past it
sy_syn:
    jmp syntax_err          ; ?SYNTAX ERROR
; The current character must be ","; then the next one.
chkcom:
    lda #$2C
    bne synchr              ; (always)
; The current character must be "("; then the next one.
chkopn:
    lda #$28
    bne synchr              ; (always)

; "text": a temporary descriptor pointing at the text itself
et_strlit:
    jsr in_string
    jmp CHRGOT              ; past the closing quote

et_var:
    jsr parse_name          ; VARNAM and the type
    lda RSVD
    bne et_rsvd             ; TI, TI$ or ST
    jsr gv_find             ; VARPNT = its value (a 0 if there is none)
    lda VALTYP
    bmi et_svar             ; a string variable
    bit INTFLG
    bmi et_ivar             ; an integer variable
    lda VARPNT              ; a float: unpack it
    ldy VARPNT+1
    jmp fp_ldfac
et_ivar:
    ldy #0                  ; high byte first
    lda (VARPNT),y
    pha
    iny
    lda (VARPNT),y
    jmp oo_done             ; to FAC
et_svar:
    lda VARPNT              ; the value of a string is the address of
    sta $64                 ; its descriptor
    lda VARPNT+1            ; high byte
    sta $65                 ; in the last FAC bytes
    rts
et_rsvd:
    cmp #2                  ; 2: TI$
    bne et_tist
    jmp ti_term             ; TI$
et_tist:
    cmp #1                  ; 1: TI
    bne et_st               ; 3: ST
    jmp et_ti               ; the clock as a number
et_st:
    lda $90                 ; ST: the I/O status
; FAC = A, unsigned byte
fac_byte:
    ldy #0                  ; the upper two bytes are 0
    sty $62
    sty $63
; FAC = $62 $63 (high, middle) and A (low), unsigned 24-bit
fac_low:
    sta $64                 ; the low byte
fac_norm:
    lda #0                  ; the last mantissa byte
    sta $65                 ; is 0
    sta VALTYP              ; a number
    lda #$98                ; exponent: the point after 24 bits
    bne fac_exp             ; (always)
; GETTIME ($AF7E jumps here): FAC = the 32-bit integer in $62-$65 (high
; first), positive. Programs put the jiffy clock there with COPYTIME, and may
; keep something of their own in VALTYP.
e_gettime:
    lda #$A0                ; exponent: the point after 32 bits
fac_exp:
    sta FACEXP
    lda #0                  ; positive
    sta FACSGN
    sta FACOV
    jmp fp_norm             ; into the usual form

; --- functions ($B4-$CA): token ( argument ) ---------------------------------
;
; The argument is evaluated here, its type checked, and the routine entered
; through fn_tab with RTS. The routine's own RTS then goes back to the
; expression.
et_func:
    pha                     ; the token, while the argument is read
    jsr CHRGET
    jsr chkopn
    jsr frmevl              ; the argument
    pla
    pha
    cmp #$C8                ; LEFT$ RIGHT$ MID$ read the rest themselves
    bcs ef_more
    jsr chkcls
ef_more:
    pla
    sec                     ; 0 for the first function, SGN
    sbc #$B4
    tay                     ; the argument's type: a string for LEN, VAL,
    lda VALTYP              ; ASC, LEFT$, RIGHT$, MID$; FRE and POS take
    cpy #4                  ; either; a number for the others
    beq ef_go
    cpy #5                  ; POS
    beq ef_go
    cpy #15                 ; LEN
    beq ef_str              ; (15) string wanted
    cpy #17                 ; STR$ and below
    bcc ef_num              ; number wanted
    cpy #19                 ; CHR$
    beq ef_num              ; number wanted
ef_str:
    eor #$FF                ; turn the type over: a string is right now
ef_num:
    tax                     ; N = the wrong type
    bpl ef_go               ; the right type
    jmp tm_err              ; ?TYPE MISMATCH
ef_go:
    tya                     ; the function's number
    asl a                   ; two bytes for each address
    tax                     ; X = the place in the table
    lda fn_tab+1,x          ; (address - 1)
    pha
    lda fn_tab,x
    pha
    rts

; CHR$(n)
fn_chr:
    jsr conint              ; X = A = the code
; a new one-character string holding A
chr_str:
    pha
    lda #1
    jsr str_alloc           ; FRESPC = one free byte in the heap
    pla
    ldy #0                  ; the character
    sta (FRESPC),y
    lda #1
; the temporary for the A bytes just allocated at FRESPC
str_made:
    ldx FRESPC
    ldy FRESPC+1
    jmp str_mktemp

; FRE(x)
fn_fre:
    lda VALTYP              ; FRE(x): free bytes after a collection, as a
    bpl ff_num              ; signed 16-bit number (stock's quirk)
    jsr str_free            ; a string argument is released
ff_num:
    lda #0
    sta VALTYP
    jsr gc                  ; throw away what is no longer used
    lda FRETOP              ; the gap between strings and arrays
    sec                     ; FRETOP - STREND
    sbc STREND
    tay                     ; Y = low byte
    lda FRETOP+1            ; high byte
    sbc STREND+1            ; with the borrow
    jmp fp_from_ay          ; as a signed number, like stock
; LEN(x$)
fn_len:
    jsr str_free            ; A = the length
    jmp fac_byte

; --- numbers to integers ----------------------------------------------------
; FAC -> A (high) / Y (low), signed, rounded down; ?ILLEGAL QUANTITY
; outside -32768..32767 (the ADRAY1 routine)
facint16:
    lda FACEXP
    cmp #$91                ; |x| >= 65536 (exponent over 16 bits)?
    bcs fi_illq
    jsr fp_qint             ; $62-$65 = the integer, rounded down
    lda $64
    asl a                   ; C = the sign of the 16-bit result
    lda #0
    adc #$FF
    eor #$FF                ; the sign extension of $64
    cmp $62                 ; the two bytes above must be all sign
    bne fi_illq
    cmp $63
    bne fi_illq
    clc                     ; (C clear, as stock)
    lda $64
    ldy $65                 ; (N and Z from the low byte, as stock)
    rts
fi_illq:
    jmp illq_err

; byte 0-255 -> X (and A)
com_byte:                   ; ",byte" -> X
    jsr chkcom
getbyt:
    jsr frmnum
; FAC to a byte.
conint:
    jsr facint16            ; A = high, Y = low
    tax                     ; 0 to 255 only
    bne fi_illq
    tya
    tax
    rts

illq_err:
    ldx #ERR_ILLQ
    jmp basic_error

; --- variables -----------------------------------------------------------------
; Is A a letter (A-Z)? Out: C set = yes. A, X, Y kept.
isletter:
    cmp #$5B
    bcs il_no               ; "[" and above
    cmp #$41                ; C clear below "A"
    rts
il_no:
    clc
    rts

; the variable name at the current character -> VARNAM (two bytes: string
; names have bit 7 of the second, integer names of both), VALTYP, INTFLG;
; RSVD for TI, TI$ and ST. Letters and digits after the second character
; are skipped, as in BASIC V2.
parse_name:
    jsr CHRGOT
    jsr isletter            ; it has to start with a letter
    bcs pn_ok
    jmp syntax_err
pn_ok:
    sta VARNAM              ; the first character
    ldx #0
    stx VALTYP              ; a number,
    stx INTFLG              ; not an integer,
    stx RSVD                ; not a reserved name,
    stx VARNAM+1            ; and no second character yet
    jsr CHRGET
    bcc pn_2nd              ; a digit
    jsr isletter
    bcc pn_sfx
pn_2nd:
    sta VARNAM+1            ; the second character
pn_skip:
    jsr CHRGET              ; skip the rest of the name
    bcc pn_skip
    jsr isletter
    bcs pn_skip
pn_sfx:
    cmp #$25                ; %
    bne pn_str
    lda #$80
    sta INTFLG
    ora VARNAM              ; mark the first byte
    sta VARNAM
    bne pn_hi               ; (always)
pn_str:
    cmp #$24                ; $
    bne pn_rsvd
    lda #$FF
    sta VALTYP
pn_hi:
    lda VARNAM+1            ; mark the second byte
    ora #$80
    sta VARNAM+1
    jsr CHRGET
pn_rsvd:
    ldx #2                  ; three reserved names
pr_cmp:
    lda rsvd_names,x        ; first characters
    cmp VARNAM
    bne pr_nx
    lda rsvd_names+3,x      ; second characters
    cmp VARNAM+1            ; the second character, too
    beq pr_hit              ; found: X says which one
pr_nx:
    dex
    bpl pr_cmp
    rts
pr_hit:
    inx                     ; 1 TI, 2 TI$, 3 ST
    stx RSVD
    rts

; the variable at TXTPTR, made if new -> FORPNT (and VARPNT)
gv_forpnt:
    jsr parse_name          ; the name
    jsr gv_create           ; find it, or make it
    lda VARPNT              ; its value's address
    sta FORPNT
    lda VARPNT+1            ; high byte
    sta FORPNT+1
    rts

; after parse_name: VARPNT = an array element when "(" follows, else the
; simple variable (gv_find: a zero constant when it does not exist)
gv_create:
    sec                     ; C set: create it
    .byte $24               ; (BIT zp: skips the CLC)
gv_find:
    clc                     ; C clear: only look
    php
    jsr CHRGOT
    cmp #$28
    bne vf_start
    plp                     ; (C as asked for)
    jmp ary_get             ; an array element

; VARPNT = the value of the variable VARNAM. var_find: a zero constant when
; it does not exist; var_create: makes it (7 bytes: name, 5 value bytes),
; moving the arrays up.
var_find:
    clc
    .byte $24               ; (BIT zp: skips the SEC)
var_create:
    sec
    php
vf_start:
    lda VARTAB              ; the table of simple variables, 7 bytes each
    ldx VARTAB+1
vf_loop:
    sta PTRA
    stx PTRA+1
    cpx ARYTAB+1            ; at the end?
    bne vf_cmp              ; not yet
    cmp ARYTAB              ; the same page: low byte
    beq vf_none             ; no such variable
vf_cmp:
    ldy #0                  ; the first character
    lda (PTRA),y            ; both bytes of the name have to agree
    cmp VARNAM              ; the one looked for?
    bne vf_next             ; no
    iny
    lda (PTRA),y            ; the second character
    cmp VARNAM+1
    beq vf_found            ; found
vf_next:
    ldx PTRA+1              ; the next one
    lda PTRA                ; low byte
    clc
    adc #7                  ; seven bytes for each variable
    bcc vf_loop
    inx                     ; into the next page
    bne vf_loop             ; (always)
vf_none:
    plp                     ; create it?
    bcc vf_nil
    jmp vf_new
vf_nil:
    lda #<zero5             ; five bytes of 0: the number 0, or an empty
    sta VARPNT              ; string
    lda #>zero5
    sta VARPNT+1
    clc                     ; C clear: not found
    rts
vf_found:
    plp                     ; (C is not needed any more)
vf_set:
    lda PTRA                ; the value follows the two bytes of the name
    clc
    adc #2                  ; + 2
    sta VARPNT              ; the value's address
    lda PTRA+1              ; high byte
    adc #0                  ; with the carry
    sta VARPNT+1
    sec                     ; C set: found
    rts
vf_new:
    lda STREND              ; room below the strings for 7 more bytes
    clc
    adc #7                  ; + 7
    sta INDEX2              ; the new end of the arrays
    lda STREND+1            ; high byte
    adc #0                  ; with the carry
    sta INDEX2+1
    jsr room_check          ; ?OUT OF MEMORY if there is none
    lda STREND              ; the arrays move up over the new variable
    sta PTRB
    lda STREND+1
    sta PTRB+1
    jsr move_up             ; [PTRA, PTRB): PTRA is still ARYTAB
    lda INDEX2              ; the end of the arrays
    sta STREND
    lda INDEX2+1            ; high byte
    sta STREND+1
    lda #7                  ; seven bytes
    ldx #ARYTAB             ; VARTAB stays, ARYTAB moves up
    jsr add16               ; the arrays start 7 bytes further up
    jsr put_name            ; VARNAM at PTRA; Y = 1
    lda #0
vf_zero:
    iny                     ; value bytes 2 to 6
    sta (PTRA),y
    cpy #6
    bne vf_zero
    jmp vf_set

; INDEX2 (a new end of variables) must stay at or below FRETOP; collect
; the strings once if it does not
room_ay:                    ; ($A408) the same for A (low) / Y (high)
    sta INDEX2              ; low byte
    sty INDEX2+1            ; high byte
room_check:
    jsr rc_test             ; does it fit?
    bcs rc_ok               ; yes
    jsr gc                  ; collect the garbage, then look again
    jsr rc_test
    bcs rc_ok
    jmp out_of_mem
rc_test:                    ; C set: it fits
    lda FRETOP              ; FRETOP - INDEX2
    cmp INDEX2              ; low bytes
    lda FRETOP+1            ; high bytes
    sbc INDEX2+1            ; with the borrow
rc_ok:
    rts

; --- strings --------------------------------------------------------------------
; temporary descriptor for A bytes at X (low) / Y (high); its address in
; $64/$65, VALTYP $FF
;
; A string value is a three-byte descriptor: length, address low, high.
; Results that belong to no variable yet get one of the three temporary
; descriptors at $19-$21, used as a stack (TEMPPT = the next free one).
str_mktemp:
    pha                     ; the length
    txa
    pha                     ; the low byte of the address
    ldx TEMPPT
    cpx #TEMPST+9           ; all three taken?
    bcc sm_ok
    ldx #ERR_COMPLEX        ; ?FORMULA TOO COMPLEX
    jmp basic_error
sm_ok:
    tya
    sta $02,x               ; address, high
    pla
    sta $01,x               ; low
    pla
    sta $00,x               ; length
    stx $64                 ; $64/$65 = the descriptor, in page 0
    lda #0
    sta $65
    inx                     ; the next free one
    inx
    inx
    stx TEMPPT
    lda #$FF                ; the value is a string
    sta VALTYP
    rts

; the string whose descriptor is at $64/$65: A = length (Z set when
; empty), INDEX = its address. A temporary descriptor on top is released,
; and its text too when it is the newest string.
str_drop:                   ; (only the descriptor; INDEX set too)
    ldx #$80                ; X bit 7: keep the text
    .byte $2C               ; (BIT abs: skips the LDX)
str_free:
    ldx #0                  ; X = 0: free the text too
    jsr str_ptr             ; INDEX = the text; Y = 1
    dey
    lda ($64),y             ; the length
    pha
    lda $65                 ; only page 0 has temporary descriptors
    bne sf_done
    lda $64
    clc
    adc #3
    cmp TEMPPT              ; the last one made?
    bne sf_done
    lda $64                 ; release it
    sta TEMPPT
    txa
    bmi sf_done             ; keep the text
    lda INDEX               ; is it the lowest string in the heap?
    cmp FRETOP              ; low byte
    bne sf_done             ; no: it leaves a hole
    lda INDEX+1             ; high byte
    cmp FRETOP+1
    bne sf_done             ; no
    pla                     ; then the heap shrinks by its length
    pha                     ; (it is still needed)
    clc
    adc FRETOP              ; the bottom of the heap goes up
    sta FRETOP
    bcc sf_done             ; no carry
    inc FRETOP+1            ; high byte
sf_done:
    pla                     ; A = the length, and Z from it
    rts

; room for A bytes at the bottom of the string heap: FRESPC (and FRETOP) =
; their address; A kept. Collects once, then ?OUT OF MEMORY.
str_alloc:
    sta SALEN
    lda #0                  ; no collection yet
    sta GCDONE
sa_try:
    lda FRETOP              ; the heap grows downwards
    sec
    sbc SALEN               ; as many bytes as the string has
    tax                     ; X = low byte
    lda FRETOP+1            ; high byte
    sbc #0                  ; with the borrow
    tay                     ; Y = high byte
    bcc sa_full             ; below address 0
    cpy STREND+1            ; still above the arrays?
    bcc sa_full             ; no: too low
    bne sa_ok               ; surely above
    cpx STREND              ; the same page: low bytes
    bcc sa_full             ; too low
sa_ok:
    stx FRETOP              ; the new bottom of the heap
    sty FRETOP+1
    stx FRESPC              ; where the text goes
    sty FRESPC+1
    lda SALEN               ; A = the length
    rts
sa_full:
    lda GCDONE              ; a second time?
    bne sa_oom              ; yes: there is no room
    inc GCDONE              ; remember that it has been done
    jsr gc                  ; collect the garbage
    jmp sa_try              ; and try again
sa_oom:
    jmp out_of_mem          ; ?OUT OF MEMORY

; assign the string at $64/$65 to the variable whose descriptor is at
; FORPNT. Text in the program stays where it is, a new string just built
; is taken over; anything else (a literal typed in direct mode, another
; variable's text) is copied to the heap.
str_assign:
    jsr str_ptr             ; INDEX = the text
    lda INDEX+1             ; in the program: [TXTTAB, VARTAB)
    cmp TXTTAB+1
    bcc sa_copy0            ; below the program
    bne sa_inprog           ; surely above its start
    lda INDEX               ; the same page: low bytes
    cmp TXTTAB
    bcc sa_copy0            ; below the program
sa_inprog:
    lda INDEX               ; below its end?
    cmp VARTAB
    lda INDEX+1             ; high bytes
    sbc VARTAB+1            ; with the borrow
    bcc sa_keep             ; inside it: the text cannot move
sa_copy0:
    lda $65                 ; a temporary in the heap: take it over
    bne sa_copy
    lda INDEX
    cmp FRETOP              ; is the text in the heap?
    lda INDEX+1
    sbc FRETOP+1
    bcs sa_keep
sa_copy:
    ldy #0                  ; its length
    lda ($64),y
    jsr str_alloc           ; room for a copy
    jsr str_free            ; (after the allocation: a collection may move it)
    jsr copy_str            ; (FRESPC) = the text
    lda FRESPC              ; INDEX = the copy
    sta INDEX
    lda FRESPC+1
    sta INDEX+1
    ldy #0
    lda ($64),y             ; the length again
    jmp sa_store
sa_keep:
    jsr str_drop            ; A = the length; the text stays
; A = length, INDEX = the text: into the variable's descriptor.
sa_store:
    ldy #0                  ; the length
    sta (FORPNT),y          ; first in the descriptor
    iny
    lda INDEX               ; the text's address, low byte
    sta (FORPNT),y
    iny
    lda INDEX+1             ; high byte
    sta (FORPNT),y
    rts


; copy A bytes from (INDEX) to (FRESPC)
copy_str:
    tay                     ; from the last byte to the first
    beq cs_done             ; an empty string
cs_loop:
    dey
    lda (INDEX),y           ; the source
    sta (FRESPC),y          ; the new place
    tya                     ; was that byte 0?
    bne cs_loop
cs_done:
    rts

; left (descriptor at PTRB) + right ($64/$65): a new temporary string
str_concat:
    ldy #0
    lda (PTRB),y
    clc
    adc ($64),y             ; the two lengths added
    bcc sc_len              ; no more than 255
err_long:
    ldx #ERR_LONG
    jmp basic_error
sc_len:
    jsr str_alloc           ; room for both
    pha
    jsr str_two             ; left: A and INDEX; right: CNT and RET
    pha
    jsr copy_str            ; the left part
    pla
    ldx #FRESPC             ; FRESPC behind it
    jsr add16
    lda RET                 ; INDEX = the right text
    sta INDEX
    lda RET+1
    sta INDEX+1
    lda CNT
    jsr copy_str            ; the right part
    pla                     ; the whole string, from FRETOP
    ldx FRETOP
    ldy FRETOP+1
    jmp str_mktemp

; compare left (descriptor at PTRB) with right ($64/$65): A = $FF left
; greater, 0 equal, 1 left smaller
str_cmp:
    jsr str_two
    sta STRL                ; the length of the left one
    ldy #0
scm_loop:
    cpy STRL                ; the left one is at its end
    beq scm_lend
    cpy CNT                 ; the right one is: the left is longer
    beq scm_gt              ; so it is the greater one
    lda (INDEX),y           ; the next characters
    cmp (RET),y             ; of both
    bne scm_diff            ; they differ
    iny
    bne scm_loop            ; (always)
scm_lend:
    cpy CNT                 ; both at their end?
    beq scm_eq
scm_lt:
    lda #1                  ; 1: the left string is less
    rts
scm_diff:
    bcc scm_lt              ; C clear: the left character is smaller
scm_gt:
    lda #$FF                ; $FF: the left string is greater
    rts
scm_eq:
    lda #0                  ; 0: equal
    rts

; both operands of a string operator: the right ($64/$65) -> CNT = length,
; RET = text; then the left (descriptor at PTRB) -> A = length, INDEX
str_two:
    jsr str_free            ; right first: it is the newer temporary
    sta CNT                 ; its length
    lda INDEX               ; its text
    sta RET
    lda INDEX+1             ; high byte
    sta RET+1
    lda PTRB                ; the left descriptor
    sta $64
    lda PTRB+1              ; high byte
    sta $65
    jmp str_free            ; left
