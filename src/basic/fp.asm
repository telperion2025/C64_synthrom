; Clean-room CBM floating-point package. Written from the documented format
; and behaviour (tools/cbm_float.py is the reference model, itself measured
; against the stock ROM in VICE as a black box).
;
; Packed number (5 bytes): exponent (0 = zero), then the mantissa MSB first
; with the leading 1 implied and bit 7 of the first byte holding the sign.
; FAC: $61 exponent, $62-$65 mantissa (leading 1 present), $66 sign (bit 7),
; $70 rounding byte. ARG: $69 exponent, $6A-$6D mantissa, $6E sign, $68
; rounding byte while it is shifted. $22/$23: pointer to a packed operand.
; $26-$2A: product / quotient. $67, $71: scratch.
; The value of a number is 0.1mmm... (binary) times 2 ^ (exponent - $80), so
; the leading 1 of the mantissa stands for one half. The rounding byte holds
; eight more bits below the mantissa. It lets several operations follow each
; other with less error; storing a number rounds it off.
; Naming: fp_xxxmem takes its left operand from memory at A (low) / Y (high);
; fp_xxx takes it from ARG. The right operand is always FAC.


; --- moving numbers -----------------------------------------------------

; ARG = the packed number at A (low) / Y (high). Returns A = FAC's exponent
; (CONUPK, $BA8C: callers test it).
fp_ldarg:
    sta FPPTR               ; keep the address
    sty FPPTR+1
    ldy #4                  ; exponent and four mantissa bytes
fla_loop:
    lda (FPPTR),y           ; the last byte first
    sta ARGEXP,y            ; into $69-$6D
    dey
    bpl fla_loop
    iny                     ; Y = 0
    sty ARGOV               ; a number from memory has no extra bits
    lda $6A                 ; first mantissa byte: the sign, then the 1
    sta ARGSGN
    ora #$80                ; put the leading 1 where the sign was
    sta $6A
; end of CONUPK ($BA8C): $6F = sign of ARG xor sign of FAC (bit 7), which
; compiled BASIC's own add routines read; A = the FAC's exponent
fp_ldarg_sgn:
    lda ARGSGN
    eor FACSGN              ; bit 7: the signs differ
    sta $6F
    lda FACEXP
    rts

; FAC = the packed number at A/Y (rounding byte cleared)
fp_ldfac:
    sta FPPTR               ; keep the address
    sty FPPTR+1
    ldy #4                  ; exponent and four mantissa bytes
flf_loop:
    lda (FPPTR),y           ; the last byte first
    sta FACEXP,y            ; into $61-$65
    dey
    bpl flf_loop
    iny                     ; Y = 0
    sty FACOV               ; no extra bits
    lda $62                 ; the sign bit
    sta FACSGN
    ora #$80                ; put the leading 1 where the sign was
    sta $62
    lda FACEXP              ; A = the exponent, and Z from it
    rts

; store FAC, rounded, at X (low) / Y (high)
fac_forpnt:                 ; (FORPNT) = FAC
    ldx FORPNT
    ldy FORPNT+1
fp_stfac:
    stx FPPTR               ; keep the address
    sty FPPTR+1
    jsr fp_round            ; no rounding byte in memory
    lda $62                 ; first mantissa byte: the sign in place of the 1
    ldy FACEXP
    beq fst_zero            ; zero: no sign bit
    ora #$80                ; bit 7 = the sign of FAC,
    and FACSGN
    ora #$7F                ; the other bits as they are in $62
    and $62
    bne fst_m1              ; (positive with other bits: keep it)
fst_zero:
    and #$7F                ; clear the leading 1: positive, or zero
fst_m1:
    pha
    ldy #4                  ; the last three mantissa bytes
fst_loop:
    lda FACEXP,y            ; from $65 down to $63
    sta (FPPTR),y           ; into memory
    dey
    cpy #1                  ; the first mantissa byte is still to come
    bne fst_loop
    pla                     ; the first one, with the sign
    sta (FPPTR),y
    dey                     ; Y = 0
    lda FACEXP              ; and the exponent
    sta (FPPTR),y
    rts

