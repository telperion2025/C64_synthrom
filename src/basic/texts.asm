; The keyword list (token, spelling, 0) and the messages.

kwtab:
    .byte $80
    .text "END"
    .byte 0
    .byte $81
    .text "FOR"
    .byte 0
    .byte $82
    .text "NEXT"
    .byte 0
    .byte $83
    .text "DATA"
    .byte 0
    .byte $84
    .text "INPUT#"
    .byte 0
    .byte $85
    .text "INPUT"
    .byte 0
    .byte $86
    .text "DIM"
    .byte 0
    .byte $87
    .text "READ"
    .byte 0
    .byte $88
    .text "LET"
    .byte 0
    .byte $89
    .text "GOTO"
    .byte 0
    .byte $8A
    .text "RUN"
    .byte 0
    .byte $8B
    .text "IF"
    .byte 0
    .byte $8C
    .text "RESTORE"
    .byte 0
    .byte $8D
    .text "GOSUB"
    .byte 0
    .byte $8E
    .text "RETURN"
    .byte 0
    .byte $8F
    .text "REM"
    .byte 0
    .byte $90
    .text "STOP"
    .byte 0
    .byte $91
    .text "ON"
    .byte 0
    .byte $92
    .text "WAIT"
    .byte 0
    .byte $93
    .text "LOAD"
    .byte 0
    .byte $94
    .text "SAVE"
    .byte 0
    .byte $95
    .text "VERIFY"
    .byte 0
    .byte $96
    .text "DEF"
    .byte 0
    .byte $97
    .text "POKE"
    .byte 0
    .byte $98
    .text "PRINT#"
    .byte 0
    .byte $99
    .text "PRINT"
    .byte 0
    .byte $9A
    .text "CONT"
    .byte 0
    .byte $9B
    .text "LIST"
    .byte 0
    .byte $9C
    .text "CLR"
    .byte 0
    .byte $9D
    .text "CMD"
    .byte 0
    .byte $9E
    .text "SYS"
    .byte 0
    .byte $9F
    .text "OPEN"
    .byte 0
    .byte $A0
    .text "CLOSE"
    .byte 0
    .byte $A1
    .text "GET"
    .byte 0
    .byte $A2
    .text "NEW"
    .byte 0
    .byte $A3
    .text "TAB("
    .byte 0
    .byte $A4
    .text "TO"
    .byte 0
    .byte $A5
    .text "FN"
    .byte 0
    .byte $A6
    .text "SPC("
    .byte 0
    .byte $A7
    .text "THEN"
    .byte 0
    .byte $A8
    .text "NOT"
    .byte 0
    .byte $A9
    .text "STEP"
    .byte 0
    .byte $AA
    .text "+"
    .byte 0
    .byte $AB
    .text "-"
    .byte 0
    .byte $AC
    .text "*"
    .byte 0
    .byte $AD
    .text "/"
    .byte 0
    .byte $AE
    .text "^"
    .byte 0
    .byte $AF
    .text "AND"
    .byte 0
    .byte $B0
    .text "OR"
    .byte 0
    .byte $B1
    .text ">"
    .byte 0
    .byte $B2
    .text "="
    .byte 0
    .byte $B3
    .text "<"
    .byte 0
    .byte $B4
    .text "SGN"
    .byte 0
    .byte $B5
    .text "INT"
    .byte 0
    .byte $B6
    .text "ABS"
    .byte 0
    .byte $B7
    .text "USR"
    .byte 0
    .byte $B8
    .text "FRE"
    .byte 0
    .byte $B9
    .text "POS"
    .byte 0
    .byte $BA
    .text "SQR"
    .byte 0
    .byte $BB
    .text "RND"
    .byte 0
    .byte $BC
    .text "LOG"
    .byte 0
    .byte $BD
    .text "EXP"
    .byte 0
    .byte $BE
    .text "COS"
    .byte 0
    .byte $BF
    .text "SIN"
    .byte 0
    .byte $C0
    .text "TAN"
    .byte 0
    .byte $C1
    .text "ATN"
    .byte 0
    .byte $C2
    .text "PEEK"
    .byte 0
    .byte $C3
    .text "LEN"
    .byte 0
    .byte $C4
    .text "STR$"
    .byte 0
    .byte $C5
    .text "VAL"
    .byte 0
    .byte $C6
    .text "ASC"
    .byte 0
    .byte $C7
    .text "CHR$"
    .byte 0
    .byte $C8
    .text "LEFT$"
    .byte 0
    .byte $C9
    .text "RIGHT$"
    .byte 0
    .byte $CA
    .text "MID$"
    .byte 0
    .byte $CB
    .text "GO"
    .byte 0
    .byte 0
banner:
    .byte $93
    .text "**** SYNTH C64 BASIC V2 ****"
    .byte $0D,0
ready_txt:
    .byte $0D
    .text "READY."
    .byte $0D,0
brk_txt:
    .byte $0D
    .text "BREAK"
    .byte 0
in_q:
    .text "? "
    .byte 0
in_qq:
    .text "?? "
    .byte 0
redo_txt:
    .text "?REDO FROM START"
    .byte $0D,0
extra_txt:
    .text "?EXTRA IGNORED"
    .byte $0D,0
lsv_oktext:
    .byte $0D
    .text "OK"
    .byte $0D,0
; error messages in error-number order (1-30), as BASIC V2 words them
err_msgs:
    .text "TOO MANY FILES"
    .byte 0
    .text "FILE OPEN"
    .byte 0
    .text "FILE NOT OPEN"
    .byte 0
    .text "FILE NOT FOUND"
    .byte 0
    .text "DEVICE NOT PRESENT"
    .byte 0
    .text "NOT INPUT FILE"
    .byte 0
    .text "NOT OUTPUT FILE"
    .byte 0
    .text "MISSING FILE NAME"
    .byte 0
    .text "ILLEGAL DEVICE NUMBER"
    .byte 0
    .text "NEXT WITHOUT FOR"
    .byte 0
    .text "SYNTAX"
    .byte 0
    .text "RETURN WITHOUT GOSUB"
    .byte 0
    .text "OUT OF DATA"
    .byte 0
    .text "ILLEGAL QUANTITY"
    .byte 0
    .text "OVERFLOW"
    .byte 0
    .text "OUT OF MEMORY"
    .byte 0
    .text "UNDEF'D STATEMENT"
    .byte 0
    .text "BAD SUBSCRIPT"
    .byte 0
    .text "REDIM'D ARRAY"
    .byte 0
    .text "DIVISION BY ZERO"
    .byte 0
    .text "ILLEGAL DIRECT"
    .byte 0
    .text "TYPE MISMATCH"
    .byte 0
    .text "STRING TOO LONG"
    .byte 0
    .text "FILE DATA"
    .byte 0
    .text "FORMULA TOO COMPLEX"
    .byte 0
    .text "CAN'T CONTINUE"
    .byte 0
    .text "UNDEF'D FUNCTION"
    .byte 0
    .text "VERIFY"
    .byte 0
    .text "LOAD"
    .byte 0
    .text "BREAK"
    .byte 0
err_word:
    .text "  ERROR"
    .byte 0
err_in:
    .text " IN "
    .byte 0
