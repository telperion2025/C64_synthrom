; Expressions. Precedence, lowest first: OR, AND, NOT, relations (< = >
; and their pairs), + -, * /, unary minus, ^. A number ends in FAC
; (VALTYP 0); a string as the address of its descriptor (length, address)
; in $64/$65 (VALTYP $FF). The left operand waits on the 6502 stack: a
; number rounded (as stock does before an operator), a string as its
; descriptor address.

frmnum:
    jsr frmevl
chknum:
    lda VALTYP
    bmi ck_tm
    rts
chkstr:
    lda VALTYP
    bpl ck_tm
    rts
ck_tm:
    jmp tm_err

; the expression starting at the current character; TXTPTR ends on the
; character after it
frmevl:
    ldx #TXTPTR
    jsr dec16
    lda #0
; A = the lowest operator precedence that may be taken
ev_prec:
    pha
    tsx
    cpx #STKMIN
    bcs ev_room
    jmp out_of_mem
ev_done:
    pla
    rts
ev_room:
    jsr ev_term
ev_loop:
    jsr CHRGOT
    ldx #0
    stx SCR2
    cmp #$B1
    bcc ev_arith
    cmp #$B4
    bcs ev_done
    ldx #4                  ; relations: precedence 4, checked before the
    stx SCR1                ; operator characters are taken
    pla
    pha
    cmp SCR1
    bcs ev_done
    jsr CHRGOT
ev_rel:                     ; > = <: bits 1 2 4 of the mask
    sec
    sbc #$B1
    tax
    lda rel_bits,x
    and SCR2
    bne ev_relsyn           ; the same one twice
    lda rel_bits,x
    ora SCR2
    sta SCR2
    jsr CHRGET
    cmp #$B1
    bcc ev_relend
    cmp #$B4
    bcc ev_rel
ev_relend:
    ldx #TXTPTR             ; the next CHRGET reads this character again
    jsr dec16
    ldx #7
    bne ev_push
ev_relsyn:
    jmp syntax_err
ev_arith:
    cmp #$AA
    bcc ev_done
    sbc #$AA
    tax                     ; 0 + 1 - 2 * 3 / 4 ^ 5 AND 6 OR
ev_op:
    lda op_prec,x
    sta SCR1
    pla
    pha
    cmp SCR1
    bcs ev_done             ; binds no tighter than what called us
ev_push:
    stx EVOP
    lda #>ev_loop+$FFFF     ; the operator (below) returns to the loop
    pha
    lda #<ev_loop+$FFFF
    pha
    lda VALTYP
    bmi ev_pushs
    jsr fp_round
    ldy #5                  ; sign, mantissa, exponent on top
ev_pushf:
    lda FACEXP,y
    pha
    dey
    bpl ev_pushf
    bmi ev_pusht            ; (always)
ev_pushs:
    lda $65
    pha
    lda $64
    pha
ev_pusht:
    lda VALTYP
    pha
    lda SCR2
    pha
    lda EVOP
    pha
    lda SCR1
    jsr ev_prec             ; the right operand
    pla
    sta SCR1                ; operator
    pla
    sta SCR2                ; relational mask
    pla
    eor VALTYP
    bmi ev_tm
    lda VALTYP
    bmi ev_str
    ldy #0
ev_popf:
    pla
    sta ARGEXP,y
    iny
    cpy #6
    bne ev_popf
    lda #0
    sta ARGOV
    lda SCR1
    asl a
    tax
    lda num_ops+1,x         ; (address - 1)
    pha
    lda num_ops,x
    pha
    rts
ev_str:
    pla
    sta PTRB
    pla
    sta PTRB+1
    lda SCR1
    beq ev_concat
    cmp #7
    bne ev_tm
    jsr str_cmp
    jmp rel_set
ev_concat:
    jmp str_concat
ev_tm:
    jmp tm_err

; numeric operators: FAC = ARG <op> FAC; RTS goes back to the operator
; loop (ev_push put its address under the operand). +, *, / and ^ are the
; float package's own routines.
op_sub:
    jmp fp_sub
op_and:
    sec
    .byte $24
op_or:
    clc
    php
    jsr facint16            ; right
    sta CNT
    sty CNT+1
    jsr fp_swap
    jsr facint16            ; left
    plp
    bcc oo_or
    and CNT
    pha
    tya
    and CNT+1
    jmp oo_done
oo_or:
    ora CNT
    pha
    tya
    ora CNT+1
oo_done:
    tay
    pla
    jmp fp_from_ay
op_rel:
    lda $6A                 ; pack ARG in place, then compare FAC with it
    asl a
    asl ARGSGN
    ror a
    sta $6A
    ldy #0
    lda #ARGEXP
    jsr fp_cmpmem
