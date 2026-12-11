; Clean-room BASIC stub (M1): banner + READY. + key echo. Own dialect comes at M2.

.org $A000
    jmp basic_cold

basic_cold:
    ldx #0
banner_loop:
    lda banner,x
    beq banner_done
    jsr $FFD2
    inx
    bne banner_loop
banner_done:
    ldx #0
ready_loop:
    lda ready,x
    beq ready_done
    jsr $FFD2
    inx
    bne ready_loop
ready_done:
    lda #$FF
    sta $39
    sta $3A
main_loop:
    jsr $FFCC
    beq main_loop
    jsr $FFD2
    jmp main_loop

banner:
    .byte $93
    .text "**** SYNTH C64 BASIC V2 ****"
    .byte $0D,$0D,0
ready:
    .text "READY."
    .byte $0D,0
