; Clean-room CBM float (MBF) package. FAC: $61 exp, $62-$65 mantissa MSB-first,
; sign = bit 7 of $65. ARG: $69 exp, $6A-$6D mantissa. Mirrors tools/cbm_float.py.

FACEXP = $61
FAC    = $62
ARGEXP = $69
ARG    = $6A

fac_is_zero:
    lda FAC
    ora FAC+1
    ora FAC+2
    ora FAC+3
    and #$7F
    rts

fac_norm:
    jsr fac_is_zero
    bne fn_loop
    lda #0
    sta FACEXP
    sta FAC
    sta FAC+1
    sta FAC+2
    sta FAC+3
    rts
fn_loop:
    lda FAC
    bpl fn_shift
    rts
fn_shift:
    asl FAC
    rol FAC+1
    rol FAC+2
    rol FAC+3
    dec FACEXP
    jsr fac_is_zero
    beq fn_zero
    jmp fn_loop
fn_zero:
    lda #0
    sta FACEXP
    sta FAC
    sta FAC+1
    sta FAC+2
    sta FAC+3
    rts

fac_neg:
    lda FAC+3
    eor #$80
    sta FAC+3
    rts

fac_copy_arg_to_fac:
    lda ARGEXP
    sta FACEXP
    lda ARG
    sta FAC
    lda ARG+1
    sta FAC+1
    lda ARG+2
    sta FAC+2
    lda ARG+3
    sta FAC+3
    rts

fac_add:
    lda FACEXP
    beq fac_copy_arg_to_fac
    lda ARGEXP
    bne foor1
    jmp fac_add_done
foor1:
    lda FACEXP
    cmp ARGEXP
    bcs fa_fac_ge
    sec
    lda ARGEXP
    sbc FACEXP
    tax
    lda ARGEXP
    sta FACEXP
    jmp fa_shift_arg
fa_fac_ge:
    sec
    lda FACEXP
    sbc ARGEXP
    tax
fa_shift_arg:
    cpx #32
    bcc fa_sh
    lda #0
    sta ARG
    sta ARG+1
    sta ARG+2
    sta ARG+3
    jmp fa_mant
fa_sh:
    lsr ARG+3
    ror ARG+2
    ror ARG+1
    ror ARG
    dex
    bne fa_sh
fa_mant:
    lda FAC+3
    eor ARG+3
    and #$80
    bne fa_subtract
    clc
    lda FAC+3
    adc ARG+3
    sta FAC+3
    lda FAC+2
    adc ARG+2
    sta FAC+2
    lda FAC+1
    adc ARG+1
    sta FAC+1
    lda FAC
    adc ARG
    sta FAC
    jmp fac_norm
fa_subtract:
    lda FAC
    cmp ARG
    bcc fa_arg_bigger
    bne fa_do_sub
    lda FAC+1
    cmp ARG+1
    bcc fa_arg_bigger
    bne fa_do_sub
    lda FAC+2
    cmp ARG+2
    bcc fa_arg_bigger
    bne fa_do_sub
    lda FAC+3
    and #$7F
    cmp ARG+3
    and #$7F
    bcc fa_arg_bigger
fa_do_sub:
    sec
    lda FAC+3
    sbc ARG+3
    sta FAC+3
    lda FAC+2
    sbc ARG+2
    sta FAC+2
    lda FAC+1
    sbc ARG+1
    sta FAC+1
    lda FAC
    sbc ARG
    sta FAC
    jmp fac_norm
fa_arg_bigger:
    sec
    lda ARG+3
    sbc FAC+3
    sta FAC+3
    lda ARG+2
    sbc FAC+2
    sta FAC+2
    lda ARG+1
    sbc FAC+1
    sta FAC+1
    lda ARG
    sbc FAC
    sta FAC
    lda ARG+3
    and #$80
    sta $03
    lda FAC+3
    and #$7F
    ora $03
    sta FAC+3
    jmp fac_norm
