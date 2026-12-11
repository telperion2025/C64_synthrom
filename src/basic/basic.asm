; Clean-room BASIC (M2 increment): banner, READY., line input, tokenizer,
; program store, LIST. Own dialect; token-compatible with BASIC V2.

LNLO   = $14
LNHI   = $15
LEN    = $02
OUTIDX = $03
; Program offset of the current line. It was $FB/$FC, the same bytes
; off_to_abs writes the absolute pointer to, so the offset was added twice.
PTRL   = $3D
PTRH   = $3E
KLPTRL = $08
KLPTRH = $09
; Crunched-line / execution buffer. It used to be $0300, which overwrote the
; documented BASIC and KERNAL vectors at $0300-$0333 (a 21-byte line reached
; the IRQ vector at $0314). Page 1 below the stack is interpreter-private.
TOKBUF = $0100
RETLO  = $26        ; push_res/pop_res keep the caller's return address here
RETHI  = $27

.org $A000
    .word basic_cold
    .word basic_warm
    .text "CBMBASIC"

basic_cold:
    ldx #0
banner_loop:
    lda banner,x
    beq banner_done
    jsr $FFD2
    inx
    bne banner_loop
banner_done:
    lda #$FF
    sta $39
    sta $3A
    lda #$03
    sta $2D
    lda #$08
    sta $2E
    lda #0                  ; NEW: empty program = a null link at $0801.
    sta $0801               ; RAM is not zero at power-on, so the end
    sta $0802               ; marker must be written, not assumed
    lda #$00
    sta $33
    lda #$A0
    sta $34
basic_warm:
main_loop:
    ldx #$FF                ; top level: the stack holds nothing we need
    txs
    jsr print_ready
    jsr read_line
    tya
    beq main_loop
    sta LEN
    ldx #0
ml_skip:
    cpx LEN
    beq main_loop
    lda $0200,x
    cmp #$20
    bne ml_have
    inx
    bne ml_skip
ml_have:
    lda $0200,x
    cmp #$30
    bcc ml_cmd
    cmp #$3A
    bcs ml_cmd
    jsr parse_lineno
ml_lnsp:
    cpx LEN                 ; spaces after the line number are not stored
    bcs ml_lnsp_done
    lda $0200,x
    cmp #$20
    bne ml_lnsp_done
    inx
    bne ml_lnsp
ml_lnsp_done:
    jsr tokenize_line
    jsr insert_line
    jsr relink
    jmp main_loop
ml_cmd:
    jsr tokenize_line
    jsr squeeze_spaces
    jsr ml_exec             ; the statement handlers end in rts
    jmp main_loop
ml_exec:
    lda TOKBUF
    cmp #$9B
    bne ml_n1
    jmp do_list
ml_n1:
    cmp #$99
    bne ml_n2
    jmp do_print
ml_n2:
    cmp #$88
    bne ml_check_run
    ldx #1
    jmp do_let
ml_check_run:
    cmp #$8A
    bne ml_n3
    jmp do_run
ml_n3:
    cmp #$85
    bne ml_bare
    jmp do_input
ml_bare:
    lda TOKBUF
    cmp #$41
    bcc ml_err
    cmp #$5B
    bcs ml_err
    ldx #0
    jmp do_let
ml_err:
    ldx #0
err_loop:
    lda syntax_err,x
    beq err_done
    jsr $FFD2
    inx
    bne err_loop
err_done:
    rts

print_ready:
    ldx #0
pr_loop:
    lda ready,x
    beq pr_done
    jsr $FFD2
    inx
    bne pr_loop
pr_done:
    rts

read_line:
    ldy #0
rl_loop:
    jsr $FFE4
    beq rl_loop
    cmp #$0D
    beq rl_done
    cmp #$14
    bne rl_store
    cpy #0
    beq rl_loop
    dey
    lda #$14
    jsr $FFD2
    jmp rl_loop
rl_store:
    sta $0200,y
    jsr $FFD2
    iny
    bne rl_loop
rl_done:
    lda #$0D
    jsr $FFD2
    rts

parse_lineno:
    lda #0
    sta LNLO
    sta LNHI
pl_loop:
    cpx LEN
    bcs pl_done
    lda $0200,x
    cmp #$30
    bcc pl_done
    cmp #$3A
    bcs pl_done
    sec
    sbc #$30
    jsr times10_plus
    inx
    jmp pl_loop
pl_done:
    rts

tokenize_line:
    lda #0
    sta OUTIDX
tk_loop:
    cpx LEN
    bcs tk_done
    lda $0200,x
    cmp #$20
    beq tk_copy
    cmp #$22
    beq tk_string
    cmp #$3F
    beq tk_question
    cmp #$30
    bcc tk_try
    cmp #$3A
    bcc tk_copy             ; digits are never keywords
