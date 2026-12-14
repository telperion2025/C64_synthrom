; Clean-room BASIC (M2 increment): banner, READY., line input, tokenizer,
; program store, LIST. Own dialect; token-compatible with BASIC V2.

.zp on              ; zero-page operands use zero-page addressing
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
VARNAM = $45        ; current variable name (2 chars), as in BASIC V2
STRPTR = $50        ; string descriptor: $50/$51 -> characters, $52 length
STRLEN = $52
LSTPTR = $53        ; left operand of a string +
LSTLEN = $55
RSTPTR = $56        ; right operand
RSTLEN = $58
RELOP  = $1F        ; relational operator token while the right side is parsed
RETLO  = $26        ; push_res/pop_res keep the caller's return address here
RETHI  = $27
ERR_DIV0 = 7        ; offsets into err_msgs
ERR_TYPE = 24
ERR_BREAK = 38
ERR_NFOUND = 44
ERR_NDEV = 59
ERR_NAME = 78
ERR_ILDEV = 96
ERR_LOAD = 118
ERR_VERIFY = 123
ERR_ILLQ = 130     ; ILLEGAL QUANTITY
ERR_OVER = 148     ; OVERFLOW
M5A0 = $4B         ; scratch for SYS/POKE/WAIT/USR/TI$: 24-bit accumulator
M5A1 = $4C
M5A2 = $4D
M5T0 = $4E         ; 24-bit temporary
M5T1 = $4F
M5T2 = $57
M5D  = $59         ; divisor / count
LSVTOK = $5D        ; LOAD / SAVE / VERIFY token while its arguments are parsed
LSVDEV = $5E
LSVSA  = $5F

.org $A000
    .word basic_cold2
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
    jsr do_clr_vars
    lda #$00
    sta $33
    lda #$A0
    sta $34
main_loop:
    ldx #$FF                ; top level: the stack holds nothing we need
    txs
    stx $3A                 ; CURLIN high byte $FF: direct mode
    jsr print_ready
ml_line:                    ; after a program line: no READY., as stock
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
    jsr do_clr_vars
    jmp ml_line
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
    bne ml_n4
    jmp do_input
ml_n4:
    jmp ml_more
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

; BASIC errors: X = offset of the message in err_msgs. Prints
; ?<message> ERROR, then IN <line> when a program was running (CURLIN high
; byte not $FF), and returns to READY.
run_syntax:
    ldx #0
basic_error:
    lda #$0D
    jsr $FFD2
    lda #$3F
    jsr $FFD2
be_msg:
    lda err_msgs,x
    beq be_msg_done
    jsr $FFD2
    inx
    bne be_msg
be_msg_done:
    ldx #0
be_err:
    lda err_word,x
    beq be_err_done
    jsr $FFD2
    inx
    bne be_err
be_err_done:
    lda $3A
    cmp #$FF
    beq be_end
    ldx #0
be_in:
    lda err_in,x
    beq be_in_done
    jsr $FFD2
    inx
    bne be_in
be_in_done:
    lda $39
    sta $14
    lda $3A
    sta $15
    jsr print_uint
be_end:
    lda #$0D
    jsr $FFD2
    jmp main_loop


read_line:
    ldy #0
rl_loop:
    jsr $FFE4
    beq rl_loop
    cmp #$03                ; RUN/STOP is not part of the line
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
; inside quotes nothing is crunched: copy up to and including the closing
; quote. (The old loop stopped at the opening quote, so keywords inside
; strings were tokenized: "DONE" printed as D, ON-token, E.)
tk_string:
    ldy OUTIDX
    lda $0200,x             ; the opening quote
    sta TOKBUF,y
    iny
    inx
tk_str_loop:
    cpx LEN
    bcs tk_str_end
    lda $0200,x
    sta TOKBUF,y
    iny
    inx
    cmp #$22
    bne tk_str_loop
tk_str_end:
    sty OUTIDX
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

; PRINT <expression>: a string expression (literals, string variables,
; joined with +) or a numeric one
do_print:
    ldx #1
    cpx OUTIDX
    bcs dp_cr
    jsr is_str_start
    bcc dp_num
    jsr str_expr
    ldy #0
dp_str_out:
    cpy STRLEN
    beq dp_cr
    lda (STRPTR),y
    jsr $FFD2
    iny
    bne dp_str_out
dp_num:
    jsr expr
    jsr print_int
