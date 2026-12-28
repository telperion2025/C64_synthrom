; String functions: STR$, VAL, ASC, CHR$, LEFT$, RIGHT$, MID$.

; VAL(s$): the number at the start of s$ (0 when none), read as FIN reads
; program text: the byte after the string is 0 while it is read
fn_val:
    jsr str_free            ; A = length, INDEX = the text
fn_vals:                    ; ($B7B5) A = length, the text at INDEX
    tay                     ; Y = the offset of the byte behind it
    lda (INDEX),y
    pha                     ; the byte after the string, and its address
    lda #0
    sta (INDEX),y           ; a 0 there ends the number
    sta VALTYP              ; the result is a number
    tya                     ; INDEX + length
    clc
    adc INDEX
    pha                     ; 0-255, unsigned
    lda INDEX+1
    adc #0
    pha
    lda TXTPTR              ; TXTPTR is needed for the string now
    pha                     ; keep it: low byte
    lda TXTPTR+1            ; high byte
    pha
    ldx INDEX               ; the string's text
    ldy INDEX+1
    stx TXTPTR              ; becomes the text to read
    sty TXTPTR+1
    jsr CHRGOT              ; (skips spaces, as CHRGET does)
    jsr fp_fin              ; the number into FAC
    pla                     ; TXTPTR as it was
    sta TXTPTR+1
    pla
    sta TXTPTR
    pla                     ; INDEX2 = the byte behind the string
    sta INDEX2+1
    pla
    sta INDEX2
    pla                     ; put it back
    ldy #0
    sta (INDEX2),y
    rts

; ASC(s$): the first character's code
fn_asc:
    jsr str_free
    beq fa_illq             ; an empty string has none
    ldy #0
    lda (INDEX),y           ; the first character
    jmp fac_byte            ; as a number
fa_illq:
    jmp illq_err            ; ?ILLEGAL QUANTITY

; LEFT$(s$,n)  RIGHT$(s$,n)  MID$(s$,p[,n]): the first argument is
; evaluated, TXTPTR on the comma after it
fn_left:
    lda #0                  ; which one: 0
    .byte $2C               ; (BIT abs: skips the next LDA)
fn_right:
    lda #1                  ; 1
    .byte $2C
fn_mid:
    lda #2                  ; 2
    pha
    lda $65                 ; the descriptor of the string
    pha
    lda $64
    pha
    jsr com_byte            ; the comma and a number into X
    txa
    pha
    ldx #$FF                ; MID$ without a length: the rest
    jsr lsv_comma           ; a second number?
    bne ss_close
    jsr getbyt
ss_close:
    stx CNT                 ; the length asked for
    jsr chkcls              ; )
    pla
    sta SCR1                ; n, or MID$'s position
    pla
    sta $64                 ; the descriptor's address
    pla                     ; high byte
    sta $65
    ldy #0                  ; its first byte
    lda ($64),y             ; is the length
    sta SCR2                ; the string's length
    pla                     ; which one
    beq ss_left             ; LEFT$
    lsr a                   ; bit 0: 1 = RIGHT$
    bcs ss_right
    ldx SCR1                ; MID$: from p - 1; p = 0: ?ILLEGAL QUANTITY
    beq fa_illq
    dex                     ; count from 0
    lda CNT                 ; the length asked for
    bcc ss_go               ; (always: C clear from the LSR)
ss_left:
    lda SCR1                ; LEFT$: n characters from the first
    ldx #0
    beq ss_go               ; (always)
ss_right:
    lda SCR2                ; RIGHT$: from len - n (0 if n is larger)
    sbc SCR1                ; (C set from the LSR)
    bcs ss_rs
    lda #0                  ; longer than the string: all of it
ss_rs:
    tax                     ; the first character
    lda SCR1                ; n characters
; X = the first character (from 0), A = the length asked for; cut short
; at the end of the string
ss_go:
    sta CNT                 ; length
    stx SCR1                ; first character
    lda SCR2                ; how many there are from there on
    sec
    sbc SCR1
    bcs ss_g1
    lda #0                  ; it starts past the end: none
ss_g1:
    cmp CNT                 ; not more than that
    bcs ss_g2
    sta CNT
ss_g2:
    lda CNT
    jsr str_alloc           ; FRESPC = room for the result
    jsr str_free            ; (after the allocation: a collection may move it)
    lda SCR1                ; INDEX = the first character wanted
    ldx #INDEX              ; INDEX + the number skipped
    jsr add16               ; a 16-bit sum
    lda CNT                 ; as many characters
    jsr copy_str            ; into the new string
    lda CNT                 ; A = the new length
    jmp str_made            ; its descriptor

; --- two more from eval.asm, which is full ---

; the name VARNAM at (PTRA); Y = 1
put_name:
    ldy #0
    lda VARNAM              ; the first character
    sta (PTRA),y
    iny                     ; the second place
    lda VARNAM+1            ; the second character
    sta (PTRA),y
    rts

; INDEX = the address in the descriptor at $64/$65; Y = 1
str_ptr:
    ldy #2                  ; high byte
    lda ($64),y
    sta INDEX+1
    dey
    lda ($64),y             ; low byte
    sta INDEX
    rts
