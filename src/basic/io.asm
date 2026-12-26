; LOAD, SAVE, VERIFY, SYS, POKE, WAIT, USR, TI$, the string garbage
; collector, STROUT and LINPRT.

; --- LOAD / SAVE / VERIFY ["name"[,device[,secondary]]] ---------------------------
; Device 1 (tape) when none is given. The KERNAL prints its own messages
; (SEARCHING, FOUND, LOADING ...) after READY., until RUN.
do_load:
    lda #0
    .byte $2C
do_verify:
    lda #1
    .byte $2C
do_save:
    lda #2
    sta LSVTOK
    jsr lsv_params
    lda LSVTOK
    cmp #2
    beq lsv_save
lsv_mem:
    ldx TXTTAB
    ldy TXTTAB+1
    jsr $FFD5
lsv_loaded:                 ; ($E17A)
    bcs lsv_ioe
    stx PTRA                ; the end of what came in
    sty PTRA+1
    jsr $FFB7
    and #$BF
    beq lsv_ok
    ldx #ERR_LOAD
    lda LSVTOK
    beq lsv_e
    dex                     ; (ERR_VERIFY)
    bne lsv_e
lsv_ok:
    lda LSVTOK
    bne lsv_verified
    ldx TXTPTR+1            ; typed in, so that the text is in the input buffer?
    cpx #2                  ; (Aquanaut's loader comes back only if it is not)
    bne lsv_prog
    lda PTRA                ; direct mode: the program ends where the data did
    sta VARTAB
    lda PTRA+1
    sta VARTAB+1
    jmp load_ready
lsv_prog:                   ; in a program: run the new one from its start,
    jsr relink              ; variables kept, DATA from its first
    jsr run_reset
    jmp stk_restore
lsv_verified:
    ldx CURLIN+1
    inx
    bne lsv_done
    lda #<lsv_oktext
    ldy #>lsv_oktext
    jmp strout
lsv_save:
    lda #TXTTAB
    ldx VARTAB
    ldy VARTAB+1
    jsr $FFD8
    bcs lsv_ioe
lsv_done:
    rts
lsv_ioe:                    ; A = KERNAL error number
    jmp io_err
lsv_e:
    jmp basic_error

lsv_run:                    ; ($E16F) LOAD, the parameters set, $0A = 0 (1 VERIFY)
    lda $0A
    sta LSVTOK
    jmp lsv_mem
; the statement's name, device and secondary address to SETNAM and SETLFS
; ($E1D4: tape loaders that replace LOAD call this and lsv_loaded)
lsv_params:
    ldx #1
    stx LSVDEV
    dex
    stx LSVSA
    txa
    jsr $FFBD               ; SETNAM: no name yet (A = 0)
    jsr CHRGOT
    beq lsv_go
    jsr frm_nam
    jsr lsv_devsa
lsv_go:
    lda #0
    ldx LSVDEV
    ldy LSVSA
    jsr $FFBA               ; SETLFS
    rts

; [,device[,secondary]] -> LSVDEV, LSVSA; Z set when one more comma follows
lsv_devsa:
    jsr lsv_comma
    bne lc_no
    jsr getbyt
    stx LSVDEV
    jsr lsv_comma
    bne lc_no
    jsr getbyt
    stx LSVSA               ; (on into lsv_comma)
; Z set when a comma follows (and TXTPTR goes past it)
lsv_comma:
    jsr CHRGOT
    cmp #$2C
    bne lc_no
    jsr CHRGET
    lda #0
lc_no:
    rts

; --- TI$ --------------------------------------------------------------------------
; TI$ as a value: the jiffy clock as "hhmmss" in a new temporary string
ti_term:
    lda #6
    jsr str_alloc
    jsr $FFDE               ; RDTIM: A low, X middle, Y high
    jsr ti_digits
    lda #6
    jmp str_made

