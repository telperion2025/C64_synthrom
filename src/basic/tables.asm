; Dispatch tables: statement and function handlers, operators. (The keyword
; list and the messages are in texts.asm.)

; statement handlers, tokens $80-$A2; this table and the next two hold each
; address - 1 (+$FFFF), for an RTS to enter it
stmt_tab:
    .word do_end+$FFFF, do_for+$FFFF, do_next+$FFFF, do_data+$FFFF ; $80 END, FOR, NEXT, DATA
    .word do_inputf+$FFFF, do_input+$FFFF, do_dim+$FFFF, do_read+$FFFF ; $84 INPUT#, INPUT, DIM, READ
    .word do_let+$FFFF, do_goto+$FFFF, do_run+$FFFF, do_if+$FFFF ; $88 LET, GOTO, RUN, IF
    .word do_restore+$FFFF, do_gosub+$FFFF, do_return+$FFFF, do_rem+$FFFF ; $8C RESTORE, GOSUB, RETURN, REM
    .word do_stop+$FFFF, do_on+$FFFF, do_wait+$FFFF, do_load+$FFFF ; $90 STOP, ON, WAIT, LOAD
    .word do_save+$FFFF, do_verify+$FFFF, do_def+$FFFF, do_poke+$FFFF ; $94 SAVE, VERIFY, DEF, POKE
    .word do_printf+$FFFF, do_print+$FFFF, do_cont+$FFFF, do_list+$FFFF ; $98 PRINT#, PRINT, CONT, LIST
    .word do_clr+$FFFF, do_cmd+$FFFF, do_sys+$FFFF, bas_open+$FFFF ; $9C CLR, CMD, SYS, OPEN
    .word bas_close+$FFFF, do_get+$FFFF, do_new+$FFFF ; $A0 CLOSE, GET, NEW

; functions, tokens $B4-$CA
; (K_ names are in the KERNAL image; USR goes through the JMP in RAM)
fn_tab:
    .word fn_sgn+$FFFF, fp_int+$FFFF, fn_abs+$FFFF, USRJMP+$FFFF ; $B4 SGN, INT, ABS, USR
    .word fn_fre+$FFFF, fn_pos+$FFFF, K_fn_sqr+$FFFF, K_fn_rnd+$FFFF ; $B8 FRE, POS, SQR, RND
    .word K_fn_log+$FFFF, K_fn_exp+$FFFF, K_fn_cos+$FFFF, K_fn_sin+$FFFF ; $BC LOG, EXP, COS, SIN
    .word K_fn_tan+$FFFF, K_fn_atn+$FFFF, fn_peek+$FFFF, fn_len+$FFFF ; $C0 TAN, ATN, PEEK, LEN
    .word fn_str+$FFFF, fn_val+$FFFF, fn_asc+$FFFF, fn_chr+$FFFF ; $C4 STR$, VAL, ASC, CHR$
    .word fn_left+$FFFF, fn_right+$FFFF, fn_mid+$FFFF ; $C8 LEFT$, RIGHT$, MID$

; binary operators: + - * / ^ AND OR, relation
num_ops:
    .word fp_add+$FFFF, op_sub+$FFFF, fp_mul+$FFFF, fp_div+$FFFF ; + - * /
    .word K_m_pow+$FFFF, op_and+$FFFF, op_or+$FFFF, op_rel+$FFFF ; ^ AND OR, and all relations
; The precedence of each; a higher number binds tighter. (NOT is 3 and the
; unary minus 6, in eval.asm.)
op_prec:
    .byte 5,5,6,6,8,2,1,4   ; + - * / ^ AND OR relation
; One bit for each of the tokens > = <
rel_bits:
    .byte 1,2,4             ; > = <
; TI, TI$, ST: first name bytes, then second
rsvd_names:
    .byte $54,$54,$53,$49,$C9,$54 ; T T S, I I+$80 T
; The value of a variable that does not exist.
zero5:
    .byte 0,0,0,0,0         ; 0, or the empty string

