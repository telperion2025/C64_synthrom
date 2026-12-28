; BASIC functions in free KERNAL space, part 2 (see math.asm): ^, SIN, COS,
; TAN, ATN.

; x ^ y: FAC = ARG ^ FAC (the evaluator's operator table points here)
.zp on                  ; (the KERNAL assembles with it off)

m_pow:
    jsr fp_sign             ; the sign of y
    bne pw_y
    lda #<fc_one            ; x ^ 0 = 1
    ldy #>fc_one
    jmp fp_ldfac
pw_y:
    jsr mst4                ; MT4 = y
    jsr fp_argfac           ; x
    lda #0
    sta MSGN                ; the result is positive
    jsr fp_sign
    beq pw_done             ; 0 ^ y: 0, also for y < 0 (as stock)
    bpl pw_pos
    lda #0                  ; x < 0: y must be whole; odd y: negative
    sta FACSGN              ; |x|
    jsr mst1                ; MT1 = |x|
    lda #MT4
    jsr mld
    jsr fp_int              ; INT(y)
    lda #MT4
    ldy #0
    jsr fp_cmpmem           ; against y
    bne pw_illq             ; different: ?ILLEGAL QUANTITY
    jsr fp_qint
    lda $65
    lsr a                   ; bit 0: odd
    ror MSGN                ; into bit 7 of MSGN
    lda #MT1                ; |x| again
    jsr mld
pw_pos:
    jsr m_log               ; ln x
    lda #MT4                ; times y
    jsr mmul
    jsr m_exp               ; e to that
    bit MSGN                ; an odd power of a negative number?
    bpl pw_done             ; no: positive
    jmp fp_neg              ; the result is negative
pw_illq:
    jmp illq_err            ; ?ILLEGAL QUANTITY
pw_done:
    rts

; COS(x), SIN(x), TAN(x)
fn_cos:                     ; ($E264, seven bytes before SIN, as stock)
m_cos:
    lda #<c_pi2             ; SIN(x + pi/2)
    ldy #>c_pi2
    jsr fp_addmem
fn_sin:
m_sin:
    lda #<c_r2pi            ; 1 / 2pi: from radians to whole turns
    ldy #>c_r2pi
    jsr fp_mulmem           ; u = x / 2pi
    jsr mst1                ; MT1 = u
    jsr fp_int
    lda #MT1
    ldy #0
    jsr fp_submem           ; v = u - INT(u), in [0, 1)
    lda #<fc_half
    ldy #>fc_half
    jsr fp_submem           ; r = 1/2 - v: SIN(2 pi r) is the same
    lda FACSGN              ; fold the sign away
    pha
    lda #0
    sta FACSGN
    lda FACEXP
    cmp #$7F                ; exponent $7F: 1/4 or more
    bcc ms_fold             ; |r| < 1/4
    lda #<fc_half
    ldy #>fc_half
    jsr fp_submem           ; 1/2 - |r|
ms_fold:
    pla                     ; and put it back
    sta FACSGN
    lda #<sin_tab           ; SIN(2 pi r)
    ldy #>sin_tab
    jmp poly_odd
fn_tan:
    jsr mst4                ; MT4 = x
    jsr m_sin
    ldx #<$0100             ; the sine: where STR$ puts its digits
    ldy #>$0100
    jsr fp_stfac
    lda #MT4                ; x again
    jsr mld
    jsr m_cos
    lda #<$0100             ; the sine / the cosine
    ldy #>$0100
    jmp fp_divmem

; ATN(x): 1/x above 1, then an odd polynomial on [0, 1]
fn_atn:
    lda FACSGN              ; ATN(-x) = -ATN(x): keep the sign
    pha
    lda #0
    sta FACSGN
    sta MSGN                ; no inversion so far
    lda FACEXP
    cmp #$81
    bcc ma_le1              ; |x| < 1
    lda #<fc_one
    ldy #>fc_one
    jsr fp_divmem           ; 1 / |x|
    dec MSGN                ; bit 7: 1/x was taken
ma_le1:
    lda #<atn_tab
    ldy #>atn_tab
    jsr poly_odd            ; ATN on [0, 1]
    bit MSGN
    bpl ma_sign
    lda #<c_pi2
    ldy #>c_pi2
    jsr fp_submem           ; pi/2 - ATN(1/x)
ma_sign:
    pla
    sta FACSGN
    rts

.include "../basic/mathtab2.asm"
.zp off
