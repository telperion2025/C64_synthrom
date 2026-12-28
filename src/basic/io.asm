; LOAD, SAVE, VERIFY, SYS, POKE, WAIT, USR, TI$, the string garbage
; collector, STROUT and LINPRT.

; --- LOAD / SAVE / VERIFY ["name"[,device[,secondary]]] ---------------------------
; Device 1 (tape) when none is given. The KERNAL prints its own messages
; (SEARCHING, FOUND, LOADING ...) after READY., until RUN.
; LSVTOK says which one it is: 0 LOAD, 1 VERIFY, 2 SAVE.
do_load:
    lda #0
    .byte $2C               ; (BIT abs: skips the next LDA)
do_verify:
    lda #1
    .byte $2C
do_save:
    lda #2
    sta LSVTOK
    jsr lsv_params          ; name, device and secondary address
    lda LSVTOK              ; 0-255, unsigned
    cmp #2
    beq lsv_save
; LOAD and VERIFY: at the start of the program, unless the secondary address
; asks for the file's own address (the KERNAL decides).
lsv_mem:
    ldx TXTTAB
    ldy TXTTAB+1
    jsr $FFD5               ; LOAD; A = 0 load, 1 verify
lsv_loaded:                 ; ($E17A)
    bcs lsv_ioe             ; C set: A = the error
    stx PTRA                ; the end of what came in
    sty PTRA+1
    jsr $FFB7               ; READST
    and #$BF                ; everything but "end of file" is an error
    beq lsv_ok
    ldx #ERR_LOAD
    lda LSVTOK              ; LOAD or VERIFY?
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
    jmp load_ready          ; READY., links, CLR, main loop
lsv_prog:                   ; in a program: run the new one from its start,
    jsr relink              ; variables kept, DATA from its first
    jsr run_reset           ; TXTPTR to the start
    jmp stk_restore         ; RESTORE and an empty stack
lsv_verified:
    ldx CURLIN+1
    inx                     ; $FF: direct mode
    bne lsv_done            ; in a program VERIFY says nothing
    lda #<lsv_oktext        ; OK
    ldy #>lsv_oktext
    jmp strout
; SAVE: from TXTTAB up to VARTAB.
lsv_save:
    lda #TXTTAB             ; the zero-page address of the start
    ldx VARTAB              ; X/Y = the end
    ldy VARTAB+1
    jsr $FFD8               ; SAVE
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
    ldx #1                  ; device 1, the tape
    stx LSVDEV
    dex
    stx LSVSA               ; secondary address 0
    txa
    jsr $FFBD               ; SETNAM: no name yet (A = 0)
    jsr CHRGOT
    beq lsv_go              ; nothing given
    jsr frm_nam             ; the name
    jsr lsv_devsa           ; and the numbers
lsv_go:
    lda #0                  ; no file number
    ldx LSVDEV
    ldy LSVSA
    jsr $FFBA               ; SETLFS
    rts

; [,device[,secondary]] -> LSVDEV, LSVSA; Z set when one more comma follows
lsv_devsa:
    jsr lsv_comma
    bne lc_no               ; no comma
    jsr getbyt
    stx LSVDEV
    jsr lsv_comma           ; a second one?
    bne lc_no
    jsr getbyt
    stx LSVSA               ; (on into lsv_comma)
; Z set when a comma follows (and TXTPTR goes past it)
lsv_comma:
    jsr CHRGOT
    cmp #$2C                ; a comma
    bne lc_no
    jsr CHRGET
    lda #0                  ; Z set
lc_no:
    rts

; --- TI$ --------------------------------------------------------------------------
; TI$ as a value: the jiffy clock as "hhmmss" in a new temporary string
ti_term:
    lda #6                  ; six characters
    jsr str_alloc           ; FRESPC = room for them
    jsr $FFDE               ; RDTIM: A low, X middle, Y high
    jsr ti_digits
    lda #6
    jmp str_made