; fold the rounding byte into the mantissa (bit 7 set: one up)
fp_round:
    lda FACEXP
fr_loaded:
    beq fr_done             ; zero stays zero
    asl FACOV               ; its top bit into C
    bcc fr_done             ; less than one half: leave it
fr_inc:                     ; ($BC23: round up)
    jsr fp_inc32            ; $62-$65 + 1
    bne fr_done             ; no wrap
    lda #$80                ; 1.111...1 + 1: the next power of two
    sta $62
    inc FACEXP              ; one power of two higher
    beq fp_overflow         ; past $FF: ?OVERFLOW
fr_done:
    lda #0                  ; the rounding byte is used up
    sta FACOV
    rts

; $62-$65 + 1; Z set when it wraps to 0
fp_inc32:
    ldx #3                  ; the last byte first
fi32_loop:
    inc $62,x
    bne fi32_done           ; no carry
    dex                     ; the next higher byte
    bpl fi32_loop
    inx                     ; wrapped (X = $FF): Z set
fi32_done:
    rts

fp_overflow:
    ldx #ERR_OVER           ; ?OVERFLOW
    jmp basic_error

; FAC = ARG (with its rounding byte); A = the exponent (MOVFA, $BBFC)
fp_argfac:
    lda ARGOV               ; the rounding byte
    sta FACOV
    ldx #6                  ; ARG's six bytes (ends with Z set, as stock)
fa_copy:
    lda $68,x               ; (ARGEXP - 1 + X)
    sta $60,x               ; (FACEXP - 1 + X)
    dex
    bne fa_copy
    rts

; FAC <-> ARG
fp_swap:
    ldx #5                  ; exponent, mantissa and sign
fs_loop:
    lda FACEXP,x            ; one byte of each
    ldy ARGEXP,x
    sta ARGEXP,x            ; changed over
    sty FACEXP,x
    dex
    bpl fs_loop
    lda FACOV               ; the rounding bytes
    ldy ARGOV
    sta ARGOV
    sty FACOV
    rts

; FAC = 0
fp_zero:
    lda #0
    ldx #5                  ; exponent, mantissa and sign
fz_loop:
    sta FACEXP,x
    dex
    bpl fz_loop
    sta FACOV
    rts

; --- normalizing --------------------------------------------------------
;
; "Normal" means: the top bit of $62 is 1, so that no precision is wasted. A
; subtraction can leave leading zeros.

; shift the 40-bit FAC mantissa left until its top bit is set; zero (or an
; exponent that runs out) gives 0
fp_norm:
    lda $62
    bne fn_bits             ; not a whole byte of zeros
    ora $63                 ; is there any 1 at all?
    ora $64
    ora $65
    ora FACOV
    beq fp_zero
    lda FACEXP              ; eight places at once
    sec
    sbc #8
    bcc fp_zero             ; too small to be shown: 0
    beq fp_zero
    sta FACEXP
    lda $63                 ; every byte moves up one
    sta $62
    lda $64
    sta $63
    lda $65
    sta $64
    lda FACOV               ; the rounding byte moves in at the bottom
    sta $65
    lda #0                  ; and leaves zeros
    sta FACOV
    beq fp_norm             ; (always) look again
; then bit by bit
fn_bits:
    lda $62
    bmi fn_done             ; the top bit is set: done
    asl FACOV               ; all 40 bits one place left
    rol $65                 ; the bit that leaves one byte
    rol $64                 ; goes into the next
    rol $63
    rol $62
    dec FACEXP              ; the exponent makes up for it
    bne fn_bits
    beq fp_zero             ; the exponent ran out: 0
fn_done:
    rts

; --- add and subtract ---------------------------------------------------
;
; The number with the smaller exponent is shifted right until both exponents
; agree; then the mantissas are added, or subtracted if the signs differ.

; FAC = (A/Y) - FAC
fp_submem:
    jsr fp_ldarg
; FAC = ARG - FAC
fp_sub:
    jsr fp_neg              ; FAC = -FAC
    jmp fp_add              ; ARG + (-FAC)

