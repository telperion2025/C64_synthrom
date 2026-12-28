; File statements CMD, PRINT# and INPUT#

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
