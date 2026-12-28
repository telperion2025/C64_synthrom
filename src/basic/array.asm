; Arrays and DIM.
;
; An array in [ARYTAB, STREND): its name (two bytes, coded as a simple
; variable's), its total size (two bytes, low first), the number of
; dimensions, the size of each dimension (two bytes, high first; the last
; subscript's first), then the elements with the first subscript varying
; fastest: 5 bytes each (float), 2 (integer, high first) or 3 (string
; descriptor). An array used before any DIM gets 11 elements (0-10) in each
; dimension it is used with.

ar_illq:
    jmp illq_err            ; ?ILLEGAL QUANTITY

; on the "(" after a name: evaluate the subscripts and find the array,
; making it when it is new; VARPNT = the element (ary_dim: DIM makes the
; array and nothing else). VALTYP, INTFLG and VARNAM survive.
ary_dim:
    lda #$80                ; AFLAG for DIM
    .byte $2C               ; (BIT abs: skips the LDA)
ary_get:
    lda #0                  ; AFLAG for ordinary use
    tax
; A subscript is an expression, which may use other arrays and so come through
; here again. So everything about this array waits on the stack.
    lda VARNAM              ; its name
    pha
    lda VARNAM+1
    pha
    lda VALTYP              ; string or number
    pha
    lda INTFLG              ; integer or not
    pha
    txa                     ; the DIM flag
    pha
    lda #0
    pha                     ; subscripts so far (on top)
; One subscript: 0 to 32767, pushed low byte first.
ar_sub:
    jsr CHRGET              ; past the "(" or the comma
    jsr frmnum
    jsr facint16            ; A high, Y low
    cmp #$80                ; negative
    bcs ar_illq
    sta SCR1                ; A is needed for the count
    pla                     ; the count from the top of the stack
    tax
    tya                     ; low byte
    pha
    lda SCR1                ; high byte
    pha
    inx                     ; one more
    txa
    pha
    jsr CHRGOT
    cmp #$2C                ; another one after a comma?
    beq ar_sub
    jsr chkcls              ; no: the ")" has to be there
    pla                     ; the number of subscripts
    sta ANDIM
    asl a
    sta A2N                 ; bytes of subscripts
    tsx                     ; INDEX: the subscripts, last one first, each
    inx                     ; high byte first (the dimension sizes' layout)
    stx INDEX               ; $0100 + SP + 1
    lda #1
    sta INDEX+1
    txa
    clc                     ; skip the subscripts: X now points at the
    adc A2N                 ; five bytes saved above
    tax
    lda $0100,x             ; the DIM flag
    sta AFLAG
    lda $0101,x             ; the integer flag
    sta INTFLG
    lda $0102,x             ; string or number
    sta VALTYP
    lda $0103,x             ; the name's second character
    sta VARNAM+1
    lda $0104,x             ; and its first
    sta VARNAM
    lda #5                  ; element size
    bit VALTYP
    bpl ar_esz              ; a number
    lda #3                  ; a string descriptor
ar_esz:
    bit INTFLG
    bpl ar_esz2
    lda #2                  ; an integer
ar_esz2:
    sta ESIZE
    jmp ar_search           ; (a routine cut in two finds room more easily)
; Look for the array by its name.
ar_search:
    lda ARYTAB
    ldx ARYTAB+1
ar_find:
    sta PTRA                ; PTRA = this array
    stx PTRA+1
    cpx STREND+1            ; at the end of the arrays?
    bne ar_cmp
    cmp STREND
    bne ar_cmp
    jmp ar_new              ; it is a new one
ar_cmp:
    ldy #0                  ; the first character
    lda (PTRA),y            ; of this array
    cmp VARNAM
    bne ar_next             ; another array
    iny
    lda (PTRA),y            ; and the second
    cmp VARNAM+1
    beq ar_found            ; the name fits
ar_next:
    ldy #2                  ; its size, at +2/+3, leads to the next one
    lda (PTRA),y            ; low byte of the size
    clc
    adc PTRA                ; + where this one starts
    pha                     ; keep it
    iny
    lda (PTRA),y            ; high byte
    adc PTRA+1              ; with the carry
    tax                     ; A/X: the next array
    pla
    bcc ar_find             ; (always: no carry out of the high byte)
ar_found:
    ldx #ERR_REDIM          ; DIM of an array there is already
    bit AFLAG
    bmi ar_err              ; ?REDIM'D ARRAY
    ldy #4
    lda (PTRA),y            ; the number of dimensions must agree
    cmp ANDIM
    beq ar_elem
ar_bad:
    ldx #ERR_BADSUB         ; ?BAD SUBSCRIPT
ar_err:
    jmp basic_error

; the element: offset = ((s_n) * d_n-1 + s_n-1) ... * d_1 + s_1
; The subscripts are taken last one first, as the sizes are stored: offset =
; offset * size + subscript.
ar_elem:
    jsr ar_dims             ; PTRB = the sizes
    lda #0
    sta ARES                ; the offset so far
    sta ARES+1
    tay                     ; Y = 0
ae_loop:
    lda (PTRB),y            ; the dimension's size
    sta AM2+1               ; high byte first
    iny
    lda (PTRB),y
    sta AM2
    lda (INDEX),y           ; the subscript must be below it
    cmp AM2
    dey
    lda (INDEX),y
    sbc AM2+1
    bcs ar_bad              ; too large: ?BAD SUBSCRIPT
    jsr ar_mul              ; offset * size
    iny
    lda (INDEX),y           ; + the subscript
    adc ARES                ; (C clear)
    sta ARES                ; low byte of the index so far
    dey                     ; the high byte is stored first
    lda (INDEX),y           ; of the subscript
    adc ARES+1              ; with the carry
    sta ARES+1
    iny                     ; the next dimension
    iny
    cpy A2N
    bne ae_loop
    jsr ar_mulsz            ; elements to bytes
    tya                     ; VARPNT = PTRB + 2n + offset
    ldx #PTRB
    jsr add16               ; PTRB = the first element
    lda ARES                ; the element's offset
    clc
    adc PTRB                ; + the first element
    sta VARPNT              ; = where the element is
    lda ARES+1              ; high bytes
    adc PTRB+1              ; with the carry
    sta VARPNT+1
ar_drop:                    ; drop the subscripts and the five saved bytes
    tsx
    txa
    clc
    adc A2N                 ; 2 bytes per subscript (C stays clear)
    adc #5
    tax
    txs                     ; the stack as it was before the subscripts
    rts
; a new array at STREND: the element count first, then the room for it
ar_new:
    lda #1                  ; the count starts at 1
    sta ARES
    ldy #0
    sty ARES+1
an_count:
    jsr ar_dsize            ; AM2 = the size of this dimension
    jsr ar_mul              ; the count times that
    iny                     ; the next one
    iny
    cpy A2N
    bne an_count
    jsr ar_mulsz              ; bytes: elements * size + header
    lda A2N
    adc #5                  ; (C clear from ar_mul)
    adc ARES
    sta ARES
    bcc an_sz
    inc ARES+1
    beq ar_oom              ; more than 64K
an_sz:
    clc
    adc PTRA                ; INDEX2 = the end of the new array
    sta INDEX2
    lda ARES+1
    adc PTRA+1
    sta INDEX2+1
    bcs ar_oom              ; past $FFFF
    jsr room_check          ; (a collection keeps PTRA and INDEX)
    jsr put_name            ; the header: the name,
    iny
    lda ARES                ; the size of the whole,
    sta (PTRA),y            ; at +2
    iny
    lda ARES+1              ; high byte
    sta (PTRA),y            ; at +3
    iny
    lda ANDIM               ; the number of dimensions,
    sta (PTRA),y
    jsr ar_dims             ; PTRB = PTRA + 5
    ldy #0
an_dims:
    jsr ar_dsize            ; and the size of each
    lda AM2+1
    sta (PTRB),y            ; high byte first
    iny
    lda AM2                 ; low byte
    sta (PTRB),y            ; behind it
    iny                     ; the next place
    cpy A2N                 ; all dimensions stored?
    bne an_dims
    tya                     ; A = Y = their bytes
    ldx #PTRB
    jsr add16               ; PTRB = the first element
an_zero:                    ; elements all zero
    lda PTRB                ; up to the end of the array
    cmp INDEX2              ; low bytes first
    bne an_z                ; not there yet
    lda PTRB+1              ; high bytes
    cmp INDEX2+1
    beq an_done             ; all of it is 0
an_z:
    lda #0
    tay                     ; Y = 0
    sta (PTRB),y            ; one byte
    ldx #PTRB               ; the next byte
    jsr inc16
    bne an_zero             ; (always: inc16 leaves Z clear here)
an_done:
    lda INDEX2              ; the arrays end here now
    sta STREND
    lda INDEX2+1
    sta STREND+1
    bit AFLAG               ; bit 7: called from DIM
    bpl ar_elem2
    jmp ar_drop             ; DIM: nothing more
ar_elem2:
    jmp ar_elem             ; the element asked for
ar_oom:
    jmp out_of_mem

; PTRB = PTRA + 5: the dimension sizes
ar_dims:
    lda PTRA                ; this array
    clc
    adc #5                  ; + 5
    sta PTRB                ; low byte
    lda PTRA+1              ; high byte
    adc #0                  ; with the carry
    sta PTRB+1
    rts

; AM2 = the size of the dimension whose subscript is at (INDEX),y: the
; subscript + 1 for DIM, else 11
ar_dsize:
    lda #0
    sta AM2+1
    lda #11                 ; 0 to 10
    bit AFLAG
    bpl ads_set             ; not DIM
    lda (INDEX),y           ; high byte
    sta AM2+1
    iny
    lda (INDEX),y           ; low byte
    dey
    clc
    adc #1                  ; + 1, because subscripts start at 0
    bcc ads_set             ; no carry
    inc AM2+1               ; high byte
ads_set:
    sta AM2                 ; the size of this dimension
    rts

; ARES = ARES * AM2 (16 bits); ?OUT OF MEMORY when it does not fit.
; Keeps Y; returns C clear.
ar_mulsz:                   ; ARES = ARES * ESIZE
    lda ESIZE
    sta AM2
    lda #0                  ; (size: 2, 3 or 5)
    sta AM2+1
; Binary multiplication, highest bit first: double the result, and add ARES's
; old value wherever AM2 has a 1.
ar_mul:
    lda ARES                ; AM1 = one factor
    sta AM1
    lda ARES+1
    sta AM1+1
    lda #0                  ; the result starts at 0
    sta ARES
    sta ARES+1
    ldx #16                 ; 16 bits
am_loop:
    asl ARES
    rol ARES+1
    bcs ar_oom              ; past 16 bits
    asl AM2                 ; the next bit of AM2
    rol AM2+1
    bcc am_next             ; 0: nothing to add
    clc
    lda ARES                ; the result
    adc AM1                 ; + the shifted factor
    sta ARES                ; low byte
    lda ARES+1              ; high bytes
    adc AM1+1               ; with the carry
    sta ARES+1
    bcs ar_oom              ; past 16 bits
am_next:
    dex
    bne am_loop
    rts
