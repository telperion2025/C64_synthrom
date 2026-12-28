; The keyword list (spellings in token order from $80; bit 7 marks each
; one's first letter, 0 ends the list) and the messages.

; Each keyword is one .byte, its first letter with bit 7 set, and a .text with
; the rest. Its token is $80 plus its place in the list; tables.asm has the
; handlers in the same order. The crunching (kw_match) takes the first entry
; that fits, so INPUT# has to stand before INPUT and PRINT# before PRINT.
kwtab:
    .byte $C5               ; $80 END
    .text "ND"
    .byte $C6               ; $81 FOR
    .text "OR"
    .byte $CE               ; $82 NEXT
    .text "EXT"
    .byte $C4               ; $83 DATA
    .text "ATA"
    .byte $C9               ; $84 INPUT#
    .text "NPUT#"
    .byte $C9               ; $85 INPUT
    .text "NPUT"
    .byte $C4               ; $86 DIM
    .text "IM"
    .byte $D2               ; $87 READ
    .text "EAD"
    .byte $CC               ; $88 LET
    .text "ET"
    .byte $C7               ; $89 GOTO
    .text "OTO"
    .byte $D2               ; $8A RUN
    .text "UN"
    .byte $C9               ; $8B IF
    .text "F"
    .byte $D2               ; $8C RESTORE
    .text "ESTORE"
    .byte $C7               ; $8D GOSUB
    .text "OSUB"
    .byte $D2               ; $8E RETURN
    .text "ETURN"
    .byte $D2               ; $8F REM
    .text "EM"
    .byte $D3               ; $90 STOP
    .text "TOP"
    .byte $CF               ; $91 ON
    .text "N"
    .byte $D7               ; $92 WAIT
    .text "AIT"
    .byte $CC               ; $93 LOAD
    .text "OAD"
    .byte $D3               ; $94 SAVE
    .text "AVE"
    .byte $D6               ; $95 VERIFY
    .text "ERIFY"
    .byte $C4               ; $96 DEF
    .text "EF"
    .byte $D0               ; $97 POKE
    .text "OKE"
    .byte $D0               ; $98 PRINT#
    .text "RINT#"
    .byte $D0               ; $99 PRINT
    .text "RINT"
    .byte $C3               ; $9A CONT
    .text "ONT"
    .byte $CC               ; $9B LIST
    .text "IST"
    .byte $C3               ; $9C CLR
    .text "LR"
    .byte $C3               ; $9D CMD
    .text "MD"
    .byte $D3               ; $9E SYS
    .text "YS"
    .byte $CF               ; $9F OPEN
    .text "PEN"
    .byte $C3               ; $A0 CLOSE
    .text "LOSE"
    .byte $C7               ; $A1 GET
    .text "ET"
    .byte $CE               ; $A2 NEW
    .text "EW"
; Words that only occur inside statements.
    .byte $D4               ; $A3 TAB(
    .text "AB("
    .byte $D4               ; $A4 TO
    .text "O"
    .byte $C6               ; $A5 FN
    .text "N"
    .byte $D3               ; $A6 SPC(
    .text "PC("
    .byte $D4               ; $A7 THEN
    .text "HEN"
    .byte $CE               ; $A8 NOT
    .text "OT"
    .byte $D3               ; $A9 STEP
    .text "TEP"
; The operators.
    .byte $AB               ; $AA +
    .byte $AD               ; $AB -
    .byte $AA               ; $AC *
    .byte $AF               ; $AD /
    .byte $DE               ; $AE ^ (up arrow)
    .byte $C1               ; $AF AND
    .text "ND"
    .byte $CF               ; $B0 OR
    .text "R"
    .byte $BE               ; $B1 >
    .byte $BD               ; $B2 =
    .byte $BC               ; $B3 <
; The functions.
    .byte $D3               ; $B4 SGN
    .text "GN"
    .byte $C9               ; $B5 INT
    .text "NT"
    .byte $C1               ; $B6 ABS
    .text "BS"
    .byte $D5               ; $B7 USR
    .text "SR"
    .byte $C6               ; $B8 FRE
    .text "RE"
    .byte $D0               ; $B9 POS
    .text "OS"
    .byte $D3               ; $BA SQR
    .text "QR"
    .byte $D2               ; $BB RND
    .text "ND"
    .byte $CC               ; $BC LOG
    .text "OG"
    .byte $C5               ; $BD EXP
    .text "XP"
    .byte $C3               ; $BE COS
    .text "OS"
    .byte $D3               ; $BF SIN
    .text "IN"
    .byte $D4               ; $C0 TAN
    .text "AN"
    .byte $C1               ; $C1 ATN
    .text "TN"
    .byte $D0               ; $C2 PEEK
    .text "EEK"
    .byte $CC               ; $C3 LEN
    .text "EN"
    .byte $D3               ; $C4 STR$
    .text "TR$"
    .byte $D6               ; $C5 VAL
    .text "AL"
    .byte $C1               ; $C6 ASC
    .text "SC"
    .byte $C3               ; $C7 CHR$
    .text "HR$"
    .byte $CC               ; $C8 LEFT$
    .text "EFT$"
    .byte $D2               ; $C9 RIGHT$
    .text "IGHT$"
    .byte $CD               ; $CA MID$
    .text "ID$"
    .byte $C7               ; $CB GO
    .text "O"
    .byte 0                 ; the end of the list
; The prompts of INPUT: "?? " when more is wanted starts one character before
; "? ".
in_qq:
    .text "?"
in_q:
    .text "? "
    .byte 0
redo_txt:
    .text "?REDO FROM START"
    .byte $0D,0             ; RETURN, end
extra_txt:
    .text "?EXTRA IGNORED"
    .byte $0D,0
lsv_oktext:
    .byte $0D               ; printed after VERIFY
    .text "OK"
    .byte $0D,0
; error messages in error-number order (1-30), as BASIC V2 words them (bit 7
; marks each one's first byte). A byte under $20 stands for a word of msg_words:
; its place there, from 1.
err_msgs:
    .byte w_too+$80         ; 1 TOO MANY FILES
    .text "MANY "
    .byte w_file
    .text "S"
    .byte w_file+$80        ; 2 FILE OPEN
    .text " OPEN"
    .byte w_file+$80        ; 3 FILE NOT OPEN
    .text " "
    .byte w_not
    .text "OPEN"
    .byte w_file+$80        ; 4 FILE NOT FOUND
    .text " "
    .byte w_not
    .text "FOUND"
    .byte w_device+$80      ; 5 DEVICE NOT PRESENT
    .byte w_not
    .text "PRESENT"
    .byte w_not+$80         ; 6 NOT INPUT FILE
    .text "INPUT "
    .byte w_file
    .byte w_not+$80         ; 7 NOT OUTPUT FILE
    .text "OUTPUT "
    .byte w_file
    .byte $CD               ; 8 MISSING FILE NAME
    .text "ISSING "
    .byte w_file
    .text " NAME"
    .byte w_illegal+$80     ; 9 ILLEGAL DEVICE NUMBER
    .byte w_device
    .text "NUMBER"
    .byte $CE               ; 10 NEXT WITHOUT FOR
    .text "EXT WITH"
    .byte w_out
    .text "FOR"
    .byte $D3               ; 11 SYNTAX
    .text "YNTAX"
    .byte $D2               ; 12 RETURN WITHOUT GOSUB
    .text "ETURN WITH"
    .byte w_out
    .text "GOSUB"
    .byte w_out+$80         ; 13 OUT OF DATA
    .text "OF DATA"
    .byte w_illegal+$80     ; 14 ILLEGAL QUANTITY
    .text "QUANTITY"
    .byte $CF               ; 15 OVERFLOW
    .text "VERFLOW"
    .byte w_out+$80         ; 16 OUT OF MEMORY
    .text "OF MEMORY"
    .byte $D5               ; 17 UNDEF'D STATEMENT
    .text "NDEF'D STATEMENT"
    .byte $C2               ; 18 BAD SUBSCRIPT
    .text "AD SUBSCRIPT"
    .byte $D2               ; 19 REDIM'D ARRAY
    .text "EDIM'D ARRAY"
    .byte $C4               ; 20 DIVISION BY ZERO
    .text "IVISION BY ZERO"
    .byte w_illegal+$80     ; 21 ILLEGAL DIRECT
    .text "DIRECT"
    .byte $D4               ; 22 TYPE MISMATCH
    .text "YPE MISMATCH"
    .byte $D3               ; 23 STRING TOO LONG
    .text "TRING "
    .byte w_too
    .text "LONG"
    .byte w_file+$80        ; 24 FILE DATA
    .text " DATA"
    .byte $C6               ; 25 FORMULA TOO COMPLEX
    .text "ORMULA "
    .byte w_too
    .text "COMPLEX"
    .byte $C3               ; 26 CAN'T CONTINUE
    .text "AN'T CONTINUE"
    .byte $D5               ; 27 UNDEF'D FUNCTION
    .text "NDEF'D FUNCTION"
    .byte $D6               ; 28 VERIFY
    .text "ERIFY"
    .byte $CC               ; 29 LOAD
    .text "OAD"
    .byte $C2               ; 30 BREAK
    .text "REAK"
    .byte 0                 ; the end of the list
; (its first blank shows as the gap after the message)
err_word:
    .text "  ERROR"
    .byte 0
err_in:
    .text " IN "
    .byte 0
.include "tables.asm"
; (last, so that READY. is in page $A3: programs find $A3 in $23)
banner:
    .byte $93               ; clear the screen
    .text "** C64 SYNTHETIC ROM **"
    .byte $0D
    .text "COPYRIGHT 2026 DEAD SILICON"
    .byte $0D
    .text "MIT LICENSE"
    .byte $0D,0             ; RETURN, end
ready_txt:
    .byte $0D               ; a new line first
    .text "READY."
    .byte $0D,0
brk_txt:
    .byte $0D
    .text "BREAK"
    .byte 0
    .byte 0,0,0,0           ; free
; Where each word starts in msg_words, counted from 1.
w_file    = 1
w_not     = 6
w_illegal = 11
w_out     = 20
w_too     = 25
w_device  = 30              ; (the last that can start under $20)
; (the words and the code after them end at $A39F: so no routine has to move)
.org $A367
msg_words:
    .text "FILE"
    .byte 0
    .text "NOT "
    .byte 0
    .text "ILLEGAL "
    .byte 0
    .text "OUT "
    .byte 0
    .text "TOO "
    .byte 0
    .text "DEVICE "
    .byte 0
; the character in A, or the word it stands for (called by tbl_print)
; (CHROUT keeps X and Y)
.org $A38C
txt_out:
    cmp #$20                ; a character of its own?
    bcs to_char
    tax                     ; no: the word at that place
to_word:
    lda msg_words+$FFFF,x   ; (- 1)
    beq to_done             ; the 0 after it
    jsr CHROUT
    inx
    bne to_word             ; (always)
to_char:
    jmp CHROUT
to_done:
    rts