tk_try:
    jsr match_keyword       ; letters and operators (+ - * / ^ > = <)
    bcc tk_loop
tk_copy:
    ldy OUTIDX
    lda $0200,x
    sta TOKBUF,y
    inc OUTIDX
    inx
    bne tk_loop
tk_done:
    rts
tk_question:
    ldy OUTIDX
    lda #$99
    sta TOKBUF,y
    inc OUTIDX
    inx
    jmp tk_loop
tk_string:
    ldy OUTIDX
tk_str_loop:
    lda $0200,x
    sta TOKBUF,y
    inc OUTIDX
    inx
    cpx LEN
    bcs tk_done
    cmp #$22
    bne tk_str_loop
    jmp tk_loop

; Drop spaces outside quotes from the crunched statement in TOKBUF before it
; is executed (BASIC V2 skips spaces when it fetches program text; the
; stored line keeps them for LIST).
squeeze_spaces:
    ldx #0                  ; read index
    ldy #0                  ; write index
    lda #0
    sta $04                 ; 1 while inside quotes
sq_loop:
    cpx OUTIDX
    bcs sq_done
    lda TOKBUF,x
    inx
    cmp #$22
    bne sq_notq
    lda $04
    eor #1
    sta $04
    lda #$22
    bne sq_keep
sq_notq:
    cmp #$20
    bne sq_keep
    lda $04
    beq sq_loop             ; space outside quotes: drop it
    lda #$20
sq_keep:
    sta TOKBUF,y
    iny
    bne sq_loop
sq_done:
    sty OUTIDX
    rts

is_alpha:
    cmp #$41
    bcc ia_no
    cmp #$5B
    bcc ia_yes
    cmp #$61
    bcc ia_no
    cmp #$7B
    bcc ia_yes
ia_no:
    clc
    rts
ia_yes:
    sec
    rts

to_upper:
    cmp #$61
    bcc tu_done
    cmp #$7B
    bcs tu_done
    sec
    sbc #$20
tu_done:
    rts

match_keyword:
    lda #<kwtab
    sta KLPTRL
    lda #>kwtab
    sta $09
mk_loop:
    ldy #0
    lda (KLPTRL),y
    beq mk_fail
    sta $0A
    stx $05
    ldy #1
mk_cmp:
    lda (KLPTRL),y
    beq mk_match            ; end of keyword first: a keyword may end the line
    cpx LEN
    bcs mk_nomatch
    sta $06
    lda $0200,x
    jsr to_upper
    cmp $06
    bne mk_nomatch
    inx
    iny
    bne mk_cmp
mk_match:
    lda $0A
    ldy OUTIDX
    sta TOKBUF,y
    inc OUTIDX
    clc                 ; X stays past the keyword so it is not matched again
    rts
mk_nomatch:
    ldx $05
    ldy #1
mk_skip:
    lda (KLPTRL),y
    beq mk_adv
    iny
    bne mk_skip
mk_adv:
    iny
    tya
    clc
    adc KLPTRL
    sta KLPTRL
    bcc mk_loop
    inc $09
    jmp mk_loop
mk_fail:
    sec
    rts

do_print:
    ldx #1
    cpx OUTIDX
    bcs dp_cr
    lda TOKBUF,x
    cmp #$22
    beq dp_string
    cmp #$41
    bcc dp_num
    cmp #$5B
    bcs dp_num
    stx $68
    inx
    cpx OUTIDX
    bcs dp_num_rest
    lda TOKBUF,x
    cmp #$24
    beq dp_varstr
dp_num_rest:
    ldx $68
dp_num:
    jsr expr
    jsr print_int
    jmp dp_cr
dp_varstr:
    ldx $68
    jsr parse_varname
    jsr parse_var
    lda $14
    sta $FB
    lda $15
    sta $FC
    ldy #0
    lda ($FB),y
    sta $69
    ldy #1
pvs_loop:
    tya
    sec
    sbc #1
    cmp $69
    bcs dp_cr
    lda ($FB),y
    jsr $FFD2
    iny
    bne pvs_loop
dp_cr:
    lda #$0D
    jsr $FFD2
    rts
dp_string:
    inx
dp_str:
    cpx OUTIDX
    bcs dp_cr
    lda TOKBUF,x
    cmp #$22
    beq dp_cr
    jsr $FFD2
    inx
    bne dp_str

expr:
    jsr arith
    cpx OUTIDX
    bcs ex_rel_done
    lda TOKBUF,x
    cmp #$B1
    beq rel
    cmp #$B2
    beq rel
    cmp #$B3
    beq rel
ex_rel_done:
    rts