dp_cr:
    lda #$0D
    jsr $FFD2
    rts

; C set when a string expression starts at TOKBUF,x: a quote, or a
; one-letter variable name with the $ suffix
is_str_start:
    jsr ti_at
    bcs iss_yes
    lda TOKBUF,x
    cmp #$22
    beq iss_yes
    jsr is_alpha
    bcc iss_no
    lda TOKBUF+1,x
    cmp #$24
    beq iss_yes
iss_no:
    clc
    rts
iss_yes:
    sec
    rts

; one string operand -> STRPTR/STRLEN (STRPTR may point into TOKBUF)
str_term:
    lda TOKBUF,x
    cmp #$22
    bne st_var
    inx
    txa
    clc
    adc #<TOKBUF
    sta STRPTR
    lda #>TOKBUF
    adc #0
    sta STRPTR+1
    ldy #0
st_lit:
    cpx OUTIDX
    bcs st_lit_end
    lda TOKBUF,x
    inx
    cmp #$22
    beq st_lit_end
    iny
    bne st_lit
st_lit_end:
    sty STRLEN
    rts
st_var:
    jsr ti_term             ; TI$
    bcs st_var_done
    lda TOKBUF,x
    jsr is_alpha
    bcc st_type
    jsr parse_var
    lda VARNAM+1
    cmp #$24
    bne st_type
    lda #0
    sta STRLEN
    lda $14
    ora $15
    beq st_var_done         ; never assigned: empty string
    ldy #0
    lda ($14),y
    sta STRLEN
    lda $14
    clc
    adc #1
    sta STRPTR
    lda $15
    adc #0
    sta STRPTR+1
st_var_done:
    rts
st_type:
    ldx #ERR_TYPE
    jmp basic_error

; string expression: terms joined by + are concatenated into a new heap
; string. Result in STRPTR/STRLEN.
str_expr:
    jsr str_term
se_loop:
    cpx OUTIDX
    bcs se_done
    lda TOKBUF,x
    cmp #$AA                ; +
    bne se_done
    inx
    lda STRPTR
    pha
    lda STRPTR+1
    pha
    lda STRLEN
    pha
    jsr str_term
    lda STRPTR
    sta RSTPTR
    lda STRPTR+1
    sta RSTPTR+1
    lda STRLEN
    sta RSTLEN
    pla
    sta LSTLEN
    pla
    sta LSTPTR+1
    pla
    sta LSTPTR
    lda LSTLEN
    clc
    adc RSTLEN
    sta STRLEN
    jsr str_alloc
    ldy #0
se_cpl:
    cpy LSTLEN
    beq se_cpl_done
    lda (LSTPTR),y
    sta (STRPTR),y
    iny
    bne se_cpl
se_cpl_done:
    lda STRPTR
    clc
    adc LSTLEN
    sta LSTPTR              ; reuse as the destination of the right part
    lda STRPTR+1
    adc #0
    sta LSTPTR+1
    ldy #0
se_cpr:
    cpy RSTLEN
    beq se_loop
    lda (RSTPTR),y
    sta (LSTPTR),y
    iny
    bne se_cpr
se_done:
    rts

; take STRLEN+1 bytes from the top of the string heap ($33 down): a length
; byte, then the characters. STRPTR -> the characters, $14/$15 -> the length
; byte (the value a string variable holds).
str_alloc:
    lda $33
    sec
    sbc STRLEN
    sta $33
    lda $34
    sbc #0
    sta $34
    lda $33
    bne sa_nb
    dec $34
sa_nb:
    dec $33
    lda $33
    sta $14
    lda $34
    sta $15
    ldy #0
    lda STRLEN
    sta ($14),y
    lda $14
    clc
    adc #1
    sta STRPTR
    lda $15
    adc #0
    sta STRPTR+1
    rts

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
    sta RELOP               ; ($18 was clobbered by the digit parser)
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
    lda RELOP
    cmp #$B3
    beq rel_true
    jmp rel_false
rel_gt:
    lda RELOP
    cmp #$B1
    beq rel_true
    jmp rel_false
rel_eq:
    lda RELOP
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
    lda $14
    ora $15
    bne tm_div_ok
    ldx #ERR_DIV0
    jmp basic_error
