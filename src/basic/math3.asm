; BASIC functions in free KERNAL space, part 3 (see math.asm): SQR, RND.

; SQR(x)
; Newton: if g is a guess for the root, (x / g + g) / 2 is a better one; the
; number of correct digits doubles each time, so five rounds are enough.
.zp on                  ; (the KERNAL assembles with it off)

fn_sqr:
    jsr fp_sign
    beq msq_done            ; SQR(0) = 0
    bmi msq_illq
    jsr mst1                ; MT1 = x
    lda FACEXP              ; first guess: the exponent halved
    clc
    adc #$80                ; (exponent + $80) / 2
    ror a
    sta FACEXP
    lda #5                  ; five rounds
    sta MSGN                ; 0-255, unsigned
msq_loop:
    jsr mst4                ; MT4 = g
    lda #MT1
    ldy #0
    jsr fp_divmem           ; x / g
    lda #MT4                ; + g
    ldy #0
    jsr fp_addmem
    dec FACEXP              ; (x / g + g) / 2
    dec MSGN                ; one round less
    bne msq_loop
msq_done:
    rts
msq_illq:
    jmp illq_err            ; ?ILLEGAL QUANTITY


; RND(x), the documented law: x > 0 the seed (5-byte float at RNDX) times
; 11879546 plus 3.927677739E-8; x < 0 x itself; x = 0 CIA 1's timers as the
; mantissa. Then the four mantissa bytes are taken in reverse order, the
; exponent byte goes below them, and the result is normalized from
; exponent $80 (0 <= result < 1). It becomes the new seed and the value.
fn_rnd:
    jsr fp_sign
    bmi mr_scr              ; negative: x itself is the start
    bne mr_next             ; positive: from the last value
    ldx #3                  ; zero: from the timers
mr_clk:
    lda $DC04,x             ; CIA 1, timers A and B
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
    lda #<RNDX              ; FAC = the seed
    jsr mld
    lda #<mr_mul            ; times 11879546
    ldy #>mr_mul
    jsr fp_mulmem
    lda #<mr_add            ; plus a very small number
    ldy #>mr_add
    jsr fp_addmem
; shuffle: $62 <-> $65, $63 <-> $64
mr_scr:
    ldx $65                 ; the last byte
    lda $62                 ; and the first
    stx $62                 ; change places
    sta $65
    ldx $64                 ; the third
    lda $63                 ; and the second
    stx $63                 ; change places
    sta $64
    lda FACEXP              ; the old exponent becomes the lowest byte
    sta FACOV
    lda #$80                ; a value from 0 up to 1
    sta FACEXP
    lsr FACSGN              ; positive ($FF -> $7F: bit 7 is the sign)
    jsr fp_norm
    ldx #<RNDX              ; the new seed, rounded
    jsr mst
    lda #<RNDX              ; and the same number as the result
    jmp mld

.include "../basic/mathtab3.asm"
.zp off
