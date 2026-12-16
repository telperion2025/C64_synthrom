; File statements OPEN, CLOSE, CMD, PRINT#, INPUT# (in free KERNAL space:
; see kernal.asm)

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
    jsr frmevl
    jsr chkstr
    jsr str_free
    ldx INDEX
    ldy INDEX+1
    jsr $FFBD
op_go:
    lda LSVTOK
    ldx LSVDEV
    ldy LSVSA
    jsr $FFBA
    jsr $FFC0
    bcs io_err
    rts

; CLOSE lfn
bas_close:
    jsr getbyt
    txa
    jmp $FFC3

; KERNAL error A -> the BASIC error of the same number (0: BREAK)
io_err:
    tax
    bne ie_go
    ldx #ERR_BREAK
ie_go:
    jmp basic_error

; CMD lfn[,list]: output goes to the file until PRINT# or an error
do_cmd:
    jsr cmd_open
    beq cmd_done
    jsr chkcom
    jmp do_print
cmd_done:
    rts

; PRINT# lfn[,list]
do_printf:
    jsr cmd_open
    beq pf_go
    jsr chkcom
pf_go:
    jsr do_print
    jmp chan_off

; lfn: output to it; Z set when the statement ends
cmd_open:
    jsr getbyt
    stx CHANNL
    jsr $FFC9
    bcs io_err
    jmp CHRGOT

; INPUT# lfn,var[,var...] (GET# is with GET)
do_inputf:
    jsr chk_in
    jsr in_body
    jmp chan_off

; lfn, : input from it
chk_in:
    jsr getbyt
    stx CHANNL
    jsr $FFC6
    bcs io_err
    jmp chkcom
