; SYS, POKE, WAIT, USR and TI$ = (assignment).

; --- SYS, POKE, WAIT ------------------------------------------------------------
; SYS address: A, X, Y and P come from $030C-$030F and go back there
do_sys:
    jsr getadr
sys_go:
    lda #>sys_back+$FFFF    ; the routine's RTS lands on sys_back
    pha
    lda #<sys_back+$FFFF
    pha
    ldy $030E
    ldx $030D
    lda $030F
    pha
    lda $030C
    plp
    jmp (LINNUM)
sys_back:
    php
    sty $030E
    stx $030D
    sta $030C
    pla
    sta $030F
    rts

; WAIT address, mask [, xor]: until ((PEEK(address) EOR xor) AND mask) <> 0
do_wait:
    jsr adr_byte
    stx FORPNT+1
    lda #0
    sta FORPNT
    jsr lsv_comma
    bne dw_go
    lda LINNUM
    pha
    lda LINNUM+1
    pha
    jsr getbyt
    pla
    sta LINNUM+1
    pla
    sta LINNUM
    stx FORPNT
dw_go:
    ldy #0
dw_loop:
    lda (LINNUM),y
    eor FORPNT
    and FORPNT+1
    beq dw_loop
    rts

; USR until a program sets 785/786
usr_default:
    jmp illq_err

; TI$ = "hhmmss" (LET with RSVD = 2). As in stock only the length is
; checked: a digit is its character minus "0", and the clock wraps hours
; past 23 itself. Compiled programs come in at $A9E7 and $A9E9, with the six
; digits at (INDEX).
.org $A9D8
ti_let:
    lda #$B2
    jsr synchr
    jsr frmstr
    cmp #6
    beq tl_ok
    jmp illq_err
tl_ok:
    ldy #0
    ldy #0                  ; ($A9E9)
    sty M5A0
    sty M5A1
    sty M5A2
tl_digit:                   ; each digit: its unit that many times
    lda (INDEX),y
    sec
    sbc #$30
    beq tl_next
    tax
tl_unit:
    jsr ti_add
    dex
    bne tl_unit
tl_next:
    iny
    cpy #6
    bne tl_digit
    lda M5A0
    ldx M5A1
    ldy M5A2
    jmp $FFDB               ; SETTIM
