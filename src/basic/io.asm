; LOAD, SAVE, VERIFY, SYS, POKE, WAIT, USR, TI$, the string garbage
; collector, STROUT and LINPRT.

; --- LOAD / SAVE / VERIFY ["name"[,device[,secondary]]] ---------------------------
; Device 1 (tape) when none is given. In direct mode the KERNAL prints its
; own messages (SEARCHING, FOUND, LOADING ...).
do_load:
    lda #0
    .byte $2C
do_verify:
    lda #1
    .byte $2C
do_save:
    lda #2
    sta LSVTOK
    lda #1
    sta LSVDEV
    lda #0
    sta LSVSA
    jsr $FFBD               ; SETNAM: no name yet (A = 0)
    jsr CHRGOT
    beq lsv_go
    jsr frmevl
    jsr chkstr
    jsr str_free
    ldx INDEX
    ldy INDEX+1
    jsr $FFBD
    jsr lsv_devsa
lsv_go:
    lda #0
    ldx LSVDEV
    ldy LSVSA
    jsr $FFBA               ; SETLFS
    ldx CURLIN+1            ; messages in direct mode only
    inx
    beq lsv_msg
    lda #0
    .byte $2C
lsv_msg:
    lda #$80
    jsr $FF90
    lda LSVTOK
    cmp #2
    beq lsv_save
    ldx TXTTAB
    ldy TXTTAB+1
    jsr $FFD5
    bcs lsv_ioe
    stx PTRA                ; the end of what came in
    sty PTRA+1
    jsr $FFB7
    and #$BF
    beq lsv_ok
    ldx #ERR_LOAD
    lda LSVTOK
    beq lsv_e
    ldx #ERR_VERIFY
    bne lsv_e
lsv_ok:
    lda LSVTOK
    bne lsv_verified
    lda CURLIN+1
    cmp #$FF
    bne lsv_prog
    lda PTRA                ; direct mode: the program ends where the data did
    sta VARTAB
    lda PTRA+1
    sta VARTAB+1
    jsr relink
    jmp clr_vars
lsv_prog:                   ; in a program: run the new one from its start,
    jsr relink              ; variables kept
    jsr tt_m1
    stx TXTPTR
    sta TXTPTR+1
    lda #0
    sta CURLIN+1
    rts
lsv_verified:
    lda CURLIN+1
    cmp #$FF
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

; [,device[,secondary]] -> LSVDEV, LSVSA; Z set when one more comma follows
lsv_devsa:
    jsr lsv_comma
    bne lds_end
    jsr getbyt
    stx LSVDEV
    jsr lsv_comma
    bne lds_end
    jsr getbyt
    stx LSVSA
    jmp lsv_comma
lds_end:
    rts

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
    jsr $FFDE               ; RDTIM: A low, X middle, Y high
    sta M5A0
    stx M5A1
    sty M5A2
    lda #6
    jsr str_alloc
    lda #60
    jsr div24               ; jiffies -> seconds
    lda #60
    jsr div24
    ldy #4
    jsr put2                ; ss
    lda #60
    jsr div24
    ldy #2
    jsr put2                ; mm
    lda M5A0
    ldy #0
    jsr put2                ; hh
    lda #6
    ldx FRESPC
    ldy FRESPC+1
    jmp str_mktemp

; A (0-99) -> two digits at (FRESPC),y
put2:
    ldx #$2F
p2_tens:
    inx
    sec
    sbc #10
    bcs p2_tens
    adc #$3A                ; the units digit, as a character
    pha
    txa
    sta (FRESPC),y
    iny
    pla
    sta (FRESPC),y
    rts

; M5A0..M5A2 / A -> quotient in M5A0..M5A2, remainder in A (divisor < 128)
div24:
    sta M5D
    lda #0
    ldy #24
d24_loop:
    asl M5A0
    rol M5A1
    rol M5A2
    rol a
    cmp M5D
    bcc d24_next
    sbc M5D
    inc M5A0
d24_next:
    dey
    bne d24_loop
    rts

; M5A0..M5A2 = M5A0..M5A2 * A + M5T0 (24 bits)
mul_add:
    sta M5D
    lda M5A0
    sta M5T1
    lda M5A1
    sta M5T2
    lda M5A2
    pha
    lda M5T0
    sta M5A0
    lda #0
    sta M5A1
    sta M5A2
    pla
    sta M5T0                ; M5T1/M5T2/M5T0 = the multiplicand
ma_loop:
    lsr M5D
    bcc ma_skip
    clc
    lda M5A0
    adc M5T1
    sta M5A0
    lda M5A1
    adc M5T2
    sta M5A1
    lda M5A2
    adc M5T0
    sta M5A2
ma_skip:
    asl M5T1
    rol M5T2
    rol M5T0
    lda M5D
    bne ma_loop
    rts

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
    lda #TEMPST
    sta PTRA
    lda #0
    sta PTRA+1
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
    jmp gc_arys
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
    rts

; print A (high) / X (low) as an unsigned number
print_ax:
    sta $62
    stx $63
    ldx #$90
    stx FACEXP
    lda #0
    sta $64
    sta $65
    sta FACSGN
    sta FACOV
    jsr fp_norm
    jsr fp_fout
    lda #<FOTXT
    ldy #>FOTXT
    jmp strout