tm_div_ok:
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
    cmp #$C3                ; LEN(
    beq f_len
    cmp #$B4                ; PEEK, USR and the other functions
    bcs f_fn
    cmp #$B7
    beq f_fn
    cmp #$22
    beq f_type              ; a string where a number belongs
    cmp #$28
    beq f_paren
    cmp #$AB
    beq f_neg
    cmp #$41
    bcc f_num
    cmp #$5B
    bcs f_num
    lda TOKBUF+1,x
    cmp #$24
    beq f_type
    jmp parse_var
f_num:
    jmp parse_num
f_fn:
    jmp fn_more
f_type:
    ldx #ERR_TYPE
    jmp basic_error
f_len:
    inx
    lda TOKBUF,x
    cmp #$28
    bne f_syntax
    inx
    jsr str_expr
    lda TOKBUF,x
    cmp #$29
    bne f_syntax
    inx
    lda STRLEN
    sta $14
    lda #0
    sta $15
    rts
f_syntax:
    jmp run_syntax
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
    jsr ti_let              ; TI$ = "hhmmss"
    bcs let_done
    cpx OUTIDX
    bcs let_bad
    jsr parse_varname
    cpx OUTIDX
    bcs let_bad
    lda TOKBUF,x
    cmp #$B2
    bne let_bad
    inx
    lda VARNAM+1
    cmp #$24
    beq do_let_str
    lda VARNAM              ; the expression may name other variables
    pha
    lda VARNAM+1
    pha
    jsr expr
    pla
    sta VARNAM+1
    pla
    sta VARNAM
    jsr store_var
let_done:
    rts
let_bad:
    jmp run_syntax

do_let_str:
    lda VARNAM
    pha
    lda VARNAM+1
    pha
    jsr is_str_start
    bcs dls_ok
    ldx #ERR_TYPE
    jmp basic_error
dls_ok:
    jsr str_expr
    lda STRPTR              ; copy the result: a literal still points into
    sta RSTPTR              ; TOKBUF, which the next statement overwrites
    lda STRPTR+1
    sta RSTPTR+1
    jsr str_alloc
    ldy #0
dls_copy:
    cpy STRLEN
    beq dls_store
    lda (RSTPTR),y
    sta (STRPTR),y
    iny
    bne dls_copy
dls_store:
    pla
    sta VARNAM+1
    pla
    sta VARNAM
    jsr store_var
    rts

parse_varname:
    lda TOKBUF,x
    jsr to_upper
    sta VARNAM
    inx
    lda #0
    sta VARNAM+1
    cpx OUTIDX
    bcs pvn_done
    lda TOKBUF,x
    cmp #$24
    beq pvn_sfx
    cmp #$25
    beq pvn_sfx
    rts
pvn_sfx:
    sta VARNAM+1
    inx
pvn_done:
    rts

store_var:
    lda $2D
    sta $FB
    lda $2E
    sta $FC
sv_loop:
    lda $FB                 ; simple variables live from VARTAB ($2D) to
    cmp $2F                 ; ARYTAB ($2F); they were searched up to the
    lda $FC                 ; string heap at $33, through free RAM, and new
    sbc $30                 ; ones were stored over VARTAB itself
    bcs sv_new
    ldy #0
    lda ($FB),y
    cmp VARNAM
    bne sv_next
    iny
    lda ($FB),y
    cmp VARNAM+1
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
    lda VARNAM
    sta ($FB),y
    iny
    lda VARNAM+1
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
    sta $2F
    sta $31                 ; STREND: no arrays yet
    lda $FC
    adc #0
    sta $30
    sta $32
    rts

parse_var:
    jsr parse_varname
; value of the variable named in VARNAM -> $14/$15 (0 if it does not exist)
var_value:
    lda #0
    sta $14
    sta $15
    lda $2D
    sta $FB
    lda $2E
    sta $FC
gv_loop:
    lda $FB
    cmp $2F
    lda $FC
    sbc $30
    bcs gv_done
    ldy #0
    lda ($FB),y
    cmp VARNAM
    bne gv_next
    iny
    lda ($FB),y
    cmp VARNAM+1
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
    jsr do_clr_vars
    lda #0
    sta PTRL
    sta PTRH
run_walk:
    jsr run_stopchk         ; RUN/STOP: BREAK IN <line>
    jsr off_to_abs
    jsr rd_link
    bne oor1
    jmp run_done
oor1:
    ldy #2                  ; CURLIN ($39/$3A): the line now running
    lda ($FB),y
    sta $39
    iny
    lda ($FB),y
    sta $3A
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
run_dispatch:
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
    jmp run_more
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
    bcc run_if_stmt
    cmp #$3A
    bcs run_if_stmt
    jsr parse_goto_lineno   ; THEN <line number>
    jsr find_line
    jmp run_walk
