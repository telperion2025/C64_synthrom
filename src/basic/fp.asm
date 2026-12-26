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


; --- moving numbers -----------------------------------------------------

; ARG = the packed number at A (low) / Y (high). Returns A = FAC's exponent
; (CONUPK, $BA8C: callers test it).
fp_ldarg:
    sta FPPTR
    sty FPPTR+1
    ldy #4
fla_loop:
    lda (FPPTR),y
    sta ARGEXP,y
    dey
    bpl fla_loop
    iny
    sty ARGOV
    lda $6A                 ; first mantissa byte: the sign, then the 1
    sta ARGSGN
    ora #$80
    sta $6A
    jmp fp_ldarg_sgn

; FAC = the packed number at A/Y (rounding byte cleared)
fp_ldfac:
    sta FPPTR
    sty FPPTR+1
    ldy #4
flf_loop:
    lda (FPPTR),y
    sta FACEXP,y
    dey
    bpl flf_loop
    iny
    sty FACOV
    lda $62
    sta FACSGN
    ora #$80
    sta $62
    lda FACEXP
    rts

; store FAC, rounded, at X (low) / Y (high)
fac_forpnt:                 ; (FORPNT) = FAC
    ldx FORPNT
    ldy FORPNT+1
fp_stfac:
    stx FPPTR
    sty FPPTR+1
    jsr fp_round
    lda $62                 ; first mantissa byte: the sign in place of the 1
    ldy FACEXP
    beq fst_zero            ; zero: no sign bit
    ora #$80
    and FACSGN
    ora #$7F
    and $62
    bne fst_m1
fst_zero:
    and #$7F
fst_m1:
    pha
    ldy #4
fst_loop:
    lda FACEXP,y
    sta (FPPTR),y
    dey
    cpy #1
    bne fst_loop
    pla
    sta (FPPTR),y
    dey
    lda FACEXP
    sta (FPPTR),y
    rts

; fold the rounding byte into the mantissa (bit 7 set: one up)
fp_round:
    lda FACEXP
fr_loaded:
    beq fr_done
    asl FACOV
    bcc fr_done
fr_inc:                     ; ($BC23: round up)
    jsr fp_inc32
    bne fr_done
    lda #$80                ; 1.111...1 + 1: the next power of two
    sta $62
    inc FACEXP
    beq fp_overflow
fr_done:
    lda #0
    sta FACOV
    rts

; $62-$65 + 1; Z set when it wraps to 0
fp_inc32:
    ldx #3
fi32_loop:
    inc $62,x
    bne fi32_done
    dex
    bpl fi32_loop
    inx                     ; wrapped (X = $FF): Z set
fi32_done:
    rts

fp_overflow:
    ldx #ERR_OVER
    jmp basic_error

; FAC = ARG (with its rounding byte); A = the exponent (MOVFA, $BBFC)
fp_argfac:
    lda ARGOV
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
    ldx #5
fs_loop:
    lda FACEXP,x
    ldy ARGEXP,x
    sta ARGEXP,x
    sty FACEXP,x
    dex
    bpl fs_loop
    lda FACOV
    ldy ARGOV
    sta ARGOV
    sty FACOV
    rts

; FAC = 0
fp_zero:
    lda #0
    ldx #5
fz_loop:
    sta FACEXP,x
    dex
    bpl fz_loop
    sta FACOV
    rts

; --- normalizing --------------------------------------------------------

; shift the 40-bit FAC mantissa left until its top bit is set; zero (or an
; exponent that runs out) gives 0
fp_norm:
    lda $62
    bne fn_bits
    ora $63
    ora $64
    ora $65
    ora FACOV
    beq fp_zero
    lda FACEXP
    sec
    sbc #8
    bcc fp_zero
    beq fp_zero
    sta FACEXP
    lda $63
    sta $62
    lda $64
    sta $63
    lda $65
    sta $64
    lda FACOV
    sta $65
    lda #0
    sta FACOV
    beq fp_norm
fn_bits:
    lda $62
    bmi fn_done
    asl FACOV
    rol $65
    rol $64
    rol $63
    rol $62
    dec FACEXP
    bne fn_bits
    beq fp_zero
fn_done:
    rts

; --- add and subtract ---------------------------------------------------

; FAC = (A/Y) - FAC
fp_submem:
    jsr fp_ldarg
; FAC = ARG - FAC
fp_sub:
    jsr fp_neg
    jmp fp_add

; FAC = (A/Y) + FAC
fp_addmem:
    jsr fp_ldarg

; FAC = ARG + FAC
fp_add:
    lda ARGEXP
    bne fad_argnz
    rts                     ; + 0
fad_argnz:
    lda FACEXP
    bne fad_both
    jmp fp_argfac           ; 0 + ARG
fad_both:
    ldx #0                  ; the larger magnitude goes to FAC
