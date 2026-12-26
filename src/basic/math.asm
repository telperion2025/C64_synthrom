; BASIC's transcendental functions and ^ : SQR LOG EXP SIN COS TAN ATN RND.
; They live in free KERNAL space (kernal.asm includes this file) and call
; the float package in the BASIC image (B_ labels, see kernal.asm).
;
; Methods (coefficients from tools/mathcoef.py, mathtab.asm):
;   LOG: x = m * 2^e, m in [0.5, 1): ln x = (e - 1/2) ln 2 + 2 atanh(t),
;        t = (m - 1/sqrt2) / (m + 1/sqrt2), an odd polynomial in t
;   EXP: e^x = 2^y, y = x / ln 2 = n + f: 2^f by a polynomial, n added to
;        the exponent
;   SQR: Newton's iteration from the exponent halved (exact squares stay
;        exact)
;   SIN: u = x / 2pi folded into [-1/4, 1/4], an odd polynomial in u;
;        COS(x) = SIN(x + pi/2), TAN = SIN / COS
;   ATN: 1/x above 1, then an odd polynomial on [0, 1]
;   RND: the documented multiply-add-and-shuffle law, seed at RNDX
;   x^y: e^(y ln x); x < 0 only with a whole y
; Temporaries: MT1 MT2 (polynomials), MT4, MSGN, POLYP, POLYN. Compiled BASIC
; programs keep their own data in $07-$11 and $16-$21 and call these routines,
; so that nothing here may touch those (stock does not).
; This part: the helpers, the polynomials, LOG, EXP and the constants;
; math2.asm and math3.asm fill two more gaps.

.zp on                  ; (the KERNAL assembles with it off)

FACEXP = $61
FACSGN = $66
FACOV  = $70
MT1    = $57            ; five-byte packed temporaries
MT2    = $5C
MT4    = $4E
MSGN   = $12            ; flags
POLYP  = $4B            ; polynomial: coefficient pointer
POLYN  = $4D            ; and count
RNDX   = $8B            ; RND: the seed, a packed float ($8B-$8F)

; FAC -> the zero-page temporary at X / FAC = the one at A
mst4:
    ldx #MT4
    .byte $2C               ; (BIT abs: skips the next LDX)
mst1:
    ldx #MT1
mst:
    ldy #0
    jmp fp_stfac
mld:
    ldy #0
    jmp fp_ldfac

; FAC = P(FAC); P's table at A/Y: count, then coefficients, highest first
mmul1:
    lda #MT1
mmul:                       ; FAC times the number at A in the zero page
    ldy #0
    jmp fp_mulmem

poly:
    sta POLYP
    sty POLYP+1
    ldx #MT2
    jsr mst
    ldy #0
    lda (POLYP),y
    sta POLYN
    inc POLYP
    bne py_first
    inc POLYP+1
py_first:
    lda POLYP
    ldy POLYP+1
    jsr fp_ldfac
py_loop:
    dec POLYN
    beq py_done
    lda #MT2
    jsr mmul
    lda POLYP
    clc
    adc #5
    sta POLYP
    bcc py_add
    inc POLYP+1
py_add:
    ldy POLYP+1
    jsr fp_addmem
    jmp py_loop
py_done:
    rts

; FAC = x * P(x^2), x = FAC
poly_odd:
    pha
    tya
    pha
    jsr mst1
    jsr mmul1
    pla
    tay
    pla
    jsr poly
    jmp mmul1

; LOG(x)
fn_log:
m_log:
    jsr fp_sign
    beq ml_illq
    bmi ml_illq
    lda FACEXP
    pha                     ; e + $80
    lda #$80
    sta FACEXP              ; m in [1/2, 1)
    lda #<c_rsq2
    ldy #>c_rsq2
    jsr fp_cmpmem
    bpl ml_m
    inc FACEXP              ; below 1/sqrt2: 2m, and e - 1
    tsx
    dec $0101,x
ml_m:                       ; m in [1/sqrt2, sqrt2): LOG(1) is exactly 0
    ldx #MT2
    jsr mst
    lda #<fc_one
    ldy #>fc_one
    jsr fp_submem
    jsr fp_neg              ; m - 1
    jsr mst1
    lda #MT2
    jsr mld
    lda #<fc_one
    ldy #>fc_one
    jsr fp_addmem           ; m + 1
    lda #MT1
    ldy #0
    jsr fp_divmem           ; t
    lda #<log_tab
    ldy #>log_tab
    jsr poly_odd            ; 2 atanh(t)
    jsr mst1
    pla
    eor #$80
    tay
    jsr fp_from_ay_sx       ; e
    lda #<c_ln2
    ldy #>c_ln2
    jsr fp_mulmem
    lda #MT1
    ldy #0
    jmp fp_addmem
ml_illq:
    jmp illq_err

; EXP(x)
fn_exp:
m_exp:
    lda #<c_log2e
    ldy #>c_log2e
    jsr fp_mulmem           ; y
    lda FACEXP
    cmp #$88
    bcc me_ok               ; |y| < 128
    lda FACSGN
    bmi me_zero
me_over:
    jmp fp_overflow
me_ok:
    jsr mst1
    jsr fp_qint             ; n = INT(y), low byte in $65
    lda $65
    pha
    tay
    jsr fp_from_ay_sx
    lda #MT1
    ldy #0
    jsr fp_submem           ; f = y - n
    lda #<exp_tab
    ldy #>exp_tab
    jsr poly                ; 2^f
    pla
    clc
    bmi me_neg
    adc FACEXP
    bcs me_over
    bcc me_set
me_neg:
    adc FACEXP
    bcc me_zero
me_set:
    sta FACEXP
    rts
me_zero:
    jmp fp_zero

.include "../basic/mathtab1.asm"
.zp off