run_if_stmt:                ; THEN <statement>: move it to the front, run it
    ldy #0
run_if_move:
    lda TOKBUF,x
    sta TOKBUF,y
    inx
    iny
    cpx OUTIDX
    bcc run_if_move
    sty OUTIDX
    jmp run_dispatch
run_next:
    lda $06
    sta PTRL
    lda $07
    sta PTRH
    jmp run_walk
run_done:
    jmp main_loop           ; END or end of program: FOR/GOSUB frames on the
                            ; 6502 stack are dropped when READY resets it

; FOR var = start TO limit [STEP step]. Frame on the 6502 stack, 8 bytes:
; next-line offset, limit, step, variable name. NEXT pops it, steps the
; variable and pushes it again while the loop goes on. (The old code lost
; STEP under pop_res, lost the name under the digit parser and never
; pushed the frame back, so the second NEXT popped garbage.)
run_for:
    ldx #1
    jsr parse_varname
    lda VARNAM
    sta $66
    lda VARNAM+1
    sta $67
    cpx OUTIDX
    bcs for_bad
    lda TOKBUF,x
    cmp #$B2                ; =
    bne for_bad
    inx
    jsr expr
    lda $66
    sta VARNAM
    lda $67
    sta VARNAM+1
    jsr store_var
    cpx OUTIDX
    bcs for_bad
    lda TOKBUF,x
    cmp #$A4                ; TO
    bne for_bad
    inx
    jsr expr
    lda $14
    sta $62
    lda $15
    sta $63
    lda #1
    sta $64
    lda #0
    sta $65
    cpx OUTIDX
    bcs for_push
    lda TOKBUF,x
    cmp #$A9                ; STEP
    bne for_push
    inx
    jsr expr
    lda $14
    sta $64
    lda $15
    sta $65
for_push:
    lda $06
    sta $60
    lda $07
    sta $61
    jmp for_frame_push
for_bad:
    jmp run_syntax

for_frame_push:
    ldx #7                  ; $67 first, $60 last
ffp_loop:
    lda $60,x
    pha
    dex
    bpl ffp_loop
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
    sta VARNAM
    lda $67
    sta VARNAM+1
    jsr var_value
    clc
    lda $14
    adc $64
    sta $14
    lda $15
    adc $65
    sta $15
    jsr store_var
    lda $65
    bmi next_down
    sec                     ; counting up: done when var > limit
    lda $62
    sbc $14
    lda $63
    sbc $15
    bvc next_up_nv
    eor #$80
next_up_nv:
    bmi next_done
    jmp next_loop
next_down:
    sec                     ; counting down: done when var < limit
    lda $14
    sbc $62
    lda $15
    sbc $63
    bvc next_dn_nv
    eor #$80
next_dn_nv:
    bmi next_done
next_loop:
    lda $60
    sta PTRL
    lda $61
    sta PTRH
    jmp for_frame_push_loop
next_done:
    jmp run_next
; STROUT (published BASIC entry point): print the zero-terminated string
; whose address is in A (low) / Y (high)
.org $AB1E
    jmp strout
for_frame_push_loop:
    ldx #7
ffpl_loop:
    lda $60,x
    pha
    dex
    bpl ffpl_loop
    jmp run_walk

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
    jsr rd_link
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
; each edit and after LOAD). Links are the next line's address, as in saved
; programs; a link whose high byte is 0 ends the program. Inserting a line in the middle moved the later lines but left
; their links pointing at the old offsets, so LIST and RUN looped.
relink:
    lda $2B
    sta $FB
    lda $2C
    sta $FC
lk_line:
    ldy #1                  ; a link with high byte 0 ends the program
    lda ($FB),y
    beq lk_done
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
    ldy #0
    sta ($FB),y             ; link = address of the next line
    pha
    lda $FC
    adc #0
    iny
    sta ($FB),y
    sta $FC
    pla
    sta $FB
    jmp lk_line
lk_done:
    rts

; CLR: forget all variables and strings (RUN, NEW and every program edit)
do_clr_vars:
    lda $2D
    sta $2F
    sta $31
    lda $2E
    sta $30
    sta $32
    lda #$00
    sta $33                 ; string heap starts again at the top of RAM
    lda #$A0
    sta $34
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
    jsr rd_link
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
    ldy #0                  ; links: any value with a high byte other
    lda #1                  ; than 0 until relink puts the real ones
    sta ($FB),y
    iny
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
    lda #1
    sta ($FB),y
    iny
    sta ($FB),y