fad_cmp:
    lda FACEXP,x
    cmp ARGEXP,x
    bne fad_cmpd
    inx
    cpx #5
    bne fad_cmp
    lda FACOV
    cmp ARGOV
fad_cmpd:
    bcs fad_order
    jsr fp_swap
fad_order:
    lda FACEXP
    sec
    sbc ARGEXP
    tax                     ; ARG goes right this many places
    cpx #40
    bcc fad_bytes
    rts                     ; past the rounding byte: nothing to add
fad_bytes:
    cpx #8
    bcc fad_bits
    lda $6D
    sta ARGOV
    lda $6C
    sta $6D
    lda $6B
    sta $6C
    lda $6A
    sta $6B
    lda #0
    sta $6A
    txa
    sbc #8                  ; C is set (X >= 8)
    tax
    bne fad_bytes
fad_bits:
    dex
    bmi fad_aligned
    lsr $6A
    ror $6B
    ror $6C
    ror $6D
    ror ARGOV
    jmp fad_bits
fad_aligned:
    lda FACSGN
    eor ARGSGN
    bmi fad_sub
    clc
    lda FACOV
    adc ARGOV
    sta FACOV
    ldx #3
fad_addm:
    lda $62,x
    adc $6A,x
    sta $62,x
    dex
    bpl fad_addm
    bcc fad_done
    ror $62                 ; carry out: one place right
    ror $63
    ror $64
    ror $65
    ror FACOV
    inc FACEXP
    beq fad_over
fad_done:
    rts
fad_over:
    jmp fp_overflow
fad_sub:
    sec                     ; FAC is the larger: no sign change
    lda FACOV
    sbc ARGOV
    sta FACOV
    ldx #3
fad_subm:
    lda $62,x
    sbc $6A,x
    sta $62,x
    dex
    bpl fad_subm
    jmp fp_norm

; unary minus: zero stays positive
fp_negop:
    lda FACEXP
    beq fn_rts
; FAC = -FAC (the sign flips even on zero, as subtraction does)
fp_neg:
    lda FACSGN
    eor #$FF
    sta FACSGN
fn_rts:
    rts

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
    sta FACEXP
    sta FACSGN
    rts
fm_argnz:
    lda FACEXP
    bne fm_go
    rts
fm_go:
    lda #0
    sta FPRES
    sta FPRES+1
    sta FPRES+2
    sta FPRES+3
    sta FPRES+4
    sta FPCUT               ; set while the bytes run zero
    lda FACOV               ; FAC's bytes, lowest first, are the multiplier
    jsr fm_byte
    lda $65
    jsr fm_byte
    lda $64
    jsr fm_byte
    lda $63
    jsr fm_byte
    lda $62
    jsr fm_byte
    jsr fp_resfac
    ldy #$80                ; $81 when one place left was needed
    lda $62
    bmi fm_exp
    asl FACOV
    rol $65
    rol $64
    rol $63
    rol $62
    iny
fm_exp:
    sty FPCNT
    lda FACSGN
    eor ARGSGN
    sta FACSGN
    clc                     ; exponent = FAC + ARG - FPCNT
    lda FACEXP
    adc ARGEXP
    tax
    lda #0
    rol a
    tay
    txa
    sec
    sbc FPCNT
    tax
    tya
    sbc #0
fp_setexp:                  ; A:X = the 9-bit exponent (A $FF: negative)
    bmi fse_zero
    bne fse_over
    txa
    beq fse_zero
    sta FACEXP
fm_done:
    rts
fse_zero:
    jmp fp_zero
fse_over:
    jmp fp_overflow

; FAC mantissa and rounding byte = the 40-bit result in FPRES
fp_resfac:
    ldx #3
frf_loop:
    lda FPRES,x
    sta $62,x
    dex
    bpl frf_loop
    lda FPRES+4
    sta FACOV
    rts

; one multiplier byte (A) into the 40-bit product FPRES: for each bit,
; lowest first, ARG is added to the top 32 bits when the bit is set, then
; the product moves one place right. A zero byte moves it eight places;
; each further zero byte in a row moves it nine (measured on the stock ROM).
fm_byte:
    bne fmb_bits
    lda FPRES+3
    sta FPRES+4
    lda FPRES+2
    sta FPRES+3
    lda FPRES+1
    sta FPRES+2
    lda FPRES
    sta FPRES+1
    lda #0
    sta FPRES
    lda FPCUT
    beq fmb_first
    lsr FPRES+1
    ror FPRES+2
    ror FPRES+3
    ror FPRES+4
fmb_first:
    inc FPCUT
    rts
fmb_bits:
    sta FPTMP
    lda #0
    sta FPCUT
    ldx #8
fmb_loop:
    lsr FPTMP
    bcc fmb_shift
    clc
    ldy #3