rel_set:                    ; A = $FF left > right, 0 equal, 1 left < right
    clc
    adc #1
    tax
    lda rel_bits,x
    and SCR2
    beq rs_false
    lda #$FF
rs_false:
    tay
    jsr fp_from_ay          ; -1 true, 0 false
    lda #0
    sta VALTYP
    rts

; a string expression: A = its length, INDEX = its text (released)
frmstr:
    jsr frmevl
    jsr chkstr
    jmp str_free

; a string expression as the SETNAM name
frm_nam:
    jsr frmstr
    ldx INDEX
    ldy INDEX+1
    jmp $FFBD

; --- terms -------------------------------------------------------------------
ev_term:
    jmp (IEVAL)

; IEVAL default: TXTPTR before the term
eval_def:
    ldx #0
    stx VALTYP
et_next:
    jsr CHRGET
    bcs et_nd
et_num:
    jmp fp_fin
et_nd:
    cmp #$2E
    beq et_num
    cmp #$AB                ; unary minus
    beq et_neg
    cmp #$AA                ; unary plus: ignored
    beq et_next
    cmp #$22
    beq et_strlit
    cmp #$A8
    beq et_not
    cmp #$28
    beq et_paren
    cmp #$A5                ; FN
    bne et_nfn
    jmp et_fn
et_nfn:
    cmp #$FF                ; pi (the token, or the character typed)
    beq et_pi
    cmp #$DE
    beq et_pi
    cmp #$B4
    bcc et_letter
    cmp #$CB
    bcs et_letter
    jmp et_func
et_letter:
    jsr isletter
    bcs et_var
    jmp syntax_err
et_pi:
    lda #<K_c_pi
    ldy #>K_c_pi
    jsr fp_ldfac
    jmp CHRGET
et_neg:
    lda #6
    jsr ev_prec
    jsr chknum
    jmp fp_negop
et_not:
    lda #3
    jsr ev_prec
    jsr chknum
fac_not:                    ; NOT ($AED4): FAC = NOT FAC
    jsr facint16
    eor #$FF
    pha
    tya
    eor #$FF
    jmp oo_done
et_paren:
    lda #0
    jsr ev_prec
chkcls:
    lda #$29
; the current character must be A; then the next one
synchr:
    ldy #0
    cmp (TXTPTR),y
    bne sy_syn
    jmp CHRGET
sy_syn:
    jmp syntax_err
chkcom:
    lda #$2C
    bne synchr              ; (always)
chkopn:
    lda #$28
    bne synchr              ; (always)

; "text": a temporary descriptor pointing at the text itself
et_strlit:
    ldy #0
esl_scan:
    iny
    lda (TXTPTR),y
    beq esl_end
    cmp #$22
    bne esl_scan
esl_end:
    sty SCR1
    dey
    tya
    pha
    lda TXTPTR
    clc
    adc #1
    tax
    lda TXTPTR+1
    adc #0
    tay
    pla
    jsr str_mktemp
    ldy SCR1
    jsr add_txtptr
    ldy #0
    lda (TXTPTR),y
    beq esl_done
    jmp CHRGET              ; past the closing quote
esl_done:
    rts

et_var:
    jsr parse_name
    lda RSVD
    bne et_rsvd
    jsr gv_find
    lda VALTYP
    bmi et_svar
    bit INTFLG
    bmi et_ivar
    lda VARPNT
    ldy VARPNT+1
    jmp fp_ldfac
et_ivar:
    ldy #0
    lda (VARPNT),y
    pha
    iny
    lda (VARPNT),y
    jmp oo_done
et_svar:
    lda VARPNT
    sta $64
    lda VARPNT+1
    sta $65
    rts
et_rsvd:
    cmp #2
    bne et_tist
    jmp ti_term             ; TI$
et_tist:
    cmp #1
    bne et_st
    jsr $FFDE               ; TI: the jiffy clock (A low, X middle, Y high)
    sta $64
    stx $63
    sty $62
    jmp fac_norm
et_st:
    lda $90                 ; ST: the I/O status
; FAC = A, unsigned byte
fac_byte:
    ldy #0
    sty $62
    sty $63
; FAC = $62 $63 (high, middle) and A (low), unsigned 24-bit
fac_low:
    sta $64
fac_norm:
    lda #0
    sta $65
    sta FACSGN
    sta FACOV
    sta VALTYP
    lda #$98
    sta FACEXP
    jmp fp_norm