; FAC = (A/Y) + FAC
fp_addmem:
    jsr fp_ldarg

; FAC = ARG + FAC
fp_add:
    lda ARGEXP              ; is ARG 0?
    bne fad_argnz
    rts                     ; + 0
fad_argnz:
    lda FACEXP
    bne fad_both            ; no
    jmp fp_argfac           ; 0 + ARG
fad_both:
    ldx #0                  ; the larger magnitude goes to FAC
fad_cmp:
    lda FACEXP,x            ; exponent, then the mantissa bytes
    cmp ARGEXP,x
    bne fad_cmpd            ; they differ: C tells which is larger
    inx                     ; the next lower byte
    cpx #5                  ; all five?
    bne fad_cmp
    lda FACOV               ; and the rounding bytes
    cmp ARGOV
fad_cmpd:
    bcs fad_order           ; FAC is the larger one (or equal)
    jsr fp_swap             ; the larger one into FAC
fad_order:
    lda FACEXP              ; the difference of the exponents
    sec
    sbc ARGEXP              ; is the number of places
    tax                     ; ARG goes right this many places
    cpx #40                 ; 40 places: all of ARG is gone
    bcc fad_bytes
    rts                     ; past the rounding byte: nothing to add
fad_bytes:
    cpx #8
    bcc fad_bits            ; less than a whole byte
    lda $6D                 ; a whole byte at a time
    sta ARGOV               ; the lowest byte goes into the rounding byte
    lda $6C                 ; the others one byte to the right
    sta $6D
    lda $6B
    sta $6C
    lda $6A
    sta $6B
    lda #0                  ; zeros at the top
    sta $6A
    txa
    sbc #8                  ; C is set (X >= 8)
    tax                     ; X = the places left
    bne fad_bytes           ; more to do
; the remaining places one by one
fad_bits:
    dex                     ; one place less
    bmi fad_aligned         ; all done
    lsr $6A                 ; a 0 comes in at the top
    ror $6B                 ; the bit that leaves one byte
    ror $6C                 ; goes into the next
    ror $6D
    ror ARGOV
    jmp fad_bits
fad_aligned:
    lda FACSGN              ; bit 7 is the sign
    eor ARGSGN              ; the same sign?
    bmi fad_sub             ; no: subtract
    clc                     ; the same: add
    lda FACOV               ; the rounding bytes first
    adc ARGOV
    sta FACOV
    ldx #3
fad_addm:
    lda $62,x               ; the last byte first
    adc $6A,x               ; with the carry
    sta $62,x               ; the sum
    dex
    bpl fad_addm            ; four bytes
    bcc fad_done            ; no carry out of the top
    ror $62                 ; carry out: one place right
    ror $63                 ; the carry becomes the top bit
    ror $64
    ror $65
    ror FACOV
    inc FACEXP              ; one power of two higher
    beq fad_over            ; past $FF
fad_done:
    rts
fad_over:
    jmp fp_overflow
; different signs: subtract
fad_sub:
    sec                     ; FAC is the larger: no sign change
    lda FACOV               ; the rounding bytes first
    sbc ARGOV
    sta FACOV
    ldx #3
fad_subm:
    lda $62,x               ; the last byte first
    sbc $6A,x               ; with the borrow
    sta $62,x               ; the difference
    dex
    bpl fad_subm            ; four bytes
    jmp fp_norm             ; leading zeros may have appeared

; --- multiply -----------------------------------------------------------

; FAC = (A/Y) * FAC
fp_mulmem:
    jsr fp_ldarg

; FAC = ARG * FAC: ARG's 32-bit mantissa times FAC's 40 bits (rounding byte
; included) in a 40-bit product, FAC's bytes taken lowest first (fm_byte)
fp_mul:
    lda ARGEXP
    bne fm_argnz
fp_zexp:                    ; a zero operand: the result is zero
    sta FACEXP              ; exponent 0
    sta FACSGN              ; no sign
    rts
fm_argnz:
    lda FACEXP
    bne fm_go
    rts                     ; zero times anything