rel:
    sta $18
    jsr push_res
    inx
    jsr arith
    jsr pop_res
    lda $17
    eor $15
    and #$80
    beq rel_samesign
    lda $17
    and #$80
    bne rel_lt
    jmp rel_gt
rel_samesign:
    lda $17
    cmp $15
    bcc rel_lt
    bne rel_gt
    lda $16
    cmp $14
    bcc rel_lt
    bne rel_gt
    jmp rel_eq
rel_lt:
    lda $18
    cmp #$B3
    beq rel_true
    jmp rel_false
rel_gt:
    lda $18
    cmp #$B1
    beq rel_true
    jmp rel_false
rel_eq:
    lda $18
    cmp #$B2
    beq rel_true
    jmp rel_false
rel_true:
    lda #$FF
    sta $14
    sta $15
    rts
rel_false:
    lda #0
    sta $14
    sta $15
    rts

arith:
    jsr term
ex_loop:
    cpx OUTIDX
    bcs ex_done
    lda TOKBUF,x
    cmp #$AA
    beq ex_add
    cmp #$AB
    beq ex_sub
    rts
ex_add:
    jsr push_res
    inx
    jsr term
    jsr pop_res
    clc
    lda $14
    adc $16
    sta $14
    lda $15
    adc $17
    sta $15
    jmp ex_loop
ex_sub:
    jsr push_res
    inx
    jsr term
    jsr pop_res
    sec                     ; left ($16/$17) minus right ($14/$15)
    lda $16
    sbc $14
    sta $14
    lda $17
    sbc $15
    sta $15
    jmp ex_loop
ex_done:
    rts

term:
    jsr factor
tm_loop:
    cpx OUTIDX
    bcs tm_done
    lda TOKBUF,x
    cmp #$AC
    beq tm_mul
    cmp #$AD
    beq tm_div
    rts
tm_mul:
    jsr push_res
    inx
    jsr factor
    jsr pop_res
    jsr mul16
    jmp tm_loop
tm_div:
    jsr push_res
    inx
    jsr factor
    jsr pop_res
    jsr div16
    lda $16
    sta $14
    lda $17
    sta $15
    jmp tm_loop
tm_done:
    rts

factor:
    cpx OUTIDX
    bcs f_done
    lda TOKBUF,x
    cmp #$28
    beq f_paren
    cmp #$AB
    beq f_neg
    cmp #$41
    bcc f_num
    cmp #$5B
    bcs f_num
    jmp parse_var
f_num:
    jmp parse_num
f_paren:
    inx
    jsr expr
    cpx OUTIDX
    bcs f_done
    lda TOKBUF,x
    cmp #$29
    bne f_done
    inx
f_done:
    rts
f_neg:
    inx
    jsr factor
    sec
    lda #0
    sbc $14
    sta $14
    lda #0
    sbc $15
    sta $15
    rts

; push_res/pop_res save the left operand on the 6502 stack. They are
; subroutines, so the caller's return address is lifted off first and put
; back on top (pushing under it with a bare pha/rts returned to garbage).
push_res:
    pla
    sta RETLO
    pla
    sta RETHI
    lda $14
    pha
    lda $15
    pha
    lda RETHI
    pha
    lda RETLO
    pha
    rts
pop_res:
    pla
    sta RETLO
    pla
    sta RETHI
    pla
    sta $17
    pla
    sta $16
    lda RETHI
    pha
    lda RETLO
    pha
    rts

parse_num:
    lda #0
    sta $14
    sta $15
pn_loop:
    cpx OUTIDX
    bcs pn_done
    lda TOKBUF,x
    cmp #$30
    bcc pn_done
    cmp #$3A
    bcs pn_done
    sec
    sbc #$30
    jsr times10_plus
    inx
    jmp pn_loop
pn_done:
    rts

; ($14/$15) = ($14/$15) * 10 + A. Uses $18-$1A. (The three digit loops
; computed n*8 + n = 9n, so "10" was stored as line 9.)
times10_plus:
    sta $18
    lda $14
    asl a
    sta $19
    lda $15
    rol a
    sta $1A                 ; $19/$1A = 2n
    lda $19
    asl a
    sta $14
    lda $1A
    rol a
    sta $15                 ; 4n
    asl $14
    rol $15                 ; 8n
    lda $14
    clc
    adc $19
    sta $14
    lda $15
    adc $1A
    sta $15                 ; 10n
    lda $14
    clc
    adc $18
    sta $14
    lda $15
    adc #0
    sta $15
    rts

mul16:
    lda $17
    and #$80
    sta $1B
    lda $15
    and #$80
    eor $1B
    sta $1B
    lda $17
    and #$7F
    sta $17
    lda $15
    and #$7F
    sta $15
    lda #0
    sta $1C
    sta $1D
    lda #16
    sta $1E
