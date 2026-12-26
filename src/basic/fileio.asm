; File statements OPEN and CLOSE (in free KERNAL space: see kernal.asm)

; --- files ------------------------------------------------------------------------
; OPEN lfn[,device[,secondary[,"name"]]]
bas_open:
    lda #0
    jsr $FFBD               ; SETNAM: none yet
    jsr getbyt
    stx LSVTOK
    lda #1
    sta LSVDEV
    lda #0
    sta LSVSA
    jsr lsv_devsa
    bne op_go
    jsr frm_nam
op_go:
    lda LSVTOK
    ldx LSVDEV
    ldy LSVSA
    jsr $FFBA
    jsr $FFC0
    bcc op_ok
    jmp io_err
op_ok:
    rts

; CLOSE lfn
bas_close:
    jsr getbyt
    txa
    jmp $FFC3
