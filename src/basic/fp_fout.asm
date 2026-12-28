; FOUT ($BDDD): FAC as BASIC prints it, at $0100, ending in 0: a space or
; minus, then up to nine significant digits, in E notation outside
; 0.01 .. 999999999. Returns A/Y = $0100. Programs call $BDDF with Y set:
; the sign goes to $00FF+Y and the digits follow it (Y = 0: no sign in the
; text at $0100). Both entries are at the stock addresses.
;
; The steps: scale the number by powers of ten until it has nine digits before
; the point (FODEXP counts them), round to an integer, take out the nine
; digits by subtracting powers of ten, drop trailing zeros, and lay the digits
; out in one of three forms: 123.4, .0123 or 1.23E+15.
fp_fouty:
    lda #$20                ; a space
    ldx FACSGN
    bpl fo_sign
    lda #$2D                ; -
fo_sign:
    sta $00FF,y              ; (FOBUF - 1 + Y)
    sty FOIDX               ; the digits go on from here
    lda FACEXP
    bne fo_nz
    lda #$30                ; zero is just "0"
    jsr fo_put              ; 0-255, unsigned
    jmp fo_end
fo_nz:
    lda #0
    sta FACSGN              ; from here on the number is positive
    sta FODEXP              ; no scaling so far
    lda #<fc_one            ; below 1: times 10^9 first
    ldy #>fc_one
    jsr fp_cmpmem
    bpl fo_up               ; at least 1
    lda #<fc_e9
    ldy #>fc_e9
    jsr fp_mulmem
    lda #$F7                ; -9
    sta FODEXP
fo_up:
    lda #<fc_lo             ; up past 99999999.9
    ldy #>fc_lo
    jsr fp_cmpmem
    beq fo_mul
    bpl fo_down             ; more: large enough
fo_mul:
    jsr fp_mul10            ; not nine digits yet: * 10
    dec FODEXP              ; the decimal exponent goes down
    jmp fo_up
fo_down:
    lda #<fc_hi             ; down to 999999999.5 or less
    ldy #>fc_hi             ; high byte
    jsr fp_cmpmem           ; compare FAC with it
    bmi fo_round            ; less
    beq fo_round            ; equal
    jsr fp_div10            ; too large: / 10
    inc FODEXP              ; the decimal exponent goes up
    jmp fo_down
fo_round:
    jsr fp_addhalf          ; + 0.5, then cut off
    jsr fp_qint             ; nine digits (or exactly 10^9)
    ldx #3                  ; four bytes
fo_e9:
    lda $62,x               ; compare with 10^9
    cmp fc_int9,x
    bne fo_digits           ; it is not
    dex
    bpl fo_e9
    ldx #3                  ; 10^9: 10^8 and one place more
fo_e8:
    lda fc_int8,x           ; the bytes of 10^8
    sta $62,x               ; instead
    dex
    bpl fo_e8
    inc FODEXP              ; the exponent goes up for it
fo_digits:
    ldx #0                  ; FPCNT: digit; Y: last byte of the power of ten
    ldy #3                  ; Y runs through fc_pow, four bytes each
fo_dig:
    lda #$2F                ; "0" - 1, since INC comes first
    sta FODIG,x
    stx FPCNT
fo_sub:
    ldx FPCNT
    inc FODIG,x             ; count one subtraction
    ldx #3
    sec
fo_sl:                      ; $62-$65 -= the power
    lda $62,x               ; the last byte first
    sbc fc_pow,y            ; with the borrow
    sta $62,x               ; the difference
    dey                     ; the next higher byte
    dex
    bpl fo_sl               ; four bytes
    iny                     ; Y back to the last byte of the power
    iny
    iny
    iny
    bcs fo_sub              ; no borrow: take it off again
    ldx #3                  ; one too many: add it back
