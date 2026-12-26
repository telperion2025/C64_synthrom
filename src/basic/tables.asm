; Dispatch tables: statement and function handlers, operators. (The keyword
; list and the messages are in texts.asm.)

; statement handlers, tokens $80-$A2; this table and the next two hold each
; address - 1 (+$FFFF), for an RTS to enter it
stmt_tab:
    .word do_end+$FFFF, do_for+$FFFF, do_next+$FFFF, do_data+$FFFF
    .word do_inputf+$FFFF, do_input+$FFFF, do_dim+$FFFF, do_read+$FFFF
    .word do_let+$FFFF, do_goto+$FFFF, do_run+$FFFF, do_if+$FFFF
    .word do_restore+$FFFF, do_gosub+$FFFF, do_return+$FFFF, do_rem+$FFFF
    .word do_stop+$FFFF, do_on+$FFFF, do_wait+$FFFF, do_load+$FFFF
    .word do_save+$FFFF, do_verify+$FFFF, do_def+$FFFF, do_poke+$FFFF
    .word do_printf+$FFFF, do_print+$FFFF, do_cont+$FFFF, do_list+$FFFF
    .word do_clr+$FFFF, do_cmd+$FFFF, do_sys+$FFFF, bas_open+$FFFF
    .word bas_close+$FFFF, do_get+$FFFF, do_new+$FFFF

; functions, tokens $B4-$CA
fn_tab:
    .word fn_sgn+$FFFF, fp_int+$FFFF, fn_abs+$FFFF, USRJMP+$FFFF
    .word fn_fre+$FFFF, fn_pos+$FFFF, K_fn_sqr+$FFFF, K_fn_rnd+$FFFF
    .word K_fn_log+$FFFF, K_fn_exp+$FFFF, K_fn_cos+$FFFF, K_fn_sin+$FFFF
    .word K_fn_tan+$FFFF, K_fn_atn+$FFFF, fn_peek+$FFFF, fn_len+$FFFF
    .word fn_str+$FFFF, fn_val+$FFFF, fn_asc+$FFFF, fn_chr+$FFFF
    .word fn_left+$FFFF, fn_right+$FFFF, fn_mid+$FFFF

; binary operators: + - * / ^ AND OR, relation
num_ops:
    .word fp_add+$FFFF, op_sub+$FFFF, fp_mul+$FFFF, fp_div+$FFFF
    .word K_m_pow+$FFFF, op_and+$FFFF, op_or+$FFFF, op_rel+$FFFF
op_prec:
    .byte 5,5,6,6,8,2,1,4
rel_bits:
    .byte 1,2,4
; TI, TI$, ST: first name bytes, then second
rsvd_names:
    .byte $54,$54,$53,$49,$C9,$54
vec_init:
    .word $E38B, $A483, $A57C, $A71A, $A7E4, $AE86  ; (pinned: programs that
                            ; save page 3 with their code bring these back)
adray_init:
    .word $B1AA, $B391
zero5:
    .byte 0,0,0,0,0

