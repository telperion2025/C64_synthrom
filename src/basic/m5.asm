; SYS, POKE, WAIT, USR and TI$ = (assignment).

; --- SYS, POKE, WAIT ------------------------------------------------------------
; SYS address: A, X, Y and P come from $030C-$030F and go back there
do_sys:
    jsr getadr
    lda #>sys_pre           ; the routine's RTS lands on sys_back
    pha
    lda #<sys_pre
    pha
    ldy $030E
    ldx $030D
    lda $030F
    pha
    lda $030C
    plp
    jmp (LINNUM)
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
    jsr getadr
    lda LINNUM
    pha
    lda LINNUM+1
    pha
    jsr chkcom
    jsr getbyt
    pla
    sta LINNUM+1
    pla
    sta LINNUM
    txa
    ldy #0
    sta (LINNUM),y
    rts

; WAIT address, mask [, xor]: until ((PEEK(address) EOR xor) AND mask) <> 0
do_wait:
    jsr getadr
    lda LINNUM
    pha
    lda LINNUM+1
    pha
    jsr chkcom
    jsr getbyt
    stx M5D
    lda #0
    sta M5T0
    jsr lsv_comma
    bne dw_go
    jsr getbyt
    stx M5T0
dw_go:
    pla
    sta LINNUM+1
    pla
    sta LINNUM
    ldy #0
dw_loop:
    lda (LINNUM),y
    eor M5T0
    and M5D
    beq dw_loop
    rts

; USR until a program sets 785/786
usr_default:
    jmp illq_err

; TI$ = "hhmmss" (LET with RSVD = 2). As in stock only the length is
; checked: a digit is its character minus "0", and the clock wraps hours
; past 23 itself.
ti_let:
    lda #$B2
    jsr synchr
    jsr frmevl
    jsr chkstr
    jsr str_free
    cmp #6
    beq tl_ok
    jmp illq_err
tl_ok:
    lda #0
    sta M5A0
    sta M5A1
    sta M5A2
    ldy #0
    jsr tl_pair             ; hours
    jsr tl_pair             ; minutes
    jsr tl_pair             ; seconds
    lda #0
    sta M5T0
    lda #60
    jsr mul_add             ; jiffies
    lda M5A0
    ldx M5A1
    ldy M5A2
    jmp $FFDB               ; SETTIM

; two digits at (INDEX),y: acc = acc * 60 + value; Y += 2
tl_pair:
    jsr tl_digit
    sta M5T0
    asl a
    asl a
    adc M5T0
    asl a                   ; tens * 10
    sta M5T0
    jsr tl_digit
    clc
    adc M5T0
    sta M5T0
    tya
    pha
    lda #60
    jsr mul_add
    pla
    tay
    rts
tl_digit:
    lda (INDEX),y
    iny
    sec
    sbc #$30
    rts