; GETTI ($BE68, compiled BASIC's TI$): the six digits of the clock that
; TI to FAC ($AF84) left in $63-$65, at $00FF, ending in 0
e_getti:
    lda #$FF
    sta FRESPC
    lda #0
    sta FRESPC+1
    lda $65
    ldx $64
    ldy $63
    jsr ti_digits           ; (Y = 6)
    lda #0
    sta (FRESPC),y
    rts

; the clock in A (low) X Y as HHMMSS at (FRESPC): for each digit its unit
; is taken off until that goes below 0, then put back once
ti_digits:
    sta M5A0
    stx M5A1
    sty M5A2
    ldy #0
td_digit:
    ldx #$2F
td_sub:
    inx
    lda M5A0
    sec
    sbc ti_lo,y
    sta M5A0
    lda M5A1
    sbc ti_mid,y
    sta M5A1
    lda M5A2
    sbc ti_hi,y
    sta M5A2
    bcs td_sub
    jsr ti_add
    txa
    sta (FRESPC),y
    iny
    cpy #6
    bne td_digit
    rts

; M5A0..M5A2 += the unit of digit Y; X and Y kept
ti_add:
    clc
    lda M5A0
    adc ti_lo,y
    sta M5A0
    lda M5A1
    adc ti_mid,y
    sta M5A1
    lda M5A2
    adc ti_hi,y
    sta M5A2
    rts
; jiffies in 10 hours, 1 hour, 10 minutes, 1 minute, 10 seconds, 1 second
ti_lo:
    .byte $80,$C0,$A0,$10,$58,$3C
ti_mid:
    .byte $F5,$4B,$8C,$0E,$02,$00
ti_hi:
    .byte $20,$03,$00,$00,$00,$00

; --- garbage collection ---------------------------------------------------------
; Move every string still in use (descriptors in simple variables, string
; arrays and the temporaries) up against MEMSIZ, highest first; FRETOP ends below them.
; Keeps INDEX, INDEX2, PTRA and PTRB for the caller.
gc:
    ldx #3
gc_save:
    lda INDEX,x
    pha
    lda PTRA,x
    pha
    dex
    bpl gc_save
    lda MEMSIZ              ; INDEX2: the bottom of the strings moved so far
    sta INDEX2
    lda MEMSIZ+1
    sta INDEX2+1
gc_pass:
    lda #0
    sta INDEX               ; INDEX: the highest string still to move
    sta INDEX+1
    sta PTRB+1              ; PTRB: its descriptor (high 0: none)
    sta PTRA+1
    lda #TEMPST
    sta PTRA
gc_temp:
    lda PTRA
    cmp TEMPPT
    beq gc_vars
    ldy #0
    jsr gc_desc
    lda PTRA
    clc
    adc #3
    sta PTRA
    bne gc_temp
gc_vars:
    lda VARTAB
    ldx VARTAB+1
gc_var:
    sta PTRA
    stx PTRA+1
    cpx ARYTAB+1
    bne gc_v1
    cmp ARYTAB
    beq gc_arys
gc_v1:
    ldy #0
    lda (PTRA),y
    bmi gc_vnext            ; integer (or function)
    iny
    lda (PTRA),y
    bpl gc_vnext            ; float
    iny
    jsr gc_desc
gc_vnext:
    ldx PTRA+1
    lda PTRA
    clc
    adc #7
    bcc gc_var
    inx
    bne gc_var
gc_arys:                    ; PTRA: the first array
    lda PTRA
    cmp STREND
    lda PTRA+1
    sbc STREND+1
    bcs gc_move
    ldy #2                  ; GCEND: the end of this array
    lda (PTRA),y
    adc PTRA                ; (C clear)
    sta GCEND
    iny
    lda (PTRA),y
    adc PTRA+1
    sta GCEND+1
    ldy #0
    lda (PTRA),y
    bmi gc_anext            ; integer
    iny
    lda (PTRA),y
    bpl gc_anext            ; float
    ldy #4                  ; strings: past the dimension sizes
    lda (PTRA),y
    asl a
    adc #5
    ldx #PTRA
    jsr add16
gc_aelem:
    lda PTRA
    cmp GCEND
    bne gc_ae
    lda PTRA+1
    cmp GCEND+1
    beq gc_anext
gc_ae:
    ldy #0
    jsr gc_desc
    lda #3
    ldx #PTRA
    jsr add16
    jmp gc_aelem
gc_anext:
    lda GCEND
    sta PTRA
    lda GCEND+1
    sta PTRA+1
    bne gc_arys             ; (always)
gc_move:
    lda PTRB+1
    beq gc_done
    ldy #0
    lda (PTRB),y
    sta GCLEN
    lda INDEX2
    sec
    sbc GCLEN
    sta INDEX2
    bcs gc_m1
    dec INDEX2+1
gc_m1:
    ldy GCLEN
gc_copy:
    dey
    lda (INDEX),y
    sta (INDEX2),y
    tya
    bne gc_copy
    ldy #1
    lda INDEX2
    sta (PTRB),y
    iny
    lda INDEX2+1
    sta (PTRB),y
    jmp gc_pass
gc_done:
    lda INDEX2
    sta FRETOP
    lda INDEX2+1
    sta FRETOP+1
    ldx #0
gc_rest:
    pla
    sta PTRA,x
    pla
    sta INDEX,x
    inx
    cpx #4
    bne gc_rest
    rts

; the descriptor at (PTRA),y: when its text is in the heap, below INDEX2 and
; above INDEX, it becomes the candidate
gc_desc:
    sty GCY
    lda (PTRA),y
    beq gcd_no              ; empty
    iny
    lda (PTRA),y
    tax
    iny
    lda (PTRA),y            ; A/X = text address (high / low)
    cmp FRETOP+1            ; in the heap?
    bcc gcd_no
    bne gcd_h1
    cpx FRETOP
    bcc gcd_no
gcd_h1:
    cmp INDEX2+1            ; below what has been moved?
    bcc gcd_h2
    bne gcd_no
    cpx INDEX2
    bcs gcd_no
gcd_h2:
    cmp INDEX+1             ; above the best so far?
    bcc gcd_no
    bne gcd_take
    cpx INDEX
    bcc gcd_no
    beq gcd_no
gcd_take:
    sta INDEX+1
    stx INDEX
    lda PTRA
    clc
    adc GCY
    sta PTRB
    lda PTRA+1
    adc #0
    sta PTRB+1
gcd_no:
    rts

; --- STROUT and LINPRT ----------------------------------------------------------
strout:
    sta INDEX
    sty INDEX+1
    ldy #0
so_loop:
    lda (INDEX),y
    beq so_done
    jsr CHROUT
    iny
    bne so_loop
so_done:
    tax                     ; (X = 0: programs that print count on it)
    rts