m16_loop:
    lda $14
    and #1
    beq m16_skip
    clc
    lda $1C
    adc $16
    sta $1C
    lda $1D
    adc $17
    sta $1D
m16_skip:
    lsr $15                 ; multiplier right, multiplicand left
    ror $14                 ; (the directions were swapped)
    asl $16
    rol $17
    dec $1E
    bne m16_loop
    lda $1B
    beq m16_pos
    sec
    lda #0
    sbc $1C
    sta $1C
    lda #0
    sbc $1D
    sta $1D
m16_pos:
    lda $1C
    sta $14
    lda $1D
    sta $15
    rts

div16:
    lda $14
    ora $15
    beq d16_zero
    lda #0
    sta $1C
    sta $1D
    lda #16
    sta $1E
d16_loop:
    asl $16
    rol $17
    rol $1C
    rol $1D
    sec
    lda $1C
    sbc $14
    sta $18
    lda $1D
    sbc $15
    sta $19
    bcc d16_nofit
    lda $18
    sta $1C
    lda $19
    sta $1D
    inc $16
d16_nofit:
    dec $1E
    bne d16_loop
    rts
d16_zero:
    lda #0
    sta $16
    sta $17
    rts

print_int:
    lda $15
    and #$80
    beq pi_pos
    lda #$2D
    jsr $FFD2
    sec
    lda #0
    sbc $14
    sta $14
    lda #0
    sbc $15
    sta $15
pi_pos:
print_uint:
    lda $14
    sta $16
    lda $15
    sta $17
    ldx #0
pi_loop:
    lda #10
    sta $14
    lda #0
    sta $15
    jsr div16
    lda $1C
    clc
    adc #$30
    sta $0200,x
    inx
    lda $16
    ora $17
    bne pi_loop
pi_out:
    dex
    bmi pi_done
    lda $0200,x
    jsr $FFD2
    jmp pi_out
pi_done:
    rts

do_let:
    cpx OUTIDX
    bcs let_done
    jsr parse_varname
    cpx OUTIDX
    bcs let_done
    lda TOKBUF,x
    cmp #$B2
    bne let_done
    inx
    lda $19
    cmp #$24
    beq do_let_str
    jsr expr
    jsr store_var
let_done:
    rts

do_let_str:
    cpx OUTIDX
    bcs let_done
    lda TOKBUF,x
    cmp #$22
    bne let_done
    inx
    stx $68
    ldy #0
sl_len:
    cpx OUTIDX
    bcs sl_len_done
    lda TOKBUF,x
    cmp #$22
    beq sl_len_done
    inx
    iny
    bne sl_len
sl_len_done:
    sty $69
    lda $33
    sec
    sbc $69
    sta $33
    sta $14
    lda $34
    sbc #0
    sta $34
    sta $15
    ldy #0
    lda $69
    sta ($33),y
    ldx $68
    ldy #1
sl_copy:
    cpx OUTIDX
    bcs sl_done
    lda TOKBUF,x
    cmp #$22
    beq sl_done
    sta ($33),y
    inx
    iny
    bne sl_copy
sl_done:
    jsr store_var
    jmp let_done

parse_varname:
    lda TOKBUF,x
    jsr to_upper
    sta $18
    inx
    lda #0
    sta $19
    cpx OUTIDX
    bcs pvn_done
    lda TOKBUF,x
    cmp #$24
    beq pvn_sfx
    cmp #$25
    beq pvn_sfx
    rts
pvn_sfx:
    sta $19
    inx
pvn_done:
    rts

store_var:
    lda $2D
    sta $FB
    lda $2E
    sta $FC
sv_loop:
    lda $FB
    cmp $33
    lda $FC
    sbc $34
    bcs sv_new
    ldy #0
    lda ($FB),y
    cmp $18
    bne sv_next
    iny
    lda ($FB),y
    cmp $19
    beq sv_found
sv_next:
    lda $FB
    clc
    adc #4
    sta $FB
    bcc sv_loop
    inc $FC
    jmp sv_loop
sv_found:
    ldy #2
    lda $14
    sta ($FB),y
    iny
    lda $15
    sta ($FB),y
    rts
sv_new:
    ldy #0
    lda $18
    sta ($FB),y
    iny
    lda $19
    sta ($FB),y
    iny
    lda $14
    sta ($FB),y
    iny
    lda $15
    sta ($FB),y
    lda $FB
    clc
    adc #4
    sta $2D
    lda $FC
    adc #0
    sta $2E
    rts

parse_var:
    jsr parse_varname
    lda #0
    sta $14
    sta $15
    lda $2D
    sta $FB
    lda $2E
    sta $FC