fo_al:
    lda $62,x               ; (C clear from the borrow)
    adc fc_pow,y            ; with the carry
    sta $62,x               ; the remainder as it was
    dey
    dex
    bpl fo_al               ; four bytes
    tya                     ; the next power (C set: the add carried out)
    adc #7                  ; - 4 + 7 + 1
    tay
    ldx FPCNT
    inx                     ; the next digit
    cpx #9
    bne fo_dig
    ldx #8                  ; FOEXP: index of the last digit that is not 0
fo_trim:
    lda FODIG,x             ; the last digits
    cmp #$30                ; "0"
    bne fo_trimmed          ; no: this is the last that counts
    dex                     ; one to the left
    bne fo_trim             ; the first one stays in any case
fo_trimmed:
    stx FOEXP
    lda FODEXP              ; decimal exponent of the first digit
    clc                     ; nine digits before the point: 10^8 comes
    adc #8                  ; first
    sta FODEXP
    bmi fo_small            ; below 1
    cmp #9                  ; from 10^9 on
    bcs fo_sci
    ldx #0                  ; 0..8: digits, the point after digit FODEXP
fo_int:
    lda FODIG,x             ; the digit at X
    cpx FOEXP               ; the last that counts?
    beq fo_intd             ; it is
    bcc fo_intd             ; before it
    lda #$30                ; past the last digit: zeros up to the point
fo_intd:
    jsr fo_put
    cpx FODEXP              ; the units digit?
    beq fo_intdone
    inx
    bne fo_int
fo_intdone:
    cpx FOEXP               ; any digits left after it?
    bcs fo_end
    inx
    jsr fo_frac
    beq fo_end              ; (always)
fo_small:
    cmp #$FE                ; -1, -2: a point, zeros, the digits
    bcc fo_sci              ; smaller than .01
    lda #$2E                ; the point first: BASIC writes no 0 before
    jsr fo_put
    ldx FODEXP
fo_zeros:
    inx                     ; -1: no zeros, -2: one zero
    beq fo_alld             ; that was the last one
    lda #$30                ; "0"
    jsr fo_put              ; into the text
    jmp fo_zeros
fo_alld:
    ldx #0                  ; X = 0: all digits up to the last
    jsr fo_fracd
    beq fo_end              ; (always)
fo_frac:                    ; ".": digits X .. FOEXP; returns Z set
    lda #$2E                ; "."
    jsr fo_put
fo_fracd:
    lda FODIG,x             ; the next digit
    jsr fo_put              ; into the text
    cpx FOEXP               ; up to the last digit that counts
    beq fo_fret
    inx                     ; the next one
    bne fo_fracd
fo_fret:
    rts
fo_sci:                     ; d[.ddd]E+nn / E-nn
    lda FODIG               ; the first digit
    jsr fo_put
    ldx #0
    cpx FOEXP               ; only one digit: no point
    beq fo_exp
    inx
    jsr fo_frac             ; (FOEXP is not 0: it ends at the last digit)
fo_exp:
    lda #$45                ; E
    jsr fo_put
    ldy #$2B                ; +
    lda FODEXP
    bpl fo_esign
    eor #$FF                ; |exponent|
    clc
    adc #1
    ldy #$2D                ; -
fo_esign:
    pha                     ; keep the exponent
    tya                     ; the sign
    jsr fo_put              ; into the text
    pla                     ; the exponent again
    ldx #$2F                ; "0" - 1
fo_etens:
    inx                     ; count the tens
    sec
    sbc #10
    bcs fo_etens
    adc #$3A                ; A = the units, as a digit
    pha
    txa                     ; the tens first
    jsr fo_put
    pla
    jsr fo_put
fo_end:
    lda #0                  ; the 0 that ends the text
    jsr fo_put
    lda #<FOBUF
    ldy #>FOBUF
    rts

; FOBUF[FOIDX++] = A
fo_put:
    sty FPTMP               ; Y is kept
    ldy FOIDX               ; where the text goes on
    sta FOBUF,y             ; the character
    inc FOIDX               ; one further
    ldy FPTMP               ; Y as it was
    rts