fm_go:
    lda #0                  ; the product starts at 0
    sta FPRES               ; five bytes
    sta FPRES+1
    sta FPRES+2
    sta FPRES+3
    sta FPRES+4
    sta FPCUT               ; set while the bytes run zero
    lda FACOV               ; FAC's bytes, lowest first, are the multiplier
    jsr fm_byte
    lda $65                 ; the lowest mantissa byte
    jsr fm_byte
    lda $64                 ; the next one
    jsr fm_byte
    lda $63                 ; the next one
    jsr fm_byte
    lda $62                 ; the highest one
    jsr fm_byte
    jsr fp_resfac           ; the product into FAC
    ldy #$80                ; $81 when one place left was needed
    lda $62                 ; is the top bit set?
    bmi fm_exp              ; already normal
    asl FACOV               ; at most one place is ever missing
    rol $65                 ; the bit that leaves one byte
    rol $64                 ; goes into the next
    rol $63
    rol $62
    iny                     ; Y = $81
fm_exp:
    sty FPCNT               ; what to take off the exponent
    lda FACSGN              ; minus when the signs differ
    eor ARGSGN              ; bit 7 of the XOR
    sta FACSGN
    clc                     ; exponent = FAC + ARG - FPCNT
    lda FACEXP              ; FAC's exponent
    adc ARGEXP              ; the sum has 9 bits
    tax                     ; X = the low 8 bits
    lda #0
    rol a
    tay                     ; A = the 9th bit
    txa                     ; the low 8 bits again
    sec
    sbc FPCNT               ; take one $80 (or $81) off again
    tax                     ; X = the low 8 bits
    tya
    sbc #0                  ; A = the rest: 0 in range
fp_setexp:                  ; A:X = the 9-bit exponent (A $FF: negative)
    bmi fse_zero            ; below 0
    bne fse_over            ; over $FF
    txa
    beq fse_zero            ; exactly 0 means zero, too
    sta FACEXP
fm_done:
    rts
fse_zero:
    jmp fp_zero             ; too small: 0
fse_over:
    jmp fp_overflow         ; ?OVERFLOW

; FAC mantissa and rounding byte = the 40-bit result in FPRES
fp_resfac:
    ldx #3
frf_loop:
    lda FPRES,x             ; the four higher bytes
    sta $62,x
    dex
    bpl frf_loop
    lda FPRES+4             ; and the lowest
    sta FACOV
    rts

; one multiplier byte (A) into the 40-bit product FPRES: for each bit,
; lowest first, ARG is added to the top 32 bits when the bit is set, then
; the product moves one place right. A zero byte moves it eight places;
; each further zero byte in a row moves it nine (measured on the stock ROM).
fm_byte:
    bne fmb_bits            ; not 0: bit by bit
    lda FPRES+3             ; the whole product one byte to the right
    sta FPRES+4
    lda FPRES+2
    sta FPRES+3
    lda FPRES+1
    sta FPRES+2
    lda FPRES
    sta FPRES+1
    lda #0                  ; zeros at the top
    sta FPRES
    lda FPCUT               ; the first zero byte of a run?
    beq fmb_first           ; yes: eight places are enough
    lsr FPRES+1             ; the ninth place
    ror FPRES+2             ; the bit that leaves one byte
    ror FPRES+3             ; goes into the next
    ror FPRES+4
fmb_first:
    inc FPCUT               ; there has been a zero byte
    rts
fmb_bits:
    sta FPTMP               ; the eight bits
    lda #0
    sta FPCUT               ; no zero run
    ldx #8                  ; eight bits
fmb_loop:
    lsr FPTMP               ; the next bit
    bcc fmb_shift           ; 0: only shift
    clc
    ldy #3                  ; four bytes, the lowest first
fmb_add:
    lda FPRES,y             ; add ARG's mantissa
    adc $6A,y               ; with the carry
    sta FPRES,y             ; the sum
    dey
    bpl fmb_add
fmb_shift:
    ror FPRES               ; (the carry of the addition comes in here)
    ror FPRES+1             ; the bit that leaves one byte
    ror FPRES+2             ; goes into the next
    ror FPRES+3
    ror FPRES+4
    dex                     ; count the bits
    bne fmb_loop
    rts

