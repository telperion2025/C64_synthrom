; Tables and texts: statement and function dispatch, operators, the
; keyword list (token, spelling, 0), messages.

; statement handlers, tokens $80-$A2 (fn_none: still to come)
stmt_tab:
    .word do_end, do_for, do_next, do_data
    .word fn_none, do_input, fn_none, fn_none
    .word do_let, do_goto, do_run, do_if
    .word fn_none, do_gosub, do_return, do_rem
    .word do_stop, fn_none, do_wait, do_load
    .word do_save, do_verify, fn_none, do_poke
    .word fn_none, do_print, do_cont, do_list
    .word do_clr, fn_none, do_sys, fn_none
    .word fn_none, fn_none, do_new

; functions, tokens $B4-$CA
fn_tab:
    .word fn_sgn, fn_int, fn_abs, fn_usr
    .word fn_fre, fn_pos, fn_none, fn_none
    .word fn_none, fn_none, fn_none, fn_none
    .word fn_none, fn_none, fn_peek, fn_len
    .word fn_none, fn_none, fn_none, fn_none
    .word fn_none, fn_none, fn_none

; binary operators: + - * / ^ AND OR, relation
num_ops:
    .word op_add, op_sub, op_mul, op_div
    .word op_pow, op_and, op_or, op_rel
op_prec:
    .byte 5,5,6,6,8,2,1,4
rel_bits:
    .byte 1,2,4
; TI, TI$, ST: first name bytes, then second
rsvd_names:
    .byte $54,$54,$53,$49,$C9,$54
vec_init:
    .word err_def, main_def, crunch_def, qplop_def, gone_def, eval_def
adray_init:
    .word facint16, fp_from_ay
zero5:
    .byte 0,0,0,0,0