il_done:
    rts

do_list:
    lda #0
    sta PTRL
    sta PTRH
dl_walk:
    jsr off_to_abs
    jsr rd_link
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
.include "fp_io.asm"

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
; error messages as BASIC V2 words them; offsets are used by basic_error
err_msgs:
    .text "SYNTAX"
    .byte 0
    .text "DIVISION BY ZERO"
    .byte 0
    .text "TYPE MISMATCH"
    .byte 0
    .text "BREAK"
    .byte 0
    .text "FILE NOT FOUND"
    .byte 0
    .text "DEVICE NOT PRESENT"
    .byte 0
    .text "MISSING FILE NAME"
    .byte 0
    .text "ILLEGAL DEVICE NUMBER"
    .byte 0
    .text "LOAD"
    .byte 0
    .text "VERIFY"
    .byte 0
    .text "ILLEGAL QUANTITY "     ; stock prints two spaces before ERROR
    .byte 0
    .text "OVERFLOW"
    .byte 0
err_word:
    .text " ERROR"
    .byte 0
err_in:
    .text " IN "
    .byte 0

ml_more:                    ; more direct-mode statements
    cmp #$93                ; LOAD, SAVE, VERIFY
    bcc ml_more_no
    cmp #$96
    bcs ml_more_no
    jmp do_lsv
ml_more_no:
    jsr m5_stmt             ; SYS, POKE, WAIT
    bcs ml_more_done
    jmp ml_bare
ml_more_done:
    rts

; LOAD / SAVE / VERIFY ["name"[,device[,secondary]]] (direct mode).
; Device 1 (tape) when none is given; the KERNAL prints its own prompts
; (SEARCHING, FOUND, LOADING ...) because MSGFLG is set for direct mode.
do_lsv:
    sta LSVTOK
    lda #1
    sta LSVDEV
    lda #0
    sta LSVSA
    sta STRLEN
    ldx #1
    cpx OUTIDX
    bcs lsv_args
    jsr is_str_start
    bcc lsv_dev
    jsr str_expr
lsv_dev:
    jsr lsv_comma
    bcc lsv_args
    jsr expr
    lda $14
    sta LSVDEV
    jsr lsv_comma
    bcc lsv_args
    jsr expr
    lda $14
    sta LSVSA
lsv_args:
    cpx OUTIDX
    bcs lsv_go
    jmp run_syntax
lsv_go:
    lda #$80                ; direct mode: KERNAL messages on
    jsr $FF90
    lda STRLEN
    ldx STRPTR
    ldy STRPTR+1
    jsr $FFBD
    lda #0
    ldx LSVDEV
    ldy LSVSA
    jsr $FFBA
    lda LSVTOK
    cmp #$94
    beq lsv_save
    sec
    sbc #$93                ; 0 LOAD, 2 VERIFY -> 0 / 1
    lsr a
    pha
    ldx $2B
    ldy $2C
    jsr $FFD5
    bcs lsv_kerr
    stx $C1                 ; end of what came in
    sty $C2
    jsr $FFB7
    and #$BF
    beq lsv_ok
    pla
    bne lsv_verr
    ldx #ERR_LOAD
    jmp basic_error
lsv_verr:
    ldx #ERR_VERIFY
    jmp basic_error
lsv_ok:
    pla
    bne lsv_verified
    lda $C1                 ; LOAD: the program ends where the data did
    sta $2D
    lda $C2
    sta $2E
    jsr relink
    jmp do_clr_vars
lsv_verified:
    lda #<lsv_oktext
    ldy #>lsv_oktext
    jmp strout
lsv_save:
    jmp lsv_do_save
lsv_kerr:
    tax
    pla
    txa
lsv_err:                    ; A = KERNAL error number
    ldx #ERR_BREAK
    cmp #0
    beq lsv_e
    ldx #ERR_NFOUND
    cmp #4
    beq lsv_e
    ldx #ERR_NDEV
    cmp #5
    beq lsv_e
    ldx #ERR_NAME
    cmp #8
    beq lsv_e
    ldx #ERR_ILDEV
lsv_e:
    jmp basic_error
