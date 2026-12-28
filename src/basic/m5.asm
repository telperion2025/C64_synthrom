; SYS, POKE, WAIT, USR and TI$ = (assignment).

; --- SYS, POKE, WAIT ------------------------------------------------------------
; SYS address: A, X, Y and P come from $030C-$030F and go back there
do_sys:
    jsr getadr              ; LINNUM = the address
    jmp sys_go              ; (in the KERNAL, at $E130)

; WAIT address, mask [, xor]: until ((PEEK(address) EOR xor) AND mask) <> 0
do_wait:
    jsr adr_byte            ; LINNUM = the address, X = the mask
    stx FORPNT+1
    lda #0                  ; no EOR value: 0
    sta FORPNT
    jsr lsv_comma
    bne dw_go               ; no third number
    lda LINNUM              ; the address is needed after the expression
    pha
    lda LINNUM+1
    pha
    jsr getbyt              ; the EOR value
    pla                     ; the address again: high byte
    sta LINNUM+1
    pla                     ; low byte
    sta LINNUM
    stx FORPNT              ; the value for the EOR
dw_go:
    ldy #0
dw_loop:
    lda (LINNUM),y          ; look at the byte
    eor FORPNT
    and FORPNT+1
    beq dw_loop             ; all masked bits 0: look again
    rts

; USR until a program sets 785/786
usr_default:
    jmp illq_err            ; ?ILLEGAL QUANTITY

; TI$ = "hhmmss" (LET with RSVD = 2). As in stock only the length is
; checked: a digit is its character minus "0", and the clock wraps hours
; past 23 itself. Compiled programs come in at $A9E7 and $A9E9, with the six
; digits at (INDEX).
.org $A9D8
ti_let:
    lda #$B2                ; = has to follow
    jsr synchr
    jsr frmstr              ; A = length, INDEX = the text
    cmp #6
    beq tl_ok
    jmp illq_err
tl_ok:
    ldy #0                  ; (once more below, for $A9E9)
    ldy #0                  ; ($A9E9)
    sty M5A0                ; the clock value starts at 0
    sty M5A1
    sty M5A2
tl_digit:                   ; each digit: its unit that many times
    lda (INDEX),y
    sec
    sbc #$30                ; the digit's value
    beq tl_next
    tax
tl_unit:
    jsr ti_add              ; + 10 hours, 1 hour, 10 minutes, ...
    dex                     ; as often as the digit says
    bne tl_unit
tl_next:
    iny                     ; the next digit, a smaller unit
    cpy #6                  ; all six?
    bne tl_digit
    lda M5A0                ; low, middle, high
    ldx M5A1
    ldy M5A2
    jmp $FFDB               ; SETTIM
