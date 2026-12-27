; The keyword list (spellings in token order from $80; bit 7 marks each
; one's first letter, 0 ends the list) and the messages.

kwtab:
    .byte $C5
    .text "ND"
    .byte $C6
    .text "OR"
    .byte $CE
    .text "EXT"
    .byte $C4
    .text "ATA"
    .byte $C9
    .text "NPUT#"
    .byte $C9
    .text "NPUT"
    .byte $C4
    .text "IM"
    .byte $D2
    .text "EAD"
    .byte $CC
    .text "ET"
    .byte $C7
    .text "OTO"
    .byte $D2
    .text "UN"
    .byte $C9
    .text "F"
    .byte $D2
    .text "ESTORE"
    .byte $C7
    .text "OSUB"
    .byte $D2
    .text "ETURN"
    .byte $D2
    .text "EM"
    .byte $D3
    .text "TOP"
    .byte $CF
    .text "N"
    .byte $D7
    .text "AIT"
    .byte $CC
    .text "OAD"
    .byte $D3
    .text "AVE"
    .byte $D6
    .text "ERIFY"
    .byte $C4
    .text "EF"
    .byte $D0
    .text "OKE"
    .byte $D0
    .text "RINT#"
    .byte $D0
    .text "RINT"
    .byte $C3
    .text "ONT"
    .byte $CC
    .text "IST"
    .byte $C3
    .text "LR"
    .byte $C3
    .text "MD"
    .byte $D3
    .text "YS"
    .byte $CF
    .text "PEN"
    .byte $C3
    .text "LOSE"
    .byte $C7
    .text "ET"
    .byte $CE
    .text "EW"
    .byte $D4
    .text "AB("
    .byte $D4
    .text "O"
    .byte $C6
    .text "N"
    .byte $D3
    .text "PC("
    .byte $D4
    .text "HEN"
    .byte $CE
    .text "OT"
    .byte $D3
    .text "TEP"
    .byte $AB
    .byte $AD
    .byte $AA
    .byte $AF
    .byte $DE
    .byte $C1
    .text "ND"
    .byte $CF
    .text "R"
    .byte $BE
    .byte $BD
    .byte $BC
    .byte $D3
    .text "GN"
    .byte $C9
    .text "NT"
    .byte $C1
    .text "BS"
    .byte $D5
    .text "SR"
    .byte $C6
    .text "RE"
    .byte $D0
    .text "OS"
    .byte $D3
    .text "QR"
    .byte $D2
    .text "ND"
    .byte $CC
    .text "OG"
    .byte $C5
    .text "XP"
    .byte $C3
    .text "OS"
    .byte $D3
    .text "IN"
    .byte $D4
    .text "AN"
    .byte $C1
    .text "TN"
    .byte $D0
    .text "EEK"
    .byte $CC
    .text "EN"
    .byte $D3
    .text "TR$"
    .byte $D6
    .text "AL"
    .byte $C1
    .text "SC"
    .byte $C3
    .text "HR$"
    .byte $CC
    .text "EFT$"
    .byte $D2
    .text "IGHT$"
    .byte $CD
    .text "ID$"
    .byte $C7
    .text "O"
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
; error messages in error-number order (1-30), as BASIC V2 words them (bit
; 7 marks each one's first letter)
err_msgs:
    .byte $D4
    .text "OO MANY FILES"
    .byte $C6
    .text "ILE OPEN"
    .byte $C6
    .text "ILE NOT OPEN"
    .byte $C6
    .text "ILE NOT FOUND"
    .byte $C4
    .text "EVICE NOT PRESENT"
    .byte $CE
    .text "OT INPUT FILE"
    .byte $CE
    .text "OT OUTPUT FILE"
    .byte $CD
    .text "ISSING FILE NAME"
    .byte $C9
    .text "LLEGAL DEVICE NUMBER"
    .byte $CE
    .text "EXT WITHOUT FOR"
    .byte $D3
    .text "YNTAX"
    .byte $D2
    .text "ETURN WITHOUT GOSUB"
    .byte $CF
    .text "UT OF DATA"
    .byte $C9
    .text "LLEGAL QUANTITY"
    .byte $CF
    .text "VERFLOW"
    .byte $CF
    .text "UT OF MEMORY"
    .byte $D5
    .text "NDEF'D STATEMENT"
    .byte $C2
    .text "AD SUBSCRIPT"
    .byte $D2
    .text "EDIM'D ARRAY"
    .byte $C4
    .text "IVISION BY ZERO"
    .byte $C9
    .text "LLEGAL DIRECT"
    .byte $D4
    .text "YPE MISMATCH"
    .byte $D3
    .text "TRING TOO LONG"
    .byte $C6
    .text "ILE DATA"
    .byte $C6
    .text "ORMULA TOO COMPLEX"
    .byte $C3
    .text "AN'T CONTINUE"
    .byte $D5
    .text "NDEF'D FUNCTION"
    .byte $D6
    .text "ERIFY"
    .byte $CC
    .text "OAD"
    .byte $C2
    .text "REAK"
    .byte 0
err_word:
    .text "  ERROR"
    .byte 0
err_in:
    .text " IN "
    .byte 0
.include "tables.asm"
; (last, so that READY. is in page $A3: programs find $A3 in $23)
banner:
    .byte $93
    .text "C64 SYNTHETIC ROM"
    .byte $0D,0
    .byte 0,0,0,0,0,0,0,0,0,0,0     ; free (the texts below keep their addresses)
ready_txt:
    .byte $0D
    .text "READY."
    .byte $0D,0
brk_txt:
    .byte $0D
    .text "BREAK"
    .byte 0