fac_add_done:
    rts

fac_neg_arg:
    lda ARG+3
    eor #$80
    sta ARG+3
    rts

fac_sub:
    jsr fac_neg_arg
    jsr fac_add
    rts

fac_mul:
    lda FACEXP
    bne foor2
    jmp fm_zero
foor2:
    lda ARGEXP
    bne foor3
    jmp fm_zero
foor3:
    clc
    lda FACEXP
    adc ARGEXP
    sec
    sbc #128
    sta FACEXP
    lda FAC+3
    eor ARG+3
    and #$80
    sta $03
    lda #0
    sta $70
    sta $71
    sta $72
    sta $73
    sta $74
    sta $75
    sta $76
    sta $77
    lda #32
    sta $02
fm_loop:
    lsr ARG+3
    ror ARG+2
    ror ARG+1
    ror ARG
    bcc fm_skip
    clc
    lda $74
    adc FAC
    sta $74
    lda $75
    adc FAC+1
    sta $75
    lda $76
    adc FAC+2
    sta $76
    lda $77
    adc FAC+3
    sta $77
    lda $70
    adc #0
    sta $70
    lda $71
    adc #0
    sta $71
    lda $72
    adc #0
    sta $72
    lda $73
    adc #0
    sta $73
fm_skip:
    asl FAC
    rol FAC+1
    rol FAC+2
    rol FAC+3
    dec $02
    bne fm_loop
    lda $70
    sta FAC
    lda $71
    sta FAC+1
    lda $72
    sta FAC+2
    lda $73
    sta FAC+3
    lda $03
    beq fm_pos
    lda FAC+3
    ora #$80
    sta FAC+3
fm_pos:
    jmp fac_norm
fm_zero:
    lda #0
    sta FACEXP
    sta FAC
    sta FAC+1
    sta FAC+2
    sta FAC+3
    rts

fac_div:
    lda ARGEXP
    bne foor4
    jmp fd_zero
foor4:
    lda FACEXP
    bne foor5
    jmp fd_zero
foor5:
    sec
    lda FACEXP
    sbc ARGEXP
    clc
    adc #128
    sta FACEXP
    lda #0
    sta $70
    sta $71
    sta $72
    sta $73
    lda #32
    sta $02
fd_loop:
    asl FAC
    rol FAC+1
    rol FAC+2
    rol FAC+3
    rol $70
    rol $71
    rol $72
    rol $73
    sec
    lda $70
    sbc ARG
    sta $74
    lda $71
    sbc ARG+1
    sta $75
    lda $72
    sbc ARG+2
    sta $76
    lda $73
    sbc ARG+3
    bcc fd_nofit
    lda $74
    sta $70
    lda $75
    sta $71
    lda $76
    sta $72
    lda FAC
    ora #1
    sta FAC
fd_nofit:
    dec $02
    bne fd_loop
    jmp fac_norm
fd_zero:
    lda #0
    sta FACEXP
    sta FAC
    sta FAC+1
    sta FAC+2
    sta FAC+3
    rts

fac_cmp:
    lda FAC+3
    eor ARG+3
    and #$80
    bne fc_sign
    lda FACEXP
    cmp ARGEXP
    bcc fc_lt
    bne fc_gt
    lda FAC
    cmp ARG
    bcc fc_lt
    bne fc_gt
    lda FAC+1
    cmp ARG+1
    bcc fc_lt
    bne fc_gt
    lda FAC+2
    cmp ARG+2
    bcc fc_lt
    bne fc_gt
    lda FAC+3
    and #$7F
    cmp ARG+3
    and #$7F
    bcc fc_lt
    bne fc_gt
    lda #0
    rts
fc_lt:
    lda #$FF
    rts
fc_gt:
    lda #1
    rts
fc_sign:
    lda FAC+3
    and #$80
    bne fc_lt
    lda #1
    rts