gv_loop:
    lda $FB
    cmp $33
    lda $FC
    sbc $34
    bcs gv_done
    ldy #0
    lda ($FB),y
    cmp $18
    bne gv_next
    iny
    lda ($FB),y
    cmp $19
    beq gv_found
gv_next:
    lda $FB
    clc
    adc #4
    sta $FB
    bcc gv_loop
    inc $FC
    jmp gv_loop
gv_found:
    ldy #2
    lda ($FB),y
    sta $14
    iny
    lda ($FB),y
    sta $15
gv_done:
    rts

do_run:
    lda #0
    sta PTRL
    sta PTRH
run_walk:
    jsr off_to_abs
    ldy #0
    lda ($FB),y
    sta $06
    iny
    lda ($FB),y
    sta $07
    lda $06
    ora $07
    bne oor1
    jmp run_done
oor1:
    ldy #4
    ldx #0
run_copy:
    lda ($FB),y
    sta TOKBUF,x
    beq run_have
    inx
    iny
    bne run_copy
run_have:
    stx OUTIDX
    jsr squeeze_spaces
    lda TOKBUF
    cmp #$99
    beq run_print
    cmp #$89
    beq run_goto
    cmp #$8B
    beq run_if
    cmp #$81
    bne oor2
    jmp run_for
oor2:
    cmp #$82
    bne oor3
    jmp run_next_cmd
oor3:
    cmp #$8D
    bne oor4
    jmp run_gosub
oor4:
    cmp #$8E
    bne oor5
    jmp run_return
oor5:
    cmp #$85
    bne oor6
    jmp run_input
oor6:
    cmp #$80
    bne oor7
    jmp run_done
oor7:
    cmp #$88
    bne run_bare
    ldx #1
    jsr do_let
    jmp run_next
run_print:
    jsr do_print
    jmp run_next
run_bare:
    lda TOKBUF
    cmp #$41
    bcc run_next
    cmp #$5B
    bcs run_next
    ldx #0
    jsr do_let
    jmp run_next
run_goto:
    ldx #1
    jsr parse_goto_lineno
    jsr find_line
    jmp run_walk
run_if:
    ldx #1
    jsr expr
    lda $14
    ora $15
    beq run_next
    cpx OUTIDX
    bcs run_next
    lda TOKBUF,x
    cmp #$A7
    bne run_if_num
    inx
run_if_num:
    cpx OUTIDX
    bcs run_next
    lda TOKBUF,x
    cmp #$30
    bcc run_next
    jsr parse_goto_lineno
    jsr find_line
    jmp run_walk
run_next:
    lda $06
    sta PTRL
    lda $07
    sta PTRH
    jmp run_walk
run_done:
    rts

run_for:
    ldx #1
    jsr parse_varname
    cpx OUTIDX
    bcs run_next
    lda TOKBUF,x
    cmp #$B2
    bne run_next
    inx
    jsr expr
    jsr store_var
    cpx OUTIDX
    bcs run_next
    lda TOKBUF,x
    cmp #$A4
    bne run_next
    inx
    jsr expr
    jsr push_res
    lda #1
    sta $16
    lda #0
    sta $17
    cpx OUTIDX
    bcs for_step_done
    lda TOKBUF,x
    cmp #$A9
    bne for_step_done
    inx
    jsr expr
    lda $14
    sta $16
    lda $15
    sta $17
for_step_done:
    jsr pop_res
    lda $06
    sta $60
    lda $07
    sta $61
    lda $16
    sta $62
    lda $17
    sta $63
    lda $14
    sta $64
    lda $15
    sta $65
    lda $18
    sta $66
    lda $19
    sta $67
    lda $67
    pha
    lda $66
    pha
    lda $65
    pha
    lda $64
    pha
    lda $63
    pha
    lda $62
    pha
    lda $61
    pha
    lda $60
    pha
    jmp run_next

run_next_cmd:
    pla
    sta $60
    pla
    sta $61
    pla
    sta $62
    pla
    sta $63
    pla
    sta $64
    pla
    sta $65
    pla
    sta $66
    pla
    sta $67
    lda $66
    sta $18
    lda $67
    sta $19
    jsr parse_var
    clc
    lda $14
    adc $64
    sta $14
    lda $15
    adc $65
    sta $15
    jsr store_var
    lda $65
    and #$80
    bne next_down
    sec
    lda $62
    sbc $14
    lda $63
    sbc $15
    bmi next_done
    jmp next_loop
next_down:
    sec
    lda $14
    sbc $62
    lda $15
    sbc $63
    bmi next_done
next_loop:
    lda $60
    sta PTRL
    lda $61
    sta PTRH
    jmp run_walk