; GETTI ($BE68, compiled BASIC's TI$): the six digits of the clock that
; TI to FAC ($AF84) left in $63-$65, at $00FF, ending in 0
e_getti:
    lda #$FF                ; $00FF, just before the FOUT buffer
    sta FRESPC              ; the text's address, low byte
    lda #0
    sta FRESPC+1            ; in page 0
    lda $65                 ; the time: low byte
    ldx $64                 ; middle byte
    ldy $63                 ; high byte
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
    ldy #0                  ; Y = the digit, 0 to 5
td_digit:
    ldx #$2F                ; "0" - 1
td_sub:
    inx                     ; count one subtraction
    lda M5A0                ; the time minus the unit of this digit
    sec
    sbc ti_lo,y             ; low byte
    sta M5A0
    lda M5A1                ; middle byte
    sbc ti_mid,y            ; with the borrow
    sta M5A1
    lda M5A2                ; high byte
    sbc ti_hi,y             ; with the borrow
    sta M5A2
    bcs td_sub              ; still 0 or more: once again
    jsr ti_add              ; one too many
    txa
    sta (FRESPC),y          ; the digit
    iny
    cpy #6
    bne td_digit
    rts

; M5A0..M5A2 += the unit of digit Y; X and Y kept
ti_add:
    clc
    lda M5A0                ; low byte
    adc ti_lo,y
    sta M5A0
    lda M5A1                ; middle byte
    adc ti_mid,y            ; with the carry
    sta M5A1
    lda M5A2                ; high byte
    adc ti_hi,y             ; with the carry
    sta M5A2
    rts
; jiffies in 10 hours, 1 hour, 10 minutes, 1 minute, 10 seconds, 1 second
ti_lo:
    .byte $80,$C0,$A0,$10,$58,$3C ; low bytes
ti_mid:
    .byte $F5,$4B,$8C,$0E,$02,$00 ; middle bytes
ti_hi:
    .byte $20,$03,$00,$00,$00,$00 ; high bytes

; --- garbage collection ---------------------------------------------------------
; Move every string still in use (descriptors in simple variables, string
; arrays and the temporaries) up against MEMSIZ, highest first; FRETOP ends below them.
; Keeps INDEX, INDEX2, PTRA and PTRB for the caller.
;
; Strings are never freed one by one when a variable changes, so the heap
; fills with text nothing points to. The collector looks for the highest
; string in use, moves it to the top, then for the next highest, and so on.
; Each string costs a pass through all variables, which is why it can take
; long.
gc:
    ldx #3                  ; INDEX, INDEX2 / PTRA, one byte of each
gc_save:
    lda INDEX,x             ; INDEX and INDEX2
    pha
    lda PTRA,x              ; PTRA and the two bytes after it
    pha
    dex
    bpl gc_save
    lda MEMSIZ              ; INDEX2: the bottom of the strings moved so far
    sta INDEX2
    lda MEMSIZ+1
    sta INDEX2+1
; One pass: find the highest string below INDEX2.
gc_pass:
    lda #0
    sta INDEX               ; INDEX: the highest string still to move
    sta INDEX+1
    sta PTRB+1              ; PTRB: its descriptor (high 0: none)
    sta PTRA+1
    lda #TEMPST             ; first the temporary descriptors
    sta PTRA
gc_temp:
    lda PTRA
    cmp TEMPPT              ; the next free one: all done
    beq gc_vars
    ldy #0
    jsr gc_desc             ; a candidate?
    lda PTRA
    clc
    adc #3
    sta PTRA
    bne gc_temp             ; (always)
gc_vars:
    lda VARTAB              ; then the simple variables
    ldx VARTAB+1
gc_var:
    sta PTRA
    stx PTRA+1
    cpx ARYTAB+1            ; at the end?
    bne gc_v1
    cmp ARYTAB
    beq gc_arys
gc_v1:
    ldy #0                  ; bit 7 of the first name byte
    lda (PTRA),y
    bmi gc_vnext            ; integer (or function)
    iny                     ; bit 7 of the second
    lda (PTRA),y
    bpl gc_vnext            ; float
    iny                     ; the descriptor follows the name
    jsr gc_desc
gc_vnext:
    ldx PTRA+1
    lda PTRA
    clc                     ; seven bytes on
    adc #7
    bcc gc_var
    inx
    bne gc_var
; then the arrays: name (2), size of the whole array (2), number of
; dimensions, their sizes, the elements
gc_arys:                    ; PTRA: the first array
    lda PTRA
    cmp STREND              ; all arrays done?
    lda PTRA+1
    sbc STREND+1
    bcs gc_move
    ldy #2                  ; GCEND: the end of this array
    lda (PTRA),y
    adc PTRA                ; (C clear)
    sta GCEND               ; the end of this array
    iny
    lda (PTRA),y            ; high byte
    adc PTRA+1              ; with the carry
    sta GCEND+1
    ldy #0                  ; the name's first character
    lda (PTRA),y            ; bit 7: integer
    bmi gc_anext            ; integer
    iny
    lda (PTRA),y
    bpl gc_anext            ; float
    ldy #4                  ; strings: past the dimension sizes
    lda (PTRA),y            ; how many
    asl a                   ; two bytes for each
    adc #5                  ; and the five bytes before them
    ldx #PTRA
    jsr add16               ; PTRA = the first element
gc_aelem:
    lda PTRA
    cmp GCEND               ; the end of this array?
    bne gc_ae               ; not yet
    lda PTRA+1              ; high bytes
    cmp GCEND+1
    beq gc_anext            ; yes: the next array
gc_ae:
    ldy #0                  ; the descriptor is right here
    jsr gc_desc             ; look at it
    lda #3                  ; the next descriptor
    ldx #PTRA
    jsr add16               ; PTRA + 3
    jmp gc_aelem            ; the next element
gc_anext:
    lda GCEND               ; it starts where this one ends
    sta PTRA
    lda GCEND+1             ; high byte
    sta PTRA+1
    bne gc_arys             ; (always)
; Move the string that was found up to INDEX2.
gc_move:
    lda PTRB+1              ; none left: finished
    beq gc_done
    ldy #0
    lda (PTRB),y            ; its length
    sta GCLEN
    lda INDEX2
    sec                     ; the new bottom of what has been moved
    sbc GCLEN               ; by the string's length
    sta INDEX2
    bcs gc_m1               ; no borrow
    dec INDEX2+1            ; high byte
gc_m1:
    ldy GCLEN               ; from its end, as the places may overlap
gc_copy:
    dey
    lda (INDEX),y           ; one byte
    sta (INDEX2),y          ; at the new place
    tya                     ; down to byte 0
    bne gc_copy
    ldy #1                  ; the new address into its descriptor
    lda INDEX2              ; low byte
    sta (PTRB),y            ; behind the length
    iny
    lda INDEX2+1            ; high byte
    sta (PTRB),y
    jmp gc_pass             ; look for the next one
gc_done:
    lda INDEX2              ; the heap starts here now
    sta FRETOP
    lda INDEX2+1
    sta FRETOP+1
; the caller's pointers back
    ldx #0
gc_rest:
    pla                     ; a byte of PTRA or PTRB
    sta PTRA,x
    pla                     ; and one of INDEX or INDEX2
    sta INDEX,x
    inx
    cpx #4                  ; four bytes of each
    bne gc_rest
    rts

; the descriptor at (PTRA),y: when its text is in the heap, below INDEX2 and
; above INDEX, it becomes the candidate
gc_desc:
    sty GCY                 ; the offset of the descriptor
    lda (PTRA),y            ; the length
    beq gcd_no              ; empty
    iny
    lda (PTRA),y
    tax
    iny
    lda (PTRA),y            ; A/X = text address (high / low)
    cmp FRETOP+1            ; in the heap?
    bcc gcd_no              ; surely below it
    bne gcd_h1              ; surely above its start
    cpx FRETOP              ; the same page: low bytes
    bcc gcd_no              ; below the heap
gcd_h1:
    cmp INDEX2+1            ; below what has been moved?
    bcc gcd_h2              ; surely below
    bne gcd_no              ; above: moved already
    cpx INDEX2              ; low bytes
    bcs gcd_no              ; moved already
gcd_h2:
    cmp INDEX+1             ; above the best so far?
    bcc gcd_no              ; surely below
    bne gcd_take            ; surely above
    cpx INDEX               ; low bytes
    bcc gcd_no              ; below
    beq gcd_no              ; the same one
gcd_take:
    sta INDEX+1             ; yes: remember its address
    stx INDEX
    lda PTRA                ; and where its descriptor is
    clc
    adc GCY                 ; + 2 in a variable, + 0 in an array
    sta PTRB
    lda PTRA+1              ; high byte
    adc #0                  ; with the carry
    sta PTRB+1
gcd_no:
    rts

