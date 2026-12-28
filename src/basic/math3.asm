; BASIC functions in free KERNAL space, part 3 (see math.asm): SQR, RND.

; SQR(x)
.zp on                  ; (the KERNAL assembles with it off)

fn_sqr:
    jsr fp_sign
    beq msq_done
    bmi msq_illq
    jsr mst1
    lda FACEXP              ; first guess: the exponent halved
    clc
    adc #$80
    ror a
    sta FACEXP
    lda #5
    sta MSGN
msq_loop:
    jsr mst4
    lda #MT1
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


; RND(x), the documented law: x > 0 the seed (5-byte float at RNDX) times
; 11879546 plus 3.927677739E-8; x < 0 x itself; x = 0 CIA 1's timers as the
; mantissa. Then the four mantissa bytes are taken in reverse order, the
; exponent byte goes below them, and the result is normalized from
; exponent $80 (0 <= result < 1). It becomes the new seed and the value.
fn_rnd:
    jsr fp_sign
    bmi mr_scr
    bne mr_next
    ldx #3
mr_clk:
    lda $DC04,x
    sta $62,x
    dex
    bpl mr_clk
    bmi mr_scr              ; (always)
mr_mul:
    .byte $98,$35,$44,$7A,$00   ; 11879546
mr_add:
    .byte $68,$28,$B1,$46,$00   ; 3.927677739E-8
; (two constants of the logarithm, so that the next step is at $E0BE:
; games call it there for a random number without the sign test)
.include "../basic/mathtab4.asm"
mr_next:                    ; $E0BE
    lda #<RNDX
    jsr mld
    lda #<mr_mul
    ldy #>mr_mul
    jsr fp_mulmem
    lda #<mr_add
    ldy #>mr_add
    jsr fp_addmem
mr_scr:
    ldx $65
    lda $62
    stx $62
    sta $65
    ldx $64
    lda $63
    stx $63
    sta $64
    lda FACEXP
    sta FACOV
    lda #$80
    sta FACEXP
    lsr FACSGN              ; positive ($FF -> $7F: bit 7 is the sign)
    jsr fp_norm
    ldx #<RNDX
    jsr mst
    lda #<RNDX
    jmp mld

.include "../basic/mathtab3.asm"
.zp off
