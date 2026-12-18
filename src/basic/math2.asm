; BASIC functions in free KERNAL space, part 2 (see math.asm): ^, SIN, COS,
; TAN, ATN.

; x ^ y: FAC = ARG ^ FAC (the evaluator's operator table points here)
.zp on                  ; (the KERNAL assembles with it off)

m_pow:
    jsr fp_sign
    bne pw_y
    lda #<fc_one            ; x ^ 0 = 1
    ldy #>fc_one
    jmp fp_ldfac
pw_y:
    ldx #MT4
    jsr mst                 ; y
    jsr fp_argfac           ; x
    lda #0
    sta MSGN
    jsr fp_sign
    beq pw_done             ; 0 ^ y: 0, also for y < 0 (as stock)
    bpl pw_pos
    lda #0                  ; x < 0: y must be whole; odd y: negative
    sta FACSGN
    ldx #MT3
    jsr mst
    lda #MT4
    jsr mld
    jsr fp_int
    lda #MT4
    ldy #0
    jsr fp_cmpmem
    bne pw_illq
    jsr fp_qint
    lda $65
    lsr a
    ror MSGN
    lda #MT3
    jsr mld
pw_pos:
    jsr m_log
    lda #MT4
    ldy #0
    jsr fp_mulmem
    jsr m_exp
    bit MSGN
    bpl pw_done
    jmp fp_neg
pw_illq:
    jmp illq_err
pw_done:
    rts

; COS(x), SIN(x), TAN(x)
fn_cos:                     ; ($E264, seven bytes before SIN, as stock)
m_cos:
    lda #<c_pi2
    ldy #>c_pi2
    jsr fp_addmem
fn_sin:
m_sin:
    lda #<c_r2pi
    ldy #>c_r2pi
    jsr fp_mulmem           ; u = x / 2pi
    ldx #MT1
    jsr mst
    jsr fp_int
    lda #MT1
    ldy #0
    jsr fp_submem           ; v = u - INT(u), in [0, 1)
    lda #<fc_half
    ldy #>fc_half
    jsr fp_submem           ; r = 1/2 - v: SIN(2 pi r) is the same
    lda FACSGN
    pha
    lda #0
    sta FACSGN
    lda FACEXP
    cmp #$7F
    bcc ms_fold             ; |r| < 1/4
    lda #<fc_half
    ldy #>fc_half
    jsr fp_submem           ; 1/2 - |r|
ms_fold:
    pla
    sta FACSGN
    lda #<sin_tab
    ldy #>sin_tab
    jmp poly_odd
fn_tan:
    ldx #MT4
    jsr mst
    jsr m_sin
    ldx #MT3
    jsr mst
    lda #MT4
    jsr mld
    jsr m_cos
    lda #MT3
    ldy #0
    jmp fp_divmem

; ATN(x): 1/x above 1, then an odd polynomial on [0, 1]
fn_atn:
    lda FACSGN
    pha
    lda #0
    sta FACSGN
    sta MSGN
    lda FACEXP
    cmp #$81
    bcc ma_le1              ; |x| < 1
    lda #<fc_one
    ldy #>fc_one
    jsr fp_divmem           ; 1 / |x|
    dec MSGN
ma_le1:
    lda #<atn_tab
    ldy #>atn_tab
    jsr poly_odd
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