lsv_do_save:
    ldx $2D
    ldy $2E
    lda #$2B
    jsr $FFD8
    bcs lsv_err
    rts
; C set (and X past it) when a comma is next
lsv_comma:
    cpx OUTIDX
    bcs lsv_nc
    lda TOKBUF,x
    cmp #$2C
    bne lsv_nc
    inx
    sec
    rts
lsv_nc:
    clc
    rts

lsv_oktext:
    .byte $0D
    .text "OK"
    .byte $0D,0

print_ready:
    lda $D3                 ; start READY. on a fresh line: after LOADING or
    beq pr_col0             ; SAVING the cursor is still on the message line
    lda #$0D
    jsr $FFD2
pr_col0:
    ldx #0
pr_loop:
    lda ready,x
    beq pr_done
    jsr $FFD2
    inx
    bne pr_loop
pr_done:
    rts

; the link of the line at ($FB): Z set at the end of the program (high
; byte 0), else $06/$07 = the next line as an offset from TXTTAB
rd_link:
    ldy #1
    lda ($FB),y
    beq rl_end
    sta $07
    dey
    lda ($FB),y
    sec
    sbc $2B
    sta $06
    lda $07
    sbc $2C
    sta $07
    lda #1
rl_end:
    rts

; warm start ($A002: RUN/STOP + RESTORE, BRK): the program and variables
; stay; output back to the screen, READY. on the line below the top
basic_warm:
    jsr $FFCC
    lda #$0D
    jsr $FFD2
    jmp main_loop

; ---- M5 long tail: RUN/STOP break, SYS, POKE, PEEK, WAIT, USR, TI$ ----

; cold start: the USR vector ($0310 JMP, address at $0311/$0312) points at
; ?ILLEGAL QUANTITY until a program sets it
basic_cold2:
    ldx #23                 ; CHRGET into zero page
bc2_chrget:
    lda chrget_rom,x
    sta $73,x
    dex
    bpl bc2_chrget
    lda #$4C
    sta $0310
    lda #<usr_default
    sta $0311
    lda #>usr_default
    sta $0312
    jmp basic_cold
usr_default:
    ldx #ERR_ILLQ
    jmp basic_error

; between program lines: RUN/STOP pressed -> BREAK IN <line>, READY.
run_stopchk:
    jsr $FFE1
    beq rsc_break
    rts
rsc_break:
    lda #$0D
    jsr $FFD2
    ldx #ERR_BREAK
rsc_msg:
    lda err_msgs,x
    beq rsc_done
    jsr $FFD2
    inx
    bne rsc_msg
rsc_done:
    jmp be_err_done

; program-mode statements not handled by run_dispatch
run_more:
    lda TOKBUF
    jsr m5_stmt
    bcs rm_next
    lda TOKBUF
    cmp #$41
    bcc rm_next
    cmp #$5B
    bcs rm_next
    ldx #0
    jsr do_let
rm_next:
    jmp run_next

; A = statement token. SYS, POKE and WAIT run and return C set; any
; other token returns C clear.
m5_stmt:
    cmp #$9E
    beq m5_sys
    cmp #$97
    beq m5_poke
    cmp #$92
    beq m5_wait
    clc
    rts
m5_sys:
    jsr do_sys
    sec
    rts
m5_poke:
    jsr do_poke
    sec
    rts
m5_wait:
    jsr do_wait
    sec
    rts

; expression at X -> M5A0/M5A1 (an address)
m5_addr:
    jsr expr
    lda $14
    sta M5A0
    lda $15
    sta M5A1
    rts
; a comma must come next
m5_comma:
    jsr lsv_comma
    bcc m5_syn
    rts
m5_syn:
    jmp run_syntax
; expression at X -> A; ?ILLEGAL QUANTITY unless 0-255
m5_byte:
    jsr expr
    lda $15
    bne m5_illq
    lda $14
    rts
m5_illq:
    ldx #ERR_ILLQ
    jmp basic_error

; SYS address: A, X, Y and P come from $030C-$030F and go back there
do_sys:
    ldx #1
    jsr m5_addr
    lda #>sys_pre           ; the routine's RTS lands on sys_back
    pha
    lda #<sys_pre
    pha
    ldy $030E               ; Y, X, then P under A
    ldx $030D
    lda $030F
    pha
    lda $030C
    plp
    jmp (M5A0)
sys_pre:
    .byte $EA
sys_back:
    php
    sty $030E
    stx $030D
    sta $030C
    pla
    sta $030F
    rts

