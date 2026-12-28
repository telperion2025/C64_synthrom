; Entry points that compiled BASIC calls at the stock ROM's addresses (the
; M0 corpus survey found them in MOSpeed-compiled programs, whose public
; domain runtime names each one). Each is a JMP pinned at the documented
; address; the assembler keeps the surrounding code flowing past it. The
; contracts (registers in and out) were checked against the stock ROM as
; a black box (tools/entry_vs_stock.py).
.pin $AB25, e_prstr         ; print X characters from (INDEX)
.pin $AB3B, out_spc         ; cursor right (a space to a file)
.org $AF7B                  ; FAC = TI; $AF7E: FAC = the integer COPYTIME left
et_ti:
    jsr e_ti2fac            ; the clock into $62-$65
.pin $AF7E, e_gettime
.pin $AF87, e_copyt         ; Y X A (high .. low) into FAC's mantissa
.pin $AFE9, op_and          ; FAC = ARG AND FAC
.pin $B113, isletter        ; C set if A is a letter; A kept
.pin $B1AA, facint16        ; FAC -> A (high) / Y (low), signed
.pin $B391, e_givayf        ; FAC = A (high) / Y (low), signed
.pin $B395, fp_from_ay      ; the same, VALTYP left as it is
.pin $B3A2, e_sngflt        ; FAC = Y
.pin $B867, fp_addmem       ; FAC = (A/Y) + FAC
.pin $BA8C, fp_ldarg        ; ARG = (A/Y)
.pin $BBA2, fp_ldfac        ; FAC = (A/Y)
.pin $BBD4, fp_stfac        ; (X/Y) = FAC, rounded
.pin $BBD7, fp_stfac
.pin $BBFC, fp_argfac       ; FAC = ARG
.pin $BC2B, fp_sign         ; A = FAC's sign: 0, 1 or $FF
.pin $BC5B, fp_cmpmem        ; compare FAC with (A/Y)
.pin $BC9B, fp_qint         ; FAC -> 32-bit integer in $62-$65
.pin $BCCC, fp_int          ; FAC = INT(FAC)
.pin $BCF3, fp_fin          ; FAC = the number at TXTPTR (flags as from CHRGET)
.pin $A437, basic_error     ; error X (the stock numbers)
.pin $AF08, syntax_err      ; ?SYNTAX ERROR
.pin $B248, illq_err        ; ?ILLEGAL QUANTITY ERROR
.pin $AFE6, op_or           ; FAC = ARG OR FAC
; fold the rounding byte into FAC; $BC1D with A = FACEXP and Z from it (one
; BASIC compiler's runtime)
.org $BC1B
    lda FACEXP              ; the exponent, as fp_round starts
.pin $BC1D, fr_loaded
; $BB0F: FAC = (A/Y) / FAC; $BB12 with the operand loaded, Z = FAC is zero
.org $BB0F
fp_divmem:
    jsr fp_ldarg
    beq fd_zero             ; (Z from FACEXP)
    jmp fp_div              ; $BB14: FAC = ARG / FAC
    jmp fp_div              ; $BB17
fd_zero:
    ldx #ERR_DIV0           ; ?DIVISION BY ZERO
    jmp basic_error
.pin $BC58, fn_abs          ; FAC = ABS(FAC)
.pin $AD8A, frmnum          ; a numeric expression
.pin $AEF7, chkcls          ; the ), or ?SYNTAX ERROR
.pin $AEFA, chkopn          ; the (
.pin $AEFD, chkcom          ; the comma
.pin $B79E, getbyt          ; a byte -> X
.pin $B7A1, conint          ; FAC -> X, a byte
; Programs that add to CHRGET find out who called it from the return address:
; the statement loop ($A7E6) or the evaluator ($AE8C). So the first CHRGET of
; both stays in place.
.org $A7E4                  ; IGONE default: fetch the statement and run it
gone_def:
    jsr CHRGET              ; the first character
gone_go:                    ; ($A7E7: A = the character, flags as from CHRGET)
    jsr exec_stmt           ; run it
    jmp newstt              ; and the next one
.org $A940                  ; (extensions in CHRGET look for this return
if_then:                    ; address: a statement after THEN)
    jsr CHRGOT              ; the character after THEN
    bcs if_stmt             ; C clear: a digit, a line number
    jmp do_goto             ; THEN <line>
if_stmt:
    jmp exec_stmt
.org $AE86                  ; IEVAL default: TXTPTR before the term
eval_def:
    ldx #0                  ; the result is a number until it turns out
    stx VALTYP              ; to be a string
    jsr CHRGET              ; the first character of the term
    jmp et_have
; the array code's multiplication for programs: X (low) / Y (high) = AM2 * FPTMP
.org $B357
    lda FPTMP               ; one factor
    sta ARES                ; low byte
    lda FPTMP+1             ; high byte
    sta ARES+1              ; ARES times $71/$72
    jsr K_ar_mul            ; a 16-bit product
    ldx ARES                ; X = low byte
    ldy ARES+1              ; Y = high byte
    rts
.org $B7EB                  ; an address -> LINNUM, a comma, a byte -> X
    jmp adr_byte
; ($B7F4) a byte -> X, then ($B7F7) FAC -> LINNUM and A (high) / Y (low),
; 0-65535
.org $B7F4
    jmp getbyt
.org $B7F7
facadr:
    lda FACSGN
    bmi fa_illq             ; negative
    lda FACEXP
    cmp #$91                ; 65536 or more
    bcs fa_illq
    jsr fp_qint             ; ($B801: without the checks)
    lda $64                 ; ($B804)
    sta LINNUM+1
    clc                     ; (C clear and the flags from Y, as stock)
    ldy $65                 ; low byte
    sty LINNUM
    rts
fa_illq:
    jmp illq_err
; an address 0-65535 -> LINNUM and A (high) / Y (low)
getadr:
    jsr frmnum
    jmp facadr
; an address -> LINNUM, a comma, a byte -> X (LINNUM survives the byte's
; expression)
adr_byte:
    jsr getadr
    lda LINNUM              ; the address waits on the stack
    pha
    lda LINNUM+1
    pha
    jsr com_byte            ; "," and X = the byte
    pla                     ; the address: high byte
    sta LINNUM+1
    pla                     ; low byte
    sta LINNUM
    rts
; POKE address, value
.org $B824
do_poke:
    jsr adr_byte            ; LINNUM = the address, X = the value
poke_x:                     ; ($B827: X into (LINNUM); $B828: A)
    txa
    ldy #0
    sta (LINNUM),y          ; store it
    rts
.pin $BC49, fp_int16        ; FAC = the signed integer in $62/$63, exponent X
.pin $B7F1, com_byte        ; a comma, then a byte -> X
.pin $BC0F, fp_facarg       ; ARG = FAC, not rounded
.pin $BBD0, fac_forpnt      ; (FORPNT) = FAC
; $BA2B: from fp_mulmem with the operand loaded and Z = FAC is zero
.org $BA2B
    bne ba30                ; Z clear: something to multiply
    rts
    nop
    nop
ba30:                       ; FAC = ARG * FAC
    jmp fp_mul
    lda #$80                ; $BA33: ARG counts as 1/2 to 1, so that FAC's
    sta ARGEXP              ; exponent stays the result's
    bne ba30                ; (always)
.pin $AAA0, do_print        ; PRINT (flags as from CHRGET)
; The rest of MOSpeed's entries: the math functions and the arithmetic
; around them, VAL, INPUT, ?EXTRA IGNORED and TI$
.pin $AED4, fac_not         ; FAC = NOT FAC
.pin $B850, fp_submem       ; FAC = (A/Y) - FAC
.pin $B853, fp_sub          ; FAC = ARG - FAC
.pin $B86A, fp_add          ; FAC = ARG + FAC
.pin $BA28, fp_mulmem       ; FAC = (A/Y) * FAC
.pin $BC0C, fp_movaf        ; ARG = FAC, rounded
.pin $BC39, fn_sgn        ; FAC = SGN(FAC)
.pin $B9EA, K_fn_log        ; FAC = LOG(FAC)
.pin $BF71, K_fn_sqr        ; FAC = SQR(FAC)
.pin $BF7B, K_m_pow         ; FAC = ARG ^ FAC
.pin $BFED, K_fn_exp        ; FAC = EXP(FAC)
.pin $B7B5, K_fn_vals       ; FAC = VAL of A characters at (INDEX)
.pin $A560, read_line       ; INLIN: a line into BUF ($0200), ending in 0
.pin $ACF4, e_extra         ; print ?EXTRA IGNORED
.pin $AF84, e_ti2fac        ; the jiffy clock into FAC's mantissa
.pin $BE68, e_getti         ; GETTI: TI$ digits of the clock in FAC at $00FF
.pin $A644, new_go          ; NEW, past the test for more text
.pin $A408, room_ay      ; is there room up to A (low) / Y (high)?
.pin $A613, e_fndlin        ; the line LINNUM
.pin $A8A6, goto_line       ; GOTO the line LINNUM
; shift the four bytes from X + 1 right by -A places (more than 7, zeros in)
.org $B999
rshift:
    lsr $01,x               ; the highest byte first: a 0 comes in
    ror $02,x               ; its last bit goes on
    ror $03,x               ; into the next byte
    ror $04,x
    clc                     ; no carry into the count
    adc #1                  ; one place done
    bne rshift
    rts
.pin $A8E3, gl_undef        ; ?UNDEF'D STATEMENT ERROR
.pin $AAA4, pr_item         ; PRINT: the item that starts with A
.pin $B849, fp_addhalf      ; FAC = FAC + 1/2
.pin $BAE2, fp_mul10        ; FAC = FAC * 10
.pin $BAFE, fp_div10        ; FAC = FAC / 10
.pin $BC23, fr_inc          ; FAC's mantissa + 1, for rounding
; Places single games jump into the middle of something at, where all they
; see is that it returns (with zeros in A, X and Y)
.pin $ABA4, b_rts
.pin $AEA0, sy_get
.pin $B5DE, b_zero
.pin $BD41, b_zero
b_zero:
    lda #0                  ; A = 0
    tax                     ; X = 0
    tay                     ; Y = 0
b_rts:
    rts
