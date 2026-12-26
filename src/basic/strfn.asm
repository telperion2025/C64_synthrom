; String functions: STR$, VAL, ASC, CHR$, LEFT$, RIGHT$, MID$.

; STR$(x): x as PRINT shows it (a space or minus first)
fn_str:
    jsr fp_fout             ; A/Y = the text, ending in 0
; a new temporary string holding the zero-terminated text at A/Y
str_text:
    sta INDEX
    sty INDEX+1
    ldy #$FF
st_len:
    iny
    lda (INDEX),y
    bne st_len
    tya
    jsr str_alloc           ; (a collection keeps INDEX)
    jsr copy_str
    lda SALEN
    jmp str_made

; VAL(s$): the number at the start of s$ (0 when none), read as FIN reads
; program text: the byte after the string is 0 while it is read
fn_val:
    jsr str_free
fn_vals:                    ; ($B7B5) A = length, the text at INDEX
    tay
    lda (INDEX),y
    pha                     ; the byte after the string, and its address
    lda #0
    sta (INDEX),y
    sta VALTYP
    tya
    clc
    adc INDEX
    pha
    lda INDEX+1
    adc #0
    pha
    lda TXTPTR
    pha
    lda TXTPTR+1
    pha
    ldx INDEX
    ldy INDEX+1
    stx TXTPTR
    sty TXTPTR+1
    jsr CHRGOT              ; (skips spaces, as CHRGET does)
    jsr fp_fin
    pla
    sta TXTPTR+1
    pla
    sta TXTPTR
    pla
    sta INDEX2+1
    pla
    sta INDEX2
    pla
    ldy #0
    sta (INDEX2),y
    rts

; ASC(s$): the first character's code
fn_asc:
    jsr str_free
    beq fa_illq
    ldy #0
    lda (INDEX),y
    jmp fac_byte
fa_illq:
    jmp illq_err

; LEFT$(s$,n)  RIGHT$(s$,n)  MID$(s$,p[,n]): the first argument is
; evaluated, TXTPTR on the comma after it
fn_left:
    lda #0
    .byte $2C
fn_right:
    lda #1
    .byte $2C
fn_mid:
    lda #2
    pha
    lda $65
    pha
    lda $64
    pha
    jsr com_byte
    txa
    pha
    ldx #$FF                ; MID$ without a length: the rest
    jsr lsv_comma
    bne ss_close
    jsr getbyt
ss_close:
    stx CNT                 ; the length asked for
    jsr chkcls
    pla
    sta SCR1                ; n, or MID$'s position
    pla
    sta $64
    pla
    sta $65
    ldy #0
    lda ($64),y
    sta SCR2                ; the string's length
    pla
    beq ss_left
    lsr a
    bcs ss_right
    ldx SCR1                ; MID$: from p - 1; p = 0: ?ILLEGAL QUANTITY
    beq fa_illq
    dex
    lda CNT
    bcc ss_go               ; (always: C clear from the LSR)
ss_left:
    lda SCR1
    ldx #0
    beq ss_go               ; (always)
ss_right:
    lda SCR2                ; RIGHT$: from len - n (0 if n is larger)
    sbc SCR1                ; (C set from the LSR)
    bcs ss_rs
    lda #0
ss_rs:
    tax
    lda SCR1
; X = the first character (from 0), A = the length asked for; cut short
; at the end of the string
ss_go:
    sta CNT
    stx SCR1
    lda SCR2
    sec
    sbc SCR1
    bcs ss_g1
    lda #0
ss_g1:
    cmp CNT
    bcs ss_g2
    sta CNT
ss_g2:
    lda CNT
    jsr str_alloc
    jsr str_free            ; (after the allocation: a collection may move it)
    lda SCR1
    ldx #INDEX
    jsr add16
    lda CNT
    jsr copy_str
    lda CNT
    jmp str_made

; --- two more from eval.asm, which is full ---

; the name VARNAM at (PTRA); Y = 1
put_name:
    ldy #0
    lda VARNAM
    sta (PTRA),y
    iny
    lda VARNAM+1
    sta (PTRA),y
    rts

; INDEX = the address in the descriptor at $64/$65; Y = 1
str_ptr:
    ldy #2
    lda ($64),y
    sta INDEX+1
    dey
    lda ($64),y
    sta INDEX
    rts