; POKE address, value
do_poke:
    ldx #1
    jsr m5_addr
    jsr m5_comma
    lda M5A0
    pha
    lda M5A1
    pha
    jsr m5_byte
    tay
    pla
    sta M5A1
    pla
    sta M5A0
    tya
    ldy #0
    sta (M5A0),y
    rts

; WAIT address, mask [, xor]: until ((PEEK(address) EOR xor) AND mask) <> 0
do_wait:
    ldx #1
    jsr m5_addr
    jsr m5_comma
    lda M5A0
    pha
    lda M5A1
    pha
    jsr m5_byte
    pha
    lda #0
    sta M5T0
    jsr lsv_comma
    bcc dw_go
    jsr m5_byte
    sta M5T0
dw_go:
    pla
    sta M5D
    pla
    sta M5A1
    pla
    sta M5A0
    ldy #0
dw_loop:
    lda (M5A0),y
    eor M5T0
    and M5D
    beq dw_loop
    rts

; functions with token >= $B4 (X at the token): PEEK and USR
fn_more:
    cmp #$C2
    beq fn_peek
    cmp #$B7
    beq fn_usr
    jmp run_syntax
; ( expression ) -> $14/$15
fn_arg:
    inx
    lda TOKBUF,x
    cmp #$28
    bne fa_syn
    inx
    jsr expr
    cpx OUTIDX
    bcs fa_syn
    lda TOKBUF,x
    cmp #$29
    bne fa_syn
    inx
    rts
fa_syn:
    jmp run_syntax
fn_peek:
    jsr fn_arg
    ldy #0
    lda ($14),y
    sta $14
    sty $15
    rts
; USR(x): x goes to the routine at ($0311) in the floating accumulator, the
; result comes back there. $60-$67 hold FOR's working values; keep them.
fn_usr:
    jsr fn_arg
    txa
    pha
    ldy #$60
fu_save:
    lda $0000,y
    pha
    iny
    cpy #$68
    bne fu_save
    jsr int_to_fac
    jsr $0310
    jsr fac_to_int
    ldy #$67
fu_rest:
    pla
    sta $0000,y
    dey
    cpy #$5F
    bne fu_rest
    pla
    tax
    rts

; signed $14/$15 -> FAC: $61 exponent (0 = zero), $62-$65 mantissa with
; bit 7 of $62 set, $66 sign (bit 7 = negative), $70 rounding byte
int_to_fac:
    lda #0
    sta $64
    sta $65
    sta $66
    sta $70
    lda $15
    bpl itf_pos
    lda #$FF
    sta $66
    sec
    lda #0
    sbc $14
    sta $14
    lda #0
    sbc $15
    sta $15
itf_pos:
    lda $15
    sta $62
    lda $14
    sta $63
    ora $62
    bne itf_nz
    sta $61
    rts
itf_nz:
    lda #$90
    sta $61
itf_norm:
    lda $62
    bmi itf_done
    asl $63
    rol $62
    dec $61
    bne itf_norm
itf_done:
    rts

; FAC -> signed $14/$15, fraction dropped; ?ILLEGAL QUANTITY outside
; -32768..32767
fac_to_int:
    lda #0
    sta $14
    sta $15
    lda $61
    cmp #$81
    bcc fti_done            ; zero, or below 1
    cmp #$91
    bcs fti_big
    lda $62
    sta $15
    lda $63
    sta $14
    lda $61
fti_shift:
    cmp #$90
    beq fti_sign
    lsr $15
    ror $14
    clc
    adc #1
    bne fti_shift
fti_sign:
    lda $66
    bpl fti_pos
    lda $15                 ; -32768 is the largest negative magnitude
    cmp #$80
    bcc fti_neg
    bne fti_big
    lda $14
    bne fti_big
fti_neg:
    sec
    lda #0
    sbc $14
    sta $14
    lda #0
    sbc $15
    sta $15
fti_done:
    rts
fti_pos:
    lda $15
    bmi fti_big
    rts
fti_big:
    jmp m5_illq

; C set when TI$ is at TOKBUF,x (X unchanged)
ti_at:
    txa
    clc
    adc #2
    cmp OUTIDX
    bcs ta_no
    lda TOKBUF,x
    cmp #$54
    bne ta_no
    lda TOKBUF+1,x
    cmp #$49
    bne ta_no
    lda TOKBUF+2,x
    cmp #$24
    bne ta_no
    sec
    rts
