; Entry points that compiled BASIC calls at the stock ROM's addresses (the
; M0 corpus survey found them in MOSpeed-compiled programs, whose public
; domain runtime names each one). Each is a JMP pinned at the documented
; address; the assembler keeps the surrounding code flowing past it. The
; contracts (registers in and out) were checked against the stock ROM as
; a black box (tools/entry_vs_stock.py).
.pin $A9E7, tl_ok           ; TI$ = the six digits at (INDEX)
.pin $AB25, e_prstr         ; print X characters from (INDEX)
.pin $AB3B, out_spc         ; cursor right (a space to a file)
.pin $AF7E, e_gettime       ; FAC = the integer COPYTIME left
.pin $AF87, e_copyt         ; Y X A (high .. low) into FAC's mantissa
.pin $AFE9, op_and          ; FAC = ARG AND FAC
.pin $B113, isletter        ; C set if A is a letter; A kept
.pin $B1AA, facint16        ; FAC -> A (high) / Y (low), signed
.pin $B391, e_givayf        ; FAC = A (high) / Y (low), signed
.pin $B395, fp_from_ay      ; the same, VALTYP left as it is
.pin $B3A2, e_sngflt        ; FAC = Y
.pin $B7F7, facadr          ; FAC -> LINNUM and A (high) / Y (low), 0-65535
.pin $B867, fp_addmem       ; FAC = (A/Y) + FAC
.pin $BA8C, fp_ldarg        ; ARG = (A/Y)
.pin $BBA2, fp_ldfac        ; FAC = (A/Y)
.pin $BBD4, fp_stfac        ; (X/Y) = FAC, rounded
.pin $BBD7, fp_stfac
.pin $BBFC, fp_argfac       ; FAC = ARG
.pin $BC1B, fp_round        ; fold the rounding byte into FAC
.pin $BC2B, fp_sign         ; A = FAC's sign: 0, 1 or $FF
.pin $BC5B, fp_cmpmem        ; compare FAC with (A/Y)
.pin $BC9B, fp_qint         ; FAC -> 32-bit integer in $62-$65
.pin $BCCC, fp_int          ; FAC = INT(FAC)
.pin $A437, basic_error     ; error X (the stock numbers)
.pin $AF08, syntax_err      ; ?SYNTAX ERROR
.pin $B248, illq_err        ; ?ILLEGAL QUANTITY ERROR
.pin $AFE6, op_or           ; FAC = ARG OR FAC
; $BB0F: FAC = (A/Y) / FAC; $BB12 with the operand loaded, Z = FAC is zero
.org $BB0F
fp_divmem:
    jsr fp_ldarg
    beq fd_zero
    jmp fp_div              ; $BB14: FAC = ARG / FAC
fd_zero:
    ldx #ERR_DIV0
    jmp basic_error
.pin $BC58, fn_abs          ; FAC = ABS(FAC)
.pin $AD8A, frmnum          ; a numeric expression
.pin $AEFD, chkcom          ; the comma, or ?SYNTAX ERROR
.pin $B79E, getbyt          ; a byte -> X
.pin $B7A1, conint          ; FAC -> X, a byte
.org $B7EB                  ; an address -> LINNUM, a comma, a byte -> X
    jsr getadr
    jmp com_byte
.pin $B827, poke_x          ; X into (LINNUM)
.pin $BC49, fp_int16        ; FAC = the signed integer in $62/$63, exponent X
.pin $B7F1, com_byte        ; a comma, then a byte -> X
.pin $BC0F, fp_facarg       ; ARG = FAC, not rounded
.pin $BBD0, fac_forpnt      ; (FORPNT) = FAC
; $BA2B: from fp_mulmem with the operand loaded and Z = FAC is zero
.org $BA2B
    bne $BA30
    rts
.pin $BA30, fp_mul          ; FAC = ARG * FAC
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
