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
    jmp illq_err

; on the "(" after a name: evaluate the subscripts and find the array,
; making it when it is new; VARPNT = the element (ary_dim: DIM makes the
; array and nothing else). VALTYP, INTFLG and VARNAM survive.
ary_dim:
    lda #$80
    .byte $2C
ary_get:
    lda #0
    tax
    lda VARNAM
    pha
    lda VARNAM+1
    pha
    lda VALTYP
    pha
    lda INTFLG
    pha
    txa
    pha
    lda #0
    pha                     ; subscripts so far (on top)
ar_sub:
    jsr CHRGET
    jsr frmnum
    jsr facint16            ; A high, Y low
    cmp #$80
    bcs ar_illq
    sta SCR1
    pla
    tax
    tya
    pha
    lda SCR1
    pha
    inx
    txa
    pha
    jsr CHRGOT
    cmp #$2C
    beq ar_sub
    jsr chkcls
    pla
    sta ANDIM
    asl a
    sta A2N                 ; bytes of subscripts
    tsx                     ; INDEX: the subscripts, last one first, each
    inx                     ; high byte first (the dimension sizes' layout)
    stx INDEX
    lda #1
    sta INDEX+1
    txa
    clc
    adc A2N
    tax
    lda $0100,x
    sta AFLAG
    lda $0101,x
    sta INTFLG
    lda $0102,x
    sta VALTYP
    lda $0103,x
    sta VARNAM+1
    lda $0104,x
    sta VARNAM
    lda #5                  ; element size
    bit VALTYP
    bpl ar_esz
    lda #3
ar_esz:
    bit INTFLG
    bpl ar_esz2
    lda #2
ar_esz2:
    sta ESIZE
    lda ARYTAB
    ldx ARYTAB+1
ar_find:
    sta PTRA
    stx PTRA+1
    cpx STREND+1
    bne ar_cmp
    cmp STREND
    bne ar_cmp
    jmp ar_new
ar_cmp:
    ldy #0
    lda (PTRA),y
    cmp VARNAM
    bne ar_next
    iny
    lda (PTRA),y
    cmp VARNAM+1
    beq ar_found
ar_next:
    ldy #2
    lda (PTRA),y
    clc
    adc PTRA
    pha
    iny
    lda (PTRA),y
    adc PTRA+1
    tax
    pla
    bcc ar_find             ; (always: no carry out of the high byte)
ar_found:
    ldx #ERR_REDIM
    bit AFLAG
    bmi ar_err
    ldy #4
    lda (PTRA),y
    cmp ANDIM
    beq ar_elem
ar_bad:
    ldx #ERR_BADSUB
ar_err:
    jmp basic_error

; the element: offset = ((s_n) * d_n-1 + s_n-1) ... * d_1 + s_1
ar_elem:
    jsr ar_dims
    lda #0
    sta ARES
    sta ARES+1
    tay
ae_loop:
    lda (PTRB),y            ; the dimension's size
    sta AM2+1
    iny
    lda (PTRB),y
    sta AM2
    lda (INDEX),y           ; the subscript must be below it
    cmp AM2
    dey
    lda (INDEX),y
    sbc AM2+1
    bcs ar_bad
    jsr ar_mul
    iny
    lda (INDEX),y
    adc ARES                ; (C clear)
    sta ARES
    dey
    lda (INDEX),y
    adc ARES+1
    sta ARES+1
    iny
    iny
    cpy A2N
    bne ae_loop
    jsr ar_mulsz
    tya                     ; VARPNT = PTRB + 2n + offset
    clc
    adc PTRB
    sta VARPNT
    lda PTRB+1
    adc #0
    sta VARPNT+1
    lda ARES
    clc
    adc VARPNT
    sta VARPNT
    lda ARES+1
    adc VARPNT+1
    sta VARPNT+1
ar_drop:                    ; drop the subscripts and the five saved bytes
    tsx
    txa
    clc
    adc A2N
    adc #5
    tax
    txs
    rts
; a new array at STREND: the element count first, then the room for it
ar_new:
    lda #1
    sta ARES
    ldy #0
    sty ARES+1
an_count:
    jsr ar_dsize
    jsr ar_mul
    iny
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
    beq ar_oom
an_sz:
    clc
    adc PTRA
    sta INDEX2
    lda ARES+1
    adc PTRA+1
    sta INDEX2+1
    bcs ar_oom
    jsr room_check          ; (a collection keeps PTRA and INDEX)
    jsr put_name
    iny
    lda ARES
    sta (PTRA),y
    iny
    lda ARES+1
    sta (PTRA),y
    iny
    lda ANDIM
    sta (PTRA),y
    jsr ar_dims             ; PTRB = PTRA + 5
    ldy #0
an_dims:
    jsr ar_dsize
    lda AM2+1
    sta (PTRB),y
    iny
    lda AM2
    sta (PTRB),y
    iny
    cpy A2N
    bne an_dims
    tya
    ldx #PTRB
    jsr add16
an_zero:                    ; elements all zero
    lda PTRB
    cmp INDEX2
    bne an_z
    lda PTRB+1
    cmp INDEX2+1
    beq an_done
an_z:
    lda #0
    tay
    sta (PTRB),y
    ldx #PTRB
    jsr inc16
    bne an_zero             ; (always: inc16 leaves Z clear here)
an_done:
    lda INDEX2
    sta STREND
    lda INDEX2+1
    sta STREND+1
    bit AFLAG
    bpl ar_elem2
    jmp ar_drop             ; DIM: nothing more
ar_elem2:
    jmp ar_elem
ar_oom:
    jmp out_of_mem

; PTRB = PTRA + 5: the dimension sizes
ar_dims:
    lda PTRA
    clc
    adc #5
    sta PTRB
    lda PTRA+1
    adc #0
    sta PTRB+1
    rts

; AM2 = the size of the dimension whose subscript is at (INDEX),y: the
; subscript + 1 for DIM, else 11
ar_dsize:
    lda #0
    sta AM2+1
    lda #11
    bit AFLAG
    bpl ads_set
    lda (INDEX),y
    sta AM2+1
    iny
    lda (INDEX),y
    dey
    clc
    adc #1
    bcc ads_set
    inc AM2+1
ads_set:
    sta AM2
    rts

; ARES = ARES * AM2 (16 bits); ?OUT OF MEMORY when it does not fit.
; Keeps Y; returns C clear.
ar_mulsz:                   ; ARES = ARES * ESIZE
    lda ESIZE
    sta AM2
    lda #0
    sta AM2+1
ar_mul:
    lda ARES
    sta AM1
    lda ARES+1
    sta AM1+1
    lda #0
    sta ARES
    sta ARES+1
    ldx #16
am_loop:
    asl ARES
    rol ARES+1
    bcs ar_oom
    asl AM2
    rol AM2+1
    bcc am_next
    clc
    lda ARES
    adc AM1
    sta ARES
    lda ARES+1
    adc AM1+1
    sta ARES+1
    bcs ar_oom
am_next:
    dex
    bne am_loop
    rts

; DIM name(size[,size...])[,name(...)...]
do_dim:
    jsr parse_name
    jsr CHRGOT
    cmp #$28
    bne dd_syn
    jsr ary_dim
    jsr CHRGOT
    cmp #$2C
    bne dd_done
    jsr CHRGET
    jmp do_dim
dd_syn:
    jmp syntax_err
dd_done:
    rts
