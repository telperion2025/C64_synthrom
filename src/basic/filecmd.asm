; File statements CMD, PRINT# and INPUT#

; KERNAL error A -> the BASIC error of the same number (0: BREAK)
io_err:
    tax
    bne ie_go
    ldx #ERR_BREAK          ; 0: the STOP key
ie_go:
    jmp basic_error

; CMD lfn[,list]: output goes to the file until PRINT# or an error
do_cmd:
    jsr cmd_open
    beq cmd_done            ; nothing to print
    jsr chkcom              ; ","
    jmp do_print            ; the list, as PRINT does it
cmd_done:
    rts

; PRINT# lfn[,list]
do_printf:
    jsr cmd_open
    beq pf_go
    jsr chkcom              ; ","
pf_go:
    jsr do_print
    jmp chan_off            ; output back to the screen

; lfn: output to it; Z set when the statement ends
cmd_open:
    jsr getbyt
    stx CHANNL              ; (PRINT and errors look there)
    jsr $FFC9               ; CHKOUT
    bcs io_err              ; no such file, or not for output
    jmp CHRGOT

; INPUT# lfn,var[,var...] (GET# is with GET)
do_inputf:
    jsr chk_in              ; input from the file
    jsr in_body             ; the variables, as INPUT does it
    jmp chan_off            ; input back to the keyboard

; lfn, : input from it
chk_in:
    jsr getbyt
    stx CHANNL              ; (no prompt while this is not 0)
    jsr $FFC6               ; CHKIN
    bcs io_err
    jmp chkcom              ; ","
