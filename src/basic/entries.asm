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
.pin $BA30, fp_mul          ; FAC = ARG * FAC
.pin $BB0F, fp_divmem       ; FAC = (A/Y) / FAC
.pin $BB14, fp_div          ; FAC = ARG / FAC
.pin $BC58, fn_abs          ; FAC = ABS(FAC)