; FAC = FAC + 1/2 ($B849)
fp_addhalf:
    lda #<fc_half           ; A/Y = the constant 0.5
    ldy #>fc_half
    jmp fp_addmem

; --- divide -------------------------------------------------------------
;
; Long division, one bit at a time: if the divisor fits into the running
; remainder, subtract it and note a 1, else note a 0; then double the
; remainder.

; FAC = ARG / FAC (FAC rounded first): the quotient of the mantissas to 33
; bits, truncated
fp_div:
    lda FACEXP              ; is the divisor 0?
    bne fd_ok
    jmp fd_zero             ; ?DIVISION BY ZERO
fd_ok:
    lda ARGEXP              ; is the dividend 0?
    bne fd_go
    jmp fp_zexp             ; 0 / x = 0
fd_go:
    jsr fp_round            ; the divisor is rounded first
    lda FACSGN
    eor ARGSGN              ; minus when the signs differ
    sta FACSGN              ; the sign of the quotient
    lda #0
    sta ARGOV               ; top of the running remainder
    lda $6A                 ; dividend >= divisor: the quotient is >= 1
    cmp $62                 ; the divisor's highest byte
    bne fd_cmpd             ; they differ
    lda $6B                 ; the next byte of both
    cmp $63
    bne fd_cmpd
    lda $6C                 ; and the next
    cmp $64
    bne fd_cmpd
    lda $6D                 ; and the last
    cmp $65
fd_cmpd:
    bcs fd_exp              ; C set: it fits
    asl $6D                 ; else start one place further left
    rol $6C                 ; the bit that leaves one byte
    rol $6B                 ; goes into the next
    rol $6A
    rol ARGOV               ; the top bit into the extra byte
    clc                     ; C clear: the exponent is one less
fd_exp:
    lda #7                  ; quotient bits stop 7 places (dividend >=
    bcs fd_cut              ; divisor: 6) above the rounding byte's end
    lda #8
fd_cut:
    sta FPCUT
    php                     ; exponent = ARG - FAC + $80 + C
    lda ARGEXP              ; the dividend's exponent
    sec
    sbc FACEXP              ; minus the divisor's
    tax                     ; X = the low 8 bits
    lda #0                  ; the borrow, as the 9th bit
    sbc #0
    sta FPTMP               ; 0 or $FF
    plp                     ; C as fd_cmpd left it
    txa                     ; the low 8 bits
    adc #$80                ; the bias once, not cancelled
    tax                     ; X = the low 8 bits
    lda FPTMP               ; the 9th bit
    adc #0                  ; with the carry
    beq fd_inrange          ; exponent 0: the quotient is made, exponent 0
    bmi fd_under            ; below 0
    jmp fp_overflow         ; ?OVERFLOW
fd_under:
    lda #0                  ; below that: zero, FAC's bytes left as they are
    jmp fp_zexp
fd_inrange:
    txa                     ; the new exponent, for later
    pha
    lda #40                 ; 40 quotient bits
    sta FPCNT
fd_loop:
    lda FPCNT               ; the last 7 (or 6) quotient bits are 0
    cmp FPCUT               ; (C clear there: a 0 bit goes in)
    bcc fd_bit              ; so few are left: only a 0
    lda $6D                 ; remainder - divisor (C set)
    sbc $65                 ; the lowest byte first
    tay                     ; Y = the new one
    lda $6C
    sbc $64                 ; with the borrow
    tax                     ; X = the new one
    lda $6B
    sbc $63
    pha                     ; the new one waits on the stack
    lda $6A
    sbc $62
    sta FPTMP               ; the new top byte
    lda ARGOV               ; the bit above the top byte
    sbc #0
    bcc fd_nofit            ; it does not fit: keep the old remainder
    sta ARGOV               ; it does: this is the new one
    lda FPTMP
    sta $6A                 ; the new remainder
    pla                     ; from the stack
    sta $6B
    stx $6C                 ; from X
    sty $6D                 ; from Y
    bcs fd_bit              ; (always)
