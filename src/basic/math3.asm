; BASIC functions in free KERNAL space, part 3 (see math.asm): SQR, RND.

; SQR(x)
.zp on                  ; (the KERNAL assembles with it off)

fn_sqr:
    jsr fp_sign
    beq msq_done
    bmi msq_illq
    ldx #MT3
    jsr mst                 ; x
    lda FACEXP              ; first guess: the exponent halved
    clc
    adc #$80
    ror a
    sta FACEXP
    lda #5
    sta MSGN
msq_loop:
    ldx #MT4
    jsr mst                 ; g
    lda #MT3
    ldy #0
    jsr fp_divmem           ; x / g
    lda #MT4
    ldy #0
    jsr fp_addmem
    dec FACEXP              ; (x / g + g) / 2
    dec MSGN
    bne msq_loop
msq_done:
    rts
msq_illq:
    jmp illq_err


; RND(x): x > 0 the next number, x = 0 a new state from the CIA timers,
; x < 0 a new state from x. The state: a 32-bit Galois shift register
; (x^32 + x^22 + x^2 + x + 1, never 0), high byte first, stepped 32 times
; per number.
fn_rnd:
    jsr fp_sign
    beq mr_clock
    bpl mr_next
    ldx #3                  ; the mantissa (its top bit is set: never 0)
mr_seed:
    lda $62,x
    sta RNDX,x
    dex
    bpl mr_seed
    lda FACEXP
    eor RNDX+3
    sta RNDX+3
    jmp mr_next
mr_clock:
    ldx #3
mr_clk:
    lda $DC04,x
    sta RNDX,x
    dex
    bpl mr_clk
    lda #$40
    ora RNDX
    sta RNDX
mr_next:
    ldy #32
mr_step:
    lsr RNDX
    ror RNDX+1
    ror RNDX+2
    ror RNDX+3
    bcc mr_nox
    ldx #3
mr_tap:
    lda RNDX,x
    eor mr_taps,x
    sta RNDX,x
    dex
    bpl mr_tap
mr_nox:
    dey
    bne mr_step
    ldx #3                  ; FAC = state / 2^32
mr_fac:
    lda RNDX,x
    sta $62,x
    dex
    bpl mr_fac
    lda #$80
    sta FACEXP
    lda #0
    sta FACSGN
    sta FACOV
    jmp fp_norm
mr_taps:
    .byte $80,$20,$00,$03

.include "../basic/mathtab3.asm"
.zp off