fmb_add:
    lda FPRES,y
    adc $6A,y
    sta FPRES,y
    dey
    bpl fmb_add
fmb_shift:
    ror FPRES
    ror FPRES+1
    ror FPRES+2
    ror FPRES+3
    ror FPRES+4
    dex
    bne fmb_loop
    rts

; FAC = FAC + 1/2 ($B849)
fp_addhalf:
    lda #<fc_half
    ldy #>fc_half
    jmp fp_addmem

; --- divide -------------------------------------------------------------

; FAC = ARG / FAC (FAC rounded first): the quotient of the mantissas to 33
; bits, truncated
fp_div:
    lda FACEXP
    bne fd_ok
    jmp fd_zero
fd_ok:
    lda ARGEXP
    bne fd_go
    jmp fp_zexp
fd_go:
    jsr fp_round            ; the divisor is rounded first
    lda FACSGN
    eor ARGSGN
    sta FACSGN
    lda #0
    sta ARGOV               ; top of the running remainder
    lda $6A                 ; dividend >= divisor: the quotient is >= 1
    cmp $62
    bne fd_cmpd
    lda $6B
    cmp $63
    bne fd_cmpd
    lda $6C
    cmp $64
    bne fd_cmpd
    lda $6D
    cmp $65
fd_cmpd:
    bcs fd_exp
    asl $6D                 ; else start one place further left
    rol $6C
    rol $6B
    rol $6A
    rol ARGOV
    clc
fd_exp:
    lda #7                  ; quotient bits stop 7 places (dividend >=
    bcs fd_cut              ; divisor: 6) above the rounding byte's end
    lda #8
fd_cut:
    sta FPCUT
    php                     ; exponent = ARG - FAC + $80 + C
    lda ARGEXP
    sec
    sbc FACEXP
    tax
    lda #0
    sbc #0
    sta FPTMP
    plp
    txa
    adc #$80
    tax
    lda FPTMP
    adc #0
    beq fd_inrange          ; exponent 0: the quotient is made, exponent 0
    bmi fd_under
    jmp fp_overflow
fd_under:
    lda #0                  ; below that: zero, FAC's bytes left as they are
    jmp fp_zexp
fd_inrange:
    txa
    pha
    lda #40
    sta FPCNT
fd_loop:
    lda FPCNT               ; the last 7 (or 6) quotient bits are 0
    cmp FPCUT
    bcc fd_bit
    sec                     ; remainder - divisor
    lda $6D
    sbc $65
    tay
    lda $6C
    sbc $64
    tax
    lda $6B
    sbc $63
    pha
    lda $6A
    sbc $62
    sta FPTMP
    lda ARGOV
    sbc #0
    bcc fd_nofit
    sta ARGOV
    lda FPTMP
    sta $6A
    pla
    sta $6B
    stx $6C
    sty $6D
    sec
    bcs fd_bit
fd_nofit:
    pla
    clc
fd_bit:
    rol FPRES+4
    rol FPRES+3
    rol FPRES+2
    rol FPRES+1
    rol FPRES
    asl $6D
    rol $6C
    rol $6B
    rol $6A
    rol ARGOV
    dec FPCNT
    bne fd_loop
    jsr fp_resfac
    pla
    sta FACEXP
    bne fd_done
    sta FACSGN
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
    lda (INDEX2),y
    bne fc_mnz
    sec                     ; (0 against 0: equal, C set)
fp_sign:                    ; A = the sign of FAC: 0, 1 or $FF; C = FAC's sign
    lda FACEXP              ; bit (left as it was for 0), as stock SIGN ($BC2B)
    beq fc_ret              ; leaves it: compiled code tests it
fc_facsign:
    lda FACSGN
    rol a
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
    lda (INDEX2),y
    eor FACSGN
    bmi fc_facsign          ; different signs
    dey
    lda FACEXP
    cmp (INDEX2),y
    bne fc_mag
    iny
    lda (INDEX2),y
    ora #$80
    cmp $62
    bne fc_magr
    iny
    lda $63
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
    eor #1
    lsr a
fc_mag:                     ; C set: |FAC| > |mem|
    lda FACSGN
    bcs fc_big
    eor #$FF
fc_big:
    bmi fc_neg
    bpl fc_pos

; --- integers -----------------------------------------------------------

; FAC = the signed 16-bit integer A (high) / Y (low)
fp_from_ay:
    sta $62
    sty $63
    ldx #$90
fp_int16:                   ; the same from $62/$63, exponent in X ($BC49)
    stx FACEXP
    lda #0
    sta $64
    sta $65
    sta FACOV
    lda $62
    sta FACSGN
    bpl ffa_pos
    sec
    lda #0
    sbc $63
    sta $63
    lda #0
    sbc $62
    sta $62
ffa_pos:
    jmp fp_norm