next_done:
    jmp run_next
run_gosub:
    lda $06
    pha
    lda $07
    pha
    ldx #1
    jsr parse_goto_lineno
    jsr find_line
    jmp run_walk
run_return:
    pla
    sta PTRH
    pla
    sta PTRL
    jmp run_walk

do_input:
    ldx #1
    cpx OUTIDX
    bcs in_done
    jsr parse_varname
    lda #$3F
    jsr $FFD2
    lda #$20
    jsr $FFD2
    jsr read_line
    tya
    sta LEN
    ldx #0
in_skip:
    cpx LEN
    bcs in_done
    lda $0200,x
    cmp #$20
    beq in_skip_next
    jmp in_have
in_skip_next:
    inx
    bne in_skip
in_have:
    ldy #0
in_copy:
    cpx LEN
    bcs in_copied
    lda $0200,x
    sta TOKBUF,y
    inx
    iny
    bne in_copy
in_copied:
    sty OUTIDX
    ldx #0
    jsr parse_num
    jsr store_var
in_done:
    rts

run_input:
    jsr do_input
    jmp run_next

parse_goto_lineno:
    lda #0
    sta LNLO
    sta LNHI
pgl_loop:
    cpx OUTIDX
    bcs pgl_done
    lda TOKBUF,x
    cmp #$30
    bcc pgl_done
    cmp #$3A
    bcs pgl_done
    sec
    sbc #$30
    jsr times10_plus
    inx
    jmp pgl_loop
pgl_done:
    rts

find_line:
    lda #0
    sta PTRL
    sta PTRH
fl_walk:
    jsr off_to_abs
    ldy #0
    lda ($FB),y
    sta $06
    iny
    lda ($FB),y
    sta $07
    lda $06
    ora $07
    beq fl_done
    ldy #2
    lda ($FB),y
    cmp LNLO
    iny
    lda ($FB),y
    sbc LNHI
    bne fl_next
    rts
fl_next:
    lda $06
    sta PTRL
    lda $07
    sta PTRH
    jmp fl_walk
fl_done:
    rts

; Rebuild every line link from the line contents (BASIC V2 relinks after
; each edit). Inserting a line in the middle moved the later lines but left
; their links pointing at the old offsets, so LIST and RUN looped.
relink:
    lda $2B
    sta $FB
    lda $2C
    sta $FC
lk_line:
    ldy #0
    lda ($FB),y
    iny
    ora ($FB),y
    beq lk_done             ; 0,0: end of program
    ldy #4
lk_scan:
    lda ($FB),y
    beq lk_end
    iny
    bne lk_scan
lk_end:
    iny                     ; Y = length of this line
    tya
    clc
    adc $FB
    sta $0E
    lda $FC
    adc #0
    sta $0F                 ; $0E/$0F = next line
    sec
    lda $0E
    sbc $2B
    ldy #0
    sta ($FB),y             ; link = offset of the next line from TXTTAB
    lda $0F
    sbc $2C
    iny
    sta ($FB),y
    lda $0E
    sta $FB
    lda $0F
    sta $FC
    jmp lk_line
lk_done:
    rts

off_to_abs:
    lda $2B
    clc
    adc PTRL
    sta $FB
    lda $2C
    adc PTRH
    sta $FC
    rts

insert_line:
    lda #0
    sta PTRL
    sta PTRH
    sta $0B
il_walk:
    jsr off_to_abs
    ldy #0
    lda ($FB),y
    sta $08
    iny
    lda ($FB),y
    sta $09
    lda $08
    ora $09
    bne oor8
    jmp il_insert
oor8:
    ldy #2
    lda ($FB),y
    sta $0C
    iny
    lda ($FB),y
    sta $0D
    lda LNHI
    cmp $0D
    bcs oor9
    jmp il_insert
oor9:
    bne il_next
    lda LNLO
    cmp $0C
    bcs oor10
    jmp il_insert
oor10:
    beq il_replace
il_next:
    lda PTRL
    sta $06
    lda PTRH
    sta $07
    lda #1
    sta $0B
    ldy #4
il_scan:
    lda ($FB),y
    beq il_adv
    iny
    bne il_scan
il_adv:
    iny
    tya
    clc
    adc PTRL
    sta PTRL
    lda PTRH
    adc #0
    sta PTRH
    jmp il_walk
il_replace:
    ldy #4
il_rlen:
    lda ($FB),y
    beq il_rlen_done
    iny
    bne il_rlen
il_rlen_done:
    iny
    sty $04
    lda $2D
    sec
    sbc $04
    sta $10
    lda $2E
    sbc #0
    sta $11
    lda PTRL
    clc
    adc $04
    sta $FB
    lda PTRH
    adc #0
    sta $FC