ta_no:
    clc
    rts

; TI$ as a string operand: the jiffy clock as "hhmmss" in a new heap
; string (STRPTR/STRLEN); C set. C clear when TI$ is not at X.
ti_term:
    jsr ti_at
    bcc tt_no
    inx
    inx
    inx
    txa
    pha
    jsr $FFDE               ; RDTIM: A low, X middle, Y high
    sta M5A0
    stx M5A1
    sty M5A2
    lda #6
    sta STRLEN
    jsr str_alloc
    lda #60
    jsr div24               ; seconds
    lda #60
    jsr div24
    ldy #4
    jsr put2                ; ss
    lda #60
    jsr div24
    ldy #2
    jsr put2                ; mm
    lda M5A0
    ldy #0
    jsr put2                ; hh
    pla
    tax
    sec
tt_no:
    rts

; A (0-99) -> two digits at (STRPTR),y
put2:
    ldx #$2F
p2_tens:
    inx
    sec
    sbc #10
    bcs p2_tens
    adc #$3A                ; the units digit, as a character
    pha
    txa
    sta (STRPTR),y
    iny
    pla
    sta (STRPTR),y
    rts

; M5A0..M5A2 / A -> quotient in M5A0..M5A2, remainder in A (divisor < 128)
div24:
    sta M5D
    lda #0
    ldy #24
d24_loop:
    asl M5A0
    rol M5A1
    rol M5A2
    rol a
    cmp M5D
    bcc d24_next
    sbc M5D
    inc M5A0
d24_next:
    dey
    bne d24_loop
    rts

; M5A0..M5A2 = M5A0..M5A2 * A + M5T0 (24 bits)
mul_add:
    sta M5D
    lda M5A0
    sta M5T1
    lda M5A1
    sta M5T2
    lda M5A2
    pha
    lda M5T0
    sta M5A0
    lda #0
    sta M5A1
    sta M5A2
    pla
    sta M5T0                ; M5T1/M5T2/M5T0 = the multiplicand
ma_loop:
    lsr M5D
    bcc ma_skip
    clc
    lda M5A0
    adc M5T1
    sta M5A0
    lda M5A1
    adc M5T2
    sta M5A1
    lda M5A2
    adc M5T0
    sta M5A2
ma_skip:
    asl M5T1
    rol M5T2
    rol M5T0
    lda M5D
    bne ma_loop
    rts

; TI$ = "hhmmss": C set when the statement at X is one (and it is done)
ti_let:
    jsr ti_at
    bcc tl_no
    lda TOKBUF+3,x
    cmp #$B2
    beq tl_yes
tl_no:
    clc
    rts
tl_yes:
    inx
    inx
    inx
    inx
    jsr is_str_start
    bcs tl_str
    ldx #ERR_TYPE
    jmp basic_error
tl_str:
    jsr str_expr
    lda STRLEN
    cmp #6
    bne tl_illq
    lda #0
    sta M5A0
    sta M5A1
    sta M5A2
    ldy #0
    jsr tl_pair             ; hours
    ldy #2
    jsr tl_pair             ; minutes
    ldy #4
    jsr tl_pair             ; seconds
    lda #0
    sta M5T0
    lda #60
    jsr mul_add             ; jiffies
    lda M5A0
    ldx M5A1
    ldy M5A2
    jsr $FFDB               ; SETTIM
    sec
    rts
tl_illq:
    jmp m5_illq

; two digits at (STRPTR),y: acc = acc * 60 + value. As in stock, only the
; length is checked: a digit is its character minus "0", and the clock
; wraps hours past 23 itself
tl_pair:
    jsr tl_digit
    sta M5T0
    asl a
    asl a
    adc M5T0
    asl a                   ; tens * 10
    sta M5T0
    iny
    jsr tl_digit
    clc
    adc M5T0
    sta M5T0
    lda #60
    jmp mul_add
tl_digit:
    lda (STRPTR),y
    sec
    sbc #$30
    rts

strout:
    sta $22
    sty $23
    ldy #0
so_loop:
    lda ($22),y
    beq so_done
    jsr $FFD2
    iny
    bne so_loop
so_done:
    rts

; print the unsigned 16-bit number in A (high) / X (low)
print_ax:
    sta $15
    stx $14
    jmp print_uint

; published BASIC entry point for the above
.org $BDCD
    jmp print_ax

.include "fp_fin.asm"
