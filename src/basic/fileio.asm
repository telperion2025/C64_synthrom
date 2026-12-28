; File statements OPEN and CLOSE (in free KERNAL space: see kernal.asm)

; --- files ------------------------------------------------------------------------
; OPEN lfn[,device[,secondary[,"name"]]]
bas_open:
    lda #0                  ; length 0
    jsr $FFBD               ; SETNAM: none yet
    jsr getbyt              ; the file number
    stx LSVTOK              ; (kept there while the rest is read)
    lda #1                  ; device 1, the tape
    sta LSVDEV
    lda #0                  ; secondary address 0
    sta LSVSA
    jsr lsv_devsa           ; [,device[,secondary]]
    bne op_go               ; no more commas: no name
    jsr frm_nam             ; the name
op_go:
    lda LSVTOK
    ldx LSVDEV
    ldy LSVSA
    jsr $FFBA               ; SETLFS
    jsr $FFC0               ; OPEN
    bcc op_ok               ; C clear: it worked
    jmp io_err              ; A = the KERNAL's error number
op_ok:
    rts