; --- functions ($B4-$CA): token ( argument ) ---------------------------------
et_func:
    pha
    jsr CHRGET
    jsr chkopn
    jsr frmevl
    pla
    pha
    cmp #$C8                ; LEFT$ RIGHT$ MID$ read the rest themselves
    bcs ef_more
    jsr chkcls
ef_more:
    pla
    sec
    sbc #$B4
    tay                     ; the argument's type: a string for LEN, VAL,
    lda VALTYP              ; ASC, LEFT$, RIGHT$, MID$; FRE and POS take
    cpy #4                  ; either; a number for the others
    beq ef_go
    cpy #5
    beq ef_go
    cpy #15
    beq ef_str
    cpy #17
    bcc ef_num
    cpy #19
    beq ef_num
ef_str:
    eor #$FF
ef_num:
    tax
    bpl ef_go
    jmp tm_err
ef_go:
    tya
    asl a
    tax
    lda fn_tab+1,x          ; (address - 1)
    pha
    lda fn_tab,x
    pha
    rts

; CHR$(n)
fn_chr:
    jsr conint
; a new one-character string holding A
chr_str:
    pha
    lda #1
    jsr str_alloc
    pla
    ldy #0
    sta (FRESPC),y
    lda #1
; the temporary for the A bytes just allocated at FRESPC
str_made:
    ldx FRESPC
    ldy FRESPC+1
    jmp str_mktemp

