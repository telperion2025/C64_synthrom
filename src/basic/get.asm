; GET var / GET# file, var (in free KERNAL space: see kernal.asm)

; --- GET ------------------------------------------------------------------------
; GET var[,var...]: the next key (none: an empty string, or 0); a number
; variable takes a digit only
do_get:
    cmp #$23                ; GET#
    bne gt_kbd
    jsr CHRGET
    jsr chk_in              ; the file becomes the input
    jsr gt_body
; output and input back to the screen and keyboard; A = 0
chan_off:
    jsr CLRCHN
    lda #0                  ; 0 = the screen
    sta CHANNL
    rts                     ; 0-255, unsigned
gt_kbd:
    jsr chk_direct          ; only in a program
gt_body:
    jsr gv_forpnt           ; FORPNT = the variable
    jsr GETIN               ; a character, or 0
    bit VALTYP
    bmi gt_str              ; a string variable
    tax
    beq gt_num              ; no key: the number 0
    sec
    sbc #$30
    cmp #10                 ; 0-9?
    bcc gt_num
    jmp syntax_err          ; anything else is ?SYNTAX ERROR
gt_num:
    jsr fac_byte            ; FAC = the digit
    jmp gt_store            ; into the variable
gt_str:
    tax                     ; X = the character; 0: none
    beq gt_empty            ; no key: an empty string
    jsr chr_str             ; a one-character string
    jmp gt_store
gt_empty:
    jsr str_mktemp          ; A = 0: a string of length 0
gt_store:
    jsr assign              ; into the variable
    jsr lsv_comma           ; one more variable?
    beq gt_body
    rts