il_down:
    lda $FB
    cmp $2D
    lda $FC
    sbc $2E
    bcs il_down_done
    ldy #0
    lda ($FB),y
    pha
    lda PTRL
    clc
    adc $04
    sta $0E
    lda PTRH
    adc #0
    sta $0F
    pla
    ldy #0
    sta ($0E),y
    inc $FB
    bne il_down
    inc $FC
    jmp il_down
il_down_done:
    lda $10
    sta $2D
    lda $11
    sta $2E
    lda #0
    sta PTRL
    sta PTRH
    sta $0B
    jmp il_walk
il_insert:
    lda OUTIDX
    clc
    adc #5
    sta $04
    lda $2D                 ; remember the end of the program: the move
    sta $22                 ; loop below walks $2D down to the insert point
    lda $2E
    sta $23
    lda $2D
    bne il_s0
    dec $2E
il_s0:
    dec $2D
    lda $2D
    clc
    adc $04
    sta $0E
    lda $2E
    adc #0
    sta $0F
    jsr off_to_abs
il_up:
    lda $2D
    cmp $FB
    lda $2E
    sbc $FC
    bcc il_up_done
    ldy #0
    lda ($2D),y
    sta ($0E),y
    lda $2D
    bne il_d1
    dec $2E
il_d1:
    dec $2D
    lda $0E
    bne il_d2
    dec $0F
il_d2:
    dec $0E
    jmp il_up
il_up_done:
    lda $22                 ; new end = old end + line length (it was
    clc                     ; computed from the walked-down pointer, which
    adc $04                 ; only worked when RAM above the program was 0)
    sta $2D
    lda $23
    adc #0
    sta $2E
    jsr off_to_abs
    lda PTRL
    clc
    adc $04
    sta $12
    lda PTRH
    adc #0
    sta $13
    ldy #0
    lda $12
    sta ($FB),y
    iny
    lda $13
    sta ($FB),y
    lda LNLO
    iny
    sta ($FB),y
    lda LNHI
    iny
    sta ($FB),y
    ldx #0
    ldy #4
il_tok:
    cpx OUTIDX
    bcs il_term
    lda TOKBUF,x
    sta ($FB),y
    inx
    iny
    bne il_tok
il_term:
    lda #0
    sta ($FB),y
    lda $0B
    beq il_done
    lda $2B
    clc
    adc $06
    sta $FB
    lda $2C
    adc $07
    sta $FC
    ldy #0
    lda PTRL
    sta ($FB),y
    iny
    lda PTRH
    sta ($FB),y
il_done:
    rts

do_list:
    lda #0
    sta PTRL
    sta PTRH
dl_walk:
    jsr off_to_abs
    ldy #0
    lda ($FB),y
    sta $06
    iny
    lda ($FB),y
    sta $07
    lda $06
    ora $07
    beq dl_done
    ldy #2
    lda ($FB),y
    sta LNLO
    iny
    lda ($FB),y
    sta LNHI
    jsr print_lineno
    lda #$20
    jsr $FFD2
    ldy #4
dl_tokens:
    lda ($FB),y
    beq dl_end
    cmp #$80
    bcc dl_char
    jsr print_keyword
    jmp dl_next
dl_char:
    jsr $FFD2
dl_next:
    iny
    bne dl_tokens
dl_end:
    lda #$0D
    jsr $FFD2
    lda $06
    sta PTRL
    lda $07
    sta PTRH
    jmp dl_walk
dl_done:
    rts

; line number in LNLO/LNHI ($14/$15), printed as an unsigned decimal
print_lineno:
    jmp print_uint
print_keyword:
    sty $05                 ; LIST walks the line with Y: keep it
    jsr print_kw_body
    ldy $05
    rts
print_kw_body:
    sec
    sbc #$80
    sta $04
    lda #<kwtab
    sta KLPTRL
    lda #>kwtab
    sta $09
pk_loop:
    ldy #0
    lda (KLPTRL),y
    beq pk_done
    dec $04
    bmi pk_print
    iny
pk_skip:
    lda (KLPTRL),y
    beq pk_adv
    iny
    bne pk_skip
pk_adv:
    iny
    tya
    clc
    adc KLPTRL
    sta KLPTRL
    bcc pk_loop
    inc $09
    bne pk_loop
pk_print:
    ldy #1
pk_pr:
    lda (KLPTRL),y
    beq pk_done
    jsr $FFD2
    iny
    bne pk_pr
pk_done:
    rts

.include "fp.asm"