fn_fre:
    lda VALTYP              ; FRE(x): free bytes after a collection, as a
    bpl ff_num              ; signed 16-bit number (stock's quirk)
    jsr str_free
ff_num:
    lda #0
    sta VALTYP
    jsr gc
    lda FRETOP
    sec
    sbc STREND
    tay
    lda FRETOP+1
    sbc STREND+1
    jmp fp_from_ay
fn_len:
    jsr str_free
    jmp fac_byte

; --- numbers to integers ----------------------------------------------------
; FAC -> A (high) / Y (low), signed, rounded down; ?ILLEGAL QUANTITY
; outside -32768..32767 (the ADRAY1 routine)
facint16:
    lda FACEXP
    cmp #$91
    bcs fi_illq
    jsr fp_qint
    lda $64
    asl a
    lda #0
    adc #$FF
    eor #$FF                ; the sign extension of $64
    cmp $62
    bne fi_illq
    cmp $63
    bne fi_illq
    clc                     ; (C clear, as stock)
    lda $64
    ldy $65
    rts
fi_illq:
    jmp illq_err

; address 0-65535 -> LINNUM and A (high) / Y (low) (GETADR, $B7F7)
getadr:
    jsr frmnum
facadr:
    lda FACSGN
    bmi fa_illq
    lda FACEXP
    cmp #$91
    bcs fa_illq
    jsr fp_qint             ; ($B801: without the checks)
    lda $64                 ; ($B804)
    sta LINNUM+1
    clc                     ; (C clear and the flags from Y, as stock)
    ldy $65
    sty LINNUM
    rts
fa_illq:
    jmp illq_err

; byte 0-255 -> X (and A)
com_byte:                   ; ",byte" -> X
    jsr chkcom
getbyt:
    jsr frmnum
conint:
    jsr facint16
    cmp #0
    bne fi_illq
    tya
    tax
    rts

illq_err:
    ldx #ERR_ILLQ
    jmp basic_error

; --- variables -----------------------------------------------------------------
isletter:
    cmp #$5B
    bcs il_no
    cmp #$41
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
    jsr isletter
    bcs pn_ok
    jmp syntax_err
pn_ok:
    sta VARNAM
    ldx #0
    stx VALTYP
    stx INTFLG
    stx RSVD
    stx VARNAM+1
    jsr CHRGET
    bcc pn_2nd
    jsr isletter
    bcc pn_sfx
pn_2nd:
    sta VARNAM+1
pn_skip:
    jsr CHRGET
    bcc pn_skip
    jsr isletter
    bcs pn_skip
pn_sfx:
    cmp #$25                ; %
    bne pn_str
    lda #$80
    sta INTFLG
    ora VARNAM
    sta VARNAM
    bne pn_hi               ; (always)
pn_str:
    cmp #$24                ; $
    bne pn_rsvd
    lda #$FF
    sta VALTYP
pn_hi:
    lda VARNAM+1
    ora #$80
    sta VARNAM+1
    jsr CHRGET
pn_rsvd:
    ldx #2
pr_cmp:
    lda rsvd_names,x
    cmp VARNAM
    bne pr_nx
    lda rsvd_names+3,x
    cmp VARNAM+1
    beq pr_hit
pr_nx:
    dex
    bpl pr_cmp
    rts
pr_hit:
    inx
    stx RSVD
    rts

; the variable at TXTPTR, made if new -> FORPNT (and VARPNT)
gv_forpnt:
    jsr parse_name
    jsr gv_create
    lda VARPNT
    sta FORPNT
    lda VARPNT+1
    sta FORPNT+1
    rts

; after parse_name: VARPNT = an array element when "(" follows, else the
; simple variable (gv_find: a zero constant when it does not exist)
gv_create:
    sec
    .byte $24
gv_find:
    clc
    php
    jsr CHRGOT
    cmp #$28
    bne vf_start
    plp
    jmp ary_get

; VARPNT = the value of the variable VARNAM. var_find: a zero constant when
; it does not exist; var_create: makes it (7 bytes: name, 5 value bytes),
; moving the arrays up.
var_find:
    clc
    .byte $24
var_create:
    sec
    php
vf_start:
    lda VARTAB
    ldx VARTAB+1
vf_loop:
    sta PTRA
    stx PTRA+1
    cpx ARYTAB+1
    bne vf_cmp
    cmp ARYTAB
    beq vf_none
vf_cmp:
    ldy #0
    lda (PTRA),y
    cmp VARNAM
    bne vf_next
    iny
    lda (PTRA),y
    cmp VARNAM+1
    beq vf_found
vf_next:
    ldx PTRA+1
    lda PTRA
    clc
    adc #7
    bcc vf_loop
    inx
    bne vf_loop
vf_none:
    plp
    bcs vf_new
    lda #<zero5
    sta VARPNT
    lda #>zero5
    sta VARPNT+1
    clc                     ; C clear: not found
    rts
vf_found:
    plp
vf_set:
    lda PTRA
    clc
    adc #2
    sta VARPNT
    lda PTRA+1
    adc #0
    sta VARPNT+1
    sec
    rts
vf_new:
    lda STREND              ; room below the strings for 7 more bytes
    clc
    adc #7
    sta INDEX2
    lda STREND+1
    adc #0
    sta INDEX2+1
    jsr room_check
    lda STREND              ; the arrays move up over the new variable
    sta PTRB
    lda STREND+1
    sta PTRB+1
    jsr move_up
    lda INDEX2
    sta STREND
    lda INDEX2+1
    sta STREND+1
    lda #7
    ldx #ARYTAB
    jsr add16
    jsr put_name
    lda #0
vf_zero:
    iny
    sta (PTRA),y
    cpy #6
    bne vf_zero
    jmp vf_set

; the name VARNAM at (PTRA); Y = 1
put_name:
    ldy #0
    lda VARNAM
    sta (PTRA),y
    iny
    lda VARNAM+1
    sta (PTRA),y
    rts

; INDEX2 (a new end of variables) must stay at or below FRETOP; collect
; the strings once if it does not
room_ay:                    ; ($A408) the same for A (low) / Y (high)
    sta INDEX2
    sty INDEX2+1
room_check:
    jsr rc_test
    bcs rc_ok
    jsr gc
    jsr rc_test
    bcs rc_ok
    jmp out_of_mem
rc_test:                    ; C set: it fits
    lda FRETOP
    cmp INDEX2
    lda FRETOP+1
    sbc INDEX2+1
rc_ok:
    rts

; --- strings --------------------------------------------------------------------
; temporary descriptor for A bytes at X (low) / Y (high); its address in
; $64/$65, VALTYP $FF
str_mktemp:
    pha
    txa
    pha
    ldx TEMPPT
    cpx #TEMPST+9
    bcc sm_ok
    ldx #ERR_COMPLEX
    jmp basic_error
sm_ok:
    tya
    sta $02,x
    pla
    sta $01,x
    pla
    sta $00,x
    stx $64
    lda #0
    sta $65
    inx
    inx
    inx
    stx TEMPPT
    lda #$FF
    sta VALTYP
    rts

; the string whose descriptor is at $64/$65: A = length (Z set when
; empty), INDEX = its address. A temporary descriptor on top is released,
; and its text too when it is the newest string.
str_drop:                   ; (only the descriptor; INDEX set too)
    ldx #$80
    .byte $2C               ; (BIT abs: skips the LDX)
str_free:
    ldx #0
    ldy #2
    lda ($64),y
    sta INDEX+1
    dey
    lda ($64),y
    sta INDEX
    dey
    lda ($64),y
    pha
    lda $65
    bne sf_done
    lda $64
    clc
    adc #3
    cmp TEMPPT
    bne sf_done
    lda $64
    sta TEMPPT
    txa
    bmi sf_done
    lda INDEX
    cmp FRETOP
    bne sf_done
    lda INDEX+1
    cmp FRETOP+1
    bne sf_done
    pla
    pha
    clc
    adc FRETOP
    sta FRETOP
    bcc sf_done
    inc FRETOP+1
sf_done:
    pla
    rts

; room for A bytes at the bottom of the string heap: FRESPC (and FRETOP) =
; their address; A kept. Collects once, then ?OUT OF MEMORY.
str_alloc:
    sta SALEN
    lda #0
    sta GCDONE
sa_try:
    lda FRETOP
    sec
    sbc SALEN
    tax
    lda FRETOP+1
    sbc #0
    tay
    bcc sa_full
    cpy STREND+1
    bcc sa_full
    bne sa_ok
    cpx STREND
    bcc sa_full
sa_ok:
    stx FRETOP
    sty FRETOP+1
    stx FRESPC
    sty FRESPC+1
    lda SALEN
    rts
sa_full:
    lda GCDONE
    bne sa_oom
    inc GCDONE
    jsr gc
    jmp sa_try
sa_oom:
    jmp out_of_mem

; assign the string at $64/$65 to the variable whose descriptor is at
; FORPNT. Text in the program stays where it is, a new string just built
; is taken over; anything else (a literal typed in direct mode, another
; variable's text) is copied to the heap.
str_assign:
    ldy #2
    lda ($64),y
    sta INDEX+1
    dey
    lda ($64),y
    sta INDEX
    lda INDEX+1             ; in the program: [TXTTAB, VARTAB)
    cmp TXTTAB+1
    bcc sa_copy0
    bne sa_inprog
    lda INDEX
    cmp TXTTAB
    bcc sa_copy0
sa_inprog:
    lda INDEX
    cmp VARTAB
    lda INDEX+1
    sbc VARTAB+1
    bcc sa_keep
sa_copy0:
    lda $65                 ; a temporary in the heap: take it over
    bne sa_copy
    lda INDEX
    cmp FRETOP
    lda INDEX+1
    sbc FRETOP+1
    bcs sa_keep
sa_copy:
    ldy #0
    lda ($64),y
    jsr str_alloc
    jsr str_free            ; (after the allocation: a collection may move it)
    jsr copy_str
    lda FRESPC
    sta INDEX
    lda FRESPC+1
    sta INDEX+1
    ldy #0
    lda ($64),y
    jmp sa_store
sa_keep:
    jsr str_drop
sa_store:
    ldy #0
    sta (FORPNT),y
    iny
    lda INDEX
    sta (FORPNT),y
    iny
    lda INDEX+1
    sta (FORPNT),y
    rts


; copy A bytes from (INDEX) to (FRESPC)
copy_str:
    tay
    beq cs_done
cs_loop:
    dey
    lda (INDEX),y
    sta (FRESPC),y
    tya
    bne cs_loop
cs_done:
    rts

; left (descriptor at PTRB) + right ($64/$65): a new temporary string
str_concat:
    ldy #0
    lda (PTRB),y
    clc
    adc ($64),y
    bcc sc_len
    ldx #ERR_LONG
    jmp basic_error
sc_len:
    jsr str_alloc
    pha
    jsr str_two
    pha
    jsr copy_str
    pla
    clc
    adc FRESPC
    sta FRESPC
    bcc sc_r
    inc FRESPC+1
sc_r:
    lda RET
    sta INDEX
    lda RET+1
    sta INDEX+1
    lda CNT
    jsr copy_str
    pla                     ; the whole string, from FRETOP
    ldx FRETOP
    ldy FRETOP+1
    jmp str_mktemp

; compare left (descriptor at PTRB) with right ($64/$65): A = $FF left
; greater, 0 equal, 1 left smaller
str_cmp:
    jsr str_two
    sta STRL
    ldy #0
scm_loop:
    cpy STRL
    beq scm_lend
    cpy CNT
    beq scm_gt
    lda (INDEX),y
    cmp (RET),y
    bne scm_diff
    iny
    bne scm_loop
scm_lend:
    cpy CNT
    beq scm_eq
scm_lt:
    lda #1
    rts
scm_diff:
    bcc scm_lt
scm_gt:
    lda #$FF
    rts
scm_eq:
    lda #0
    rts

; both operands of a string operator: the right ($64/$65) -> CNT = length,
; RET = text; then the left (descriptor at PTRB) -> A = length, INDEX
str_two:
    jsr str_free            ; right first: it is the newer temporary
    sta CNT
    lda INDEX
    sta RET
    lda INDEX+1
    sta RET+1
    lda PTRB
    sta $64
    lda PTRB+1
    sta $65
    jmp str_free            ; left