fd_nofit:
    pla                     ; (C clear)
; C = the quotient bit
fd_bit:
    rol FPRES+4
    rol FPRES+3             ; the quotient one place left,
    rol FPRES+2             ; the new bit at the bottom
    rol FPRES+1
    rol FPRES
    asl $6D                 ; the remainder times 2
    rol $6C                 ; the bit that leaves one byte
    rol $6B                 ; goes into the next
    rol $6A
    rol ARGOV
    dec FPCNT               ; count the bits
    bne fd_loop
    jsr fp_resfac           ; the quotient into FAC
    pla                     ; the exponent from above
    sta FACEXP              ; the exponent of the result
    bne fd_done
    sta FACSGN              ; zero has no sign
fd_done:
    rts

; --- compare ------------------------------------------------------------

; compare FAC with the packed number at A/Y: A = 0 equal, 1 FAC larger,
; $FF FAC smaller (flags set from A). The pointer goes in INDEX2: $22/$23
; are kept, as stock FCOMP keeps them (compiled code holds a pointer there). FAC's rounding bit is added to its
; last mantissa byte only, as a 9-bit value (measured on the stock ROM).
fp_cmpmem:
    sta INDEX2
    sty INDEX2+1
    ldy #0
    lda (INDEX2),y          ; the exponent in memory
    bne fc_mnz
    sec                     ; (0 against 0: equal, C set)
fp_sign:                    ; A = the sign of FAC: 0, 1 or $FF; C = FAC's sign
    lda FACEXP              ; bit (left as it was for 0), as stock SIGN ($BC2B)
    beq fc_ret              ; leaves it: compiled code tests it
fc_facsign:
    lda FACSGN
    rol a                   ; C = the sign bit
    bcs fc_neg
fc_pos:                     ; (C: clear for 1, set for $FF and for equal, as
    clc                     ; stock FCOMP ($BC5B) leaves it)
    lda #1
fc_ret:
    rts
fc_neg:
    sec
    lda #$FF
    rts
fc_mnz:
    ldy #1
    lda FACEXP
    bne fc_both
    lda (INDEX2),y           ; 0 against a nonzero number
    bmi fc_pos
    bpl fc_neg
fc_both:
    lda (INDEX2),y          ; the signs first
    eor FACSGN
    bmi fc_facsign          ; different signs
    dey
    lda FACEXP              ; then the exponents
    cmp (INDEX2),y
    bne fc_mag
    iny
    lda (INDEX2),y          ; the first mantissa byte with its leading 1
    ora #$80
    cmp $62
    bne fc_magr
    iny
    lda $63                 ; then the others
    cmp (INDEX2),y
    bne fc_mag
    iny
    lda $64
    cmp (INDEX2),y
    bne fc_mag
    iny
    lda FACOV               ; the last byte with the rounding bit added
    asl a                   ; (9 bits: no carry into the byte above)
    lda $65
    adc #0
    bcs fc_mag
    cmp (INDEX2),y
    bne fc_mag
    lda #0                  ; equal
    rts
fc_magr:                    ; C set when mem >= FAC: flip to FAC's view
    lda #0
    rol a
    eor #1                  ; turn C over
    lsr a
fc_mag:                     ; C set: |FAC| > |mem|
    lda FACSGN              ; the sign decides what "larger" means
    bcs fc_big
    eor #$FF                ; magnitude smaller: the other way round
fc_big:
    bmi fc_neg
    bpl fc_pos

; --- integers -----------------------------------------------------------

; FAC = the signed 16-bit integer A (high) / Y (low)
fp_from_ay:
    sta $62
    sty $63
    ldx #$90                ; exponent: the point after 16 bits
fp_int16:                   ; the same from $62/$63, exponent in X ($BC49)
    stx FACEXP
    lda #0
    sta $64
    sta $65
    sta FACOV
    lda $62                 ; bit 7 of the integer is its sign
    sta FACSGN
    bpl ffa_pos
    jsr fp_neg32            ; the mantissa has to be positive
ffa_pos:
    jmp fp_norm