kwtab:
    .byte $80
    .text "END"
    .byte 0
    .byte $81
    .text "FOR"
    .byte 0
    .byte $82
    .text "NEXT"
    .byte 0
    .byte $83
    .text "DATA"
    .byte 0
    .byte $84
    .text "INPUT#"
    .byte 0
    .byte $85
    .text "INPUT"
    .byte 0
    .byte $86
    .text "DIM"
    .byte 0
    .byte $87
    .text "READ"
    .byte 0
    .byte $88
    .text "LET"
    .byte 0
    .byte $89
    .text "GOTO"
    .byte 0
    .byte $8A
    .text "RUN"
    .byte 0
    .byte $8B
    .text "IF"
    .byte 0
    .byte $8C
    .text "RESTORE"
    .byte 0
    .byte $8D
    .text "GOSUB"
    .byte 0
    .byte $8E
    .text "RETURN"
    .byte 0
    .byte $8F
    .text "REM"
    .byte 0
    .byte $90
    .text "STOP"
    .byte 0
    .byte $91
    .text "ON"
    .byte 0
    .byte $92
    .text "WAIT"
    .byte 0
    .byte $93
    .text "LOAD"
    .byte 0
    .byte $94
    .text "SAVE"
    .byte 0
    .byte $95
    .text "VERIFY"
    .byte 0
    .byte $96
    .text "DEF"
    .byte 0
    .byte $97
    .text "POKE"
    .byte 0
    .byte $98
    .text "PRINT#"
    .byte 0
    .byte $99
    .text "PRINT"
    .byte 0
    .byte $9A
    .text "CONT"
    .byte 0
    .byte $9B
    .text "LIST"
    .byte 0
    .byte $9C
    .text "CLR"
    .byte 0
    .byte $9D
    .text "CMD"
    .byte 0
    .byte $9E
    .text "SYS"
    .byte 0
    .byte $9F
    .text "OPEN"
    .byte 0
    .byte $A0
    .text "CLOSE"
    .byte 0
    .byte $A1
    .text "GET"
    .byte 0
    .byte $A2
    .text "NEW"
    .byte 0
    .byte $A3
    .text "TAB("
    .byte 0
    .byte $A4
    .text "TO"
    .byte 0
    .byte $A5
    .text "FN"
    .byte 0
    .byte $A6
    .text "SPC("
    .byte 0
    .byte $A7
    .text "THEN"
    .byte 0
    .byte $A8
    .text "NOT"
    .byte 0
    .byte $A9
    .text "STEP"
    .byte 0
    .byte $AA
    .text "+"
    .byte 0
    .byte $AB
    .text "-"
    .byte 0
    .byte $AC
    .text "*"
    .byte 0
    .byte $AD
    .text "/"
    .byte 0
    .byte $AE
    .text "^"
    .byte 0
    .byte $AF
    .text "AND"
    .byte 0
    .byte $B0
    .text "OR"
    .byte 0
    .byte $B1
    .text ">"
    .byte 0
    .byte $B2
    .text "="
    .byte 0
    .byte $B3
    .text "<"
    .byte 0
    .byte $B4
    .text "SGN"
    .byte 0
    .byte $B5
    .text "INT"
    .byte 0
    .byte $B6
    .text "ABS"
    .byte 0
    .byte $B7
    .text "USR"
    .byte 0
    .byte $B8
    .text "FRE"
    .byte 0
    .byte $B9
    .text "POS"
    .byte 0
    .byte $BA
    .text "SQR"
    .byte 0
    .byte $BB
    .text "RND"
    .byte 0
    .byte $BC
    .text "LOG"
    .byte 0
    .byte $BD
    .text "EXP"
    .byte 0
    .byte $BE
    .text "COS"
    .byte 0
    .byte $BF
    .text "SIN"
    .byte 0
    .byte $C0
    .text "TAN"
    .byte 0
    .byte $C1
    .text "ATN"
    .byte 0
    .byte $C2
    .text "PEEK"
    .byte 0
    .byte $C3
    .text "LEN"
    .byte 0
    .byte $C4
    .text "STR$"
    .byte 0
    .byte $C5
    .text "VAL"
    .byte 0
    .byte $C6
    .text "ASC"
    .byte 0
    .byte $C7
    .text "CHR$"
    .byte 0
    .byte $C8
    .text "LEFT$"
    .byte 0
    .byte $C9
    .text "RIGHT$"
    .byte 0
    .byte $CA
    .text "MID$"
    .byte 0
    .byte $CB
    .text "GO"
    .byte 0
    .byte 0
banner:
    .byte $93
    .text "**** SYNTH C64 BASIC V2 ****"
    .byte $0D,$0D,0
ready:
    .text "READY."
    .byte $0D,0
syntax_err:
    .text "?SYNTAX ERROR"
    .byte $0D,0
