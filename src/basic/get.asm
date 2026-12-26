; GET var / GET# file, var (in free KERNAL space: see kernal.asm)

; --- GET ------------------------------------------------------------------------
; GET var[,var...]: the next key (none: an empty string, or 0); a number
; variable takes a digit only
do_get:
    cmp #$23                ; GET#
    bne gt_kbd
    jsr CHRGET
    jsr chk_in
    jsr gt_body
; output and input back to the screen and keyboard; A = 0
chan_off:
    jsr CLRCHN
    lda #0
    sta CHANNL
    rts
gt_kbd:
    jsr chk_direct
gt_body:
    jsr gv_forpnt
    jsr GETIN
    bit VALTYP
    bmi gt_str
    tax
    beq gt_num
    sec
    sbc #$30
    cmp #10
    bcc gt_num
    jmp syntax_err
gt_num:
    jsr fac_byte
    jmp gt_store
gt_str:
    tax
    beq gt_empty
    jsr chr_str
    jmp gt_store
gt_empty:
    jsr str_mktemp
gt_store:
    jsr assign
    jsr lsv_comma
    beq gt_body
    rts
