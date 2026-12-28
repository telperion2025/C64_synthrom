; Clean-room BASIC for the C64, token-compatible with BASIC V2. Written from
; the documented behaviour (C64 User's Guide, Programmer's Reference Guide,
; the documented zero page and vectors) and black-box comparison with the
; stock ROM in VICE; no stock code was read or copied.
;
; This file: equates, cold and warm start, the main loop (line input,
; crunching, storing program lines), LIST, errors, and the ROM layout.
; exec.asm runs statements, eval.asm evaluates expressions, io.asm holds
; LOAD/SAVE/VERIFY, SYS, POKE, WAIT, USR, TI$ and garbage collection, and
; fp*.asm is the floating-point package.

;
; HOW THE PARTS WORK TOGETHER
; - A line typed at READY. is read into BUF ($0200), crunched (keywords become
;   one-byte tokens) and then either stored in the program or run on the spot.
; - The text being run is read through CHRGET at $0073, a routine in the zero
;   page whose operand TXTPTR ($7A) is the position in the text. It returns
;   the next character that is not a space: C clear = a digit, Z set = the end
;   of the statement (":" or the 0 that ends a line).
; - Numbers are computed in FAC, the floating accumulator at $61-$66, with ARG
;   at $69-$6E as the second operand. Variables hold five-byte packed numbers,
;   two-byte integers, or three-byte string descriptors (length, address).
; - A program line in memory is: link to the next line (2 bytes), line number
;   (2 bytes), crunched text, 0. A link whose high byte is 0 ends the program.
; - Memory from the bottom: program (TXTTAB), variables (VARTAB), arrays
;   (ARYTAB), free space (STREND), strings (FRETOP, growing down from MEMSIZ).
.zp on              ; zero-page operands use zero-page addressing

; the KERNAL image's labels as K_<label>: the transcendental functions live
; in free KERNAL space (math*.asm)
.import "../kernal/kernal.asm" K_ *

; --- zero page (the documented BASIC locations) ---------------------------
ADRAY1 = $03        ; vector: FAC to integer in A (high) / Y (low)
ADRAY2 = $05        ; vector: integer in A / Y to FAC
SCR1   = $07        ; scratch: evaluator operator, crunch output index
SCR2   = $08        ; scratch: relational mask
GCY    = $09        ; garbage collector only
GCLEN  = $0A
MODE   = $0B        ; crunch: $80 quotes, $40 DATA, $20 REM
GCDONE = $0C        ; str_alloc: collected already
VALTYP = $0D        ; $FF string, $00 number
INTFLG = $0E        ; $80 integer variable
QUOTE  = $0B        ; LIST: inside quotes
RSVD   = $10        ; reserved variable: 1 TI, 2 TI$, 3 ST
CHANNL = $13        ; current output channel (0 screen)
LINNUM = $14        ; line number / address
TEMPPT = $16        ; next free temporary string descriptor
TEMPST = $19        ; three descriptors, $19-$21
INDEX  = $22        ; pointer (also the float package's operand pointer)
INDEX2 = $24                ; a second pointer
TXTTAB = $2B        ; start of the program
VARTAB = $2D        ; start of variables
ARYTAB = $2F        ; start of arrays
STREND = $31        ; end of arrays
FRETOP = $33        ; bottom of the string heap
FRESPC = $35        ; last string allocated
MEMSIZ = $37        ; top of BASIC memory
CURLIN = $39        ; line being run; high byte $FF in direct mode
OLDLIN = $3B        ; CONT: line
OLDTXT = $3D        ; CONT: text pointer (high byte 0: can't continue)
INPFLG = $11        ; READ $98, INPUT 0
INSTMT = $17        ; INPUT: start of the statement, for REDO FROM START
DATLIN = $3F        ; READ: line of the DATA being read
DATPTR = $41        ; READ: position in the DATA
INPPTR = $43        ; INPUT / READ: position in the answer or DATA
VARNAM = $45        ; variable name, two bytes
VARPNT = $47        ; its value
FORPNT = $49        ; assignment target / FOR variable
M5A0 = $4B          ; SYS/POKE/WAIT/TI$: 24-bit accumulator
M5A1 = $4C
M5A2 = $4D
M5T0 = $50          ; 24-bit temporary
M5T1 = $51
M5T2 = $57
M5D  = $59          ; divisor / count
ARES   = $4B        ; arrays: element count, offset, size (2 bytes)
ANDIM  = $4D        ; arrays: number of subscripts
A2N    = $50        ; arrays: bytes of subscripts (2 per subscript)
AFLAG  = $51        ; arrays: $80 for DIM
ESIZE  = $12        ; arrays: bytes per element
AM1    = $26        ; arrays: multiplication operands (not across a
AM2    = $28        ; collection)
GCEND  = $26        ; collection: end of the array being scanned
PTRA   = $53        ; general pointers (stock leaves $4E-$52 at 0 when a program is
PTRB   = $4E        ; RUN, and programs count on it: the relinking leaves PTRB 0)
CNT    = $0F        ; (two bytes)
MVTO   = $58        ; block move: end of the new place, end of the block and
MVEND  = $5A        ; its start (the published pointers of $A3BF)
MVLO   = $5F
RET    = $55        ; push_fac: the caller's return address
TMPF   = $57        ; five-byte packed scratch, $57-$5B
SALEN  = $5C        ; str_alloc: length
LSVTOK = $93        ; LOAD / SAVE / VERIFY (OPEN: the file number) while the
LSVDEV = $BA        ; arguments are parsed: the KERNAL's own VERCK, FA and SA,
LSVSA  = $B9        ; which number parsing leaves alone ($5D-$60 it does not)
LSTEND = $5A        ; LIST: last line
STRL   = $5A        ; string compare: left length
FACEXP = $61        ; floating accumulator
FACSGN = $66                ; bit 7 = the sign (mantissa: $62-$65)
FACOV  = $70                ; the byte below the mantissa, for rounding
ARGEXP = $69                ; exponent of ARG (mantissa: $6A-$6D)
ARGSGN = $6E                ; sign of ARG
ARGOV  = $68                ; the rounding byte of ARG
FPPTR  = $22                ; pointer to a packed operand (same as INDEX)
FPRES  = $26                ; product or quotient being built
FPCNT  = $67                ; loop counter
FPTMP  = $71                ; scratch
FPCUT  = $72                ; scratch
EVOP   = $5D        ; evaluator: operator being pushed (never $02: it is the
                    ; one byte stock leaves alone, and interrupts use it)
FODEXP = $5D        ; decimal exponent while a number is converted
FOIDX  = $5E        ; FIN: digits after the point; FOUT: output index
FOFLAG = $5F        ; FIN: bit 7 point seen, bit 6 minus sign
FOEXP  = $60        ; FIN: the E exponent
TXTPTR = $7A                ; position in the program text
CHRGET = $0073              ; next character
CHRGOT = $0079              ; the same character again

FOBUF  = $0100      ; FOUT writes the text here (the documented place)
FODIG  = $0110      ; FOUT's nine digits before they are laid out
FOTXT  = $0101      ; the text after the sign column
BUF    = $0200      ; input buffer
BUFM1  = $01FF      ; BUF - 1
BUFLEN = 88         ; the longest line INLIN takes (BUF runs to $0258)
STKTOP = $FA        ; empty BASIC stack
STKMIN = $40        ; below this: out of memory

IERROR = $0300      ; BASIC vectors
IMAIN  = $0302              ; main loop: read a line
ICRNCH = $0304              ; crunch a line
IQPLOP = $0306              ; list one byte
IGONE  = $0308              ; run a statement
IEVAL  = $030A              ; evaluate an operand
USRJMP = $0310              ; the JMP that USR goes through

CHROUT = $FFD2              ; the KERNAL's: print a character
GETIN  = $FFE4              ; a character without waiting
STOP   = $FFE1              ; the RUN/STOP key
CLRCHN = $FFCC              ; back to keyboard and screen

; error numbers (as documented for the BASIC error vector)
; The number indexes err_msgs (texts.asm), counted from 1.
ERR_NFOUND = 4              ; FILE NOT FOUND
ERR_NDEV   = 5              ; DEVICE NOT PRESENT
ERR_NAME   = 8              ; MISSING FILE NAME
ERR_ILDEV  = 9              ; ILLEGAL DEVICE NUMBER
ERR_NEXT   = 10             ; NEXT WITHOUT FOR
ERR_SYNTAX = 11             ; SYNTAX
ERR_RETURN = 12             ; RETURN WITHOUT GOSUB
ERR_ILLQ   = 14             ; ILLEGAL QUANTITY
ERR_OVER   = 15             ; OVERFLOW
ERR_OOM    = 16             ; OUT OF MEMORY
ERR_DATA   = 13             ; OUT OF DATA
ERR_UNDEF  = 17             ; UNDEF'D STATEMENT
ERR_BADSUB = 18             ; BAD SUBSCRIPT
ERR_REDIM  = 19             ; REDIM'D ARRAY
ERR_DIV0   = 20             ; DIVISION BY ZERO
ERR_DIRECT = 21             ; ILLEGAL DIRECT
ERR_TYPE   = 22             ; TYPE MISMATCH
ERR_LONG   = 23             ; STRING TOO LONG
ERR_FDATA  = 24             ; FILE DATA
ERR_COMPLEX = 25            ; FORMULA TOO COMPLEX
ERR_CONT   = 26             ; CAN'T CONTINUE
ERR_UNDEFN = 27             ; UNDEF'D FUNCTION
ERR_VERIFY = 28             ; VERIFY
ERR_LOAD   = 29             ; LOAD
ERR_BREAK  = 30             ; BREAK

.org $A000
rom_head:
    .word $E394             ; cold start (kernal.asm)
    .word $E37B             ; warm start
    .text "CBMBASIC"        ; the name that marks a BASIC ROM

; the keywords and messages: the long stretch no published entry point is in
.org $A00C
.include "texts.asm"

; --- cold start (its steps are at $E394, kernal.asm) -------------------------
; The three parts of a cold start return, because cartridges call them (at
; $E453, $E3BF and $E422, pinned in kernal.asm).
init_msg:
    lda #<banner            ; A/Y = the startup text
    ldy #>banner
    jsr strout
    jmp new_go              ; an empty program, with TXTPTR at its start

; NEW: an empty program (a null link) and no variables. RAM is not zero at
; power-on, so the end marker is written, not assumed.
scrub:
    ldy #1                  ; the program is just a link of 0
    lda #0                  ; a 0 byte
scr_zero:
    sta (TXTTAB),y          ; both bytes at the start of the text
    dey
    bpl scr_zero
    lda TXTTAB+1            ; VARTAB = TXTTAB + 2
    sta VARTAB+1            ; the same page
    ldx TXTTAB              ; low byte
    inx                     ; two bytes further on
    inx
    stx VARTAB              ; the variables start there
    cpx #2                  ; C clear: the low byte wrapped round
    bcs clr_vars
    inc VARTAB+1
; CLR: forget variables, arrays and strings
clr_vars:
    jsr CLALL               ; open files are forgotten (through $032C)
clr_ptrs:
    lda VARTAB              ; no variables: both tables are empty
    ldx VARTAB+1
    sta ARYTAB              ; arrays start where the variables do
    stx ARYTAB+1
    sta STREND              ; and end there
    stx STREND+1
    lda MEMSIZ              ; no strings: the heap is empty
    ldx MEMSIZ+1
    sta FRETOP
    stx FRETOP+1
    rts

; Entry points that programs call at the stock ROM's addresses (found by
; the M0 corpus survey: unpacked programs restart BASIC through them). The
; assembler keeps the code around each pin flowing past it.
.pin $A533, relink          ; rebuild the line links
.pin $A3BF, blk_up          ; move a block up in memory
.pin $A474, ready
.pin $A47B, rdy_quiet
.pin $A81D, do_restore      ; RESTORE
.pin $A82C, stop_stmt       ; the STOP key, asked between statements
.pin $A871, do_run          ; RUN (flags as from CHRGET)
.pin $A8BC, goto_line        ; GOTO the line in LINNUM
.pin $A483, main_def        ; the defaults of the vectors $0302-$030A
.pin $A57C, crunch_def
.pin $A71A, qplop_def
.pin $A7B1, ns_go
.pin $A7ED, exec_stmt
.pin $A68E, txt_top         ; TXTPTR to the start
.pin $A7AE, newstt          ; run the next statement
.pin $A7A8, newstt          ; (J-Bird loads over the stack: LOAD returns to $E9E2
                            ; and then here)

.org $A657                  ; ($A657) the end of the program is A * 256 + VARTAB
    sta VARTAB+1
run_clr:                    ; (the caller's return address is kept)
    jsr txt_top             ; TXTPTR to the start, CURLIN high 0
    lda #0                  ; (always falls through, see below)
    bne clr_none            ; ($A65E: programs come in with Z clear to do nothing)
clr_stack:                  ; $A660
    jsr CLALL               ; no files are open
    jsr clr_ptrs            ; $A663
    jmp stk_restore
clr_none:
    rts
.org $A677                  ; RESTORE, then an empty stack
stk_restore:
    jsr do_restore          ; READ starts at the first DATA again
stk_init:                   ; ($A67A) no temporary strings,
    lda #TEMPST             ; the first of the three descriptors
    sta TEMPPT
    pla                     ; ($A67E) empty BASIC stack: the return address
    tay                     ; moves to its top
    ldx #STKTOP
    pla
    txs                     ; drop everything on the stack
    pha                     ; and put the return address back
    tya
    pha
    lda #0                  ; (Z set, as programs that go on to $A871 need)
    sta $10
    sta OLDTXT+1            ; nothing to continue
stk_ret:
    rts

; run from the program's start (TXTPTR on the 0 before it), not direct mode
run_reset:
txt_top:
    lda #0
    sta CURLIN+1            ; not $FF: a program is running
txt_first:
    jsr tt_m1               ; TXTTAB - 1
    stx TXTPTR              ; so that CHRGET fetches the first byte
    sta TXTPTR+1
    rts

; X (low) / A (high) = TXTTAB - 1, the 0 before the program
tt_m1:
    lda TXTTAB              ; low byte
    sec
    sbc #1
    tax
    lda TXTTAB+1            ; high byte
    sbc #0
    rts

; warm start ($A002: RUN/STOP + RESTORE, BRK): the program and variables
; stay; output back to the screen
warm:
    jsr chan_off            ; CLRCHN, and output to the screen
    ldx #$80                ; (through the error vector: programs take the
    jmp basic_error         ; warm start over there)

; --- READY. and the main loop ------------------------------------------------
ready_msg:
    lda #<ready_txt
    ldy #>ready_txt
    sta TEMPST+1            ; as if it were a temporary string: two games take
    sty TEMPST+2            ; what that leaves as their first values
    ldx #TEMPPT             ; the descriptor at $16 (its length unused)
    stx INSTMT
    jmp strout
; LOAD in direct mode ends here: READY. comes before the program is changed,
; because files loaded over CHROUT's vector start themselves through it
load_ready:
    jsr ready_msg
    jsr relink              ; links for the address it now has
    jsr txt_first           ; (seen by a program that comes in through IMAIN)
    jsr clr_stack           ; no variables, no stack frames
    beq rdy_main            ; (always)
ready:
    jsr ready_msg
rdy_quiet:                  ; ($A47B: programs come in without the READY.)
    lda #$80                ; the KERNAL's messages: on from READY. to RUN
    jsr $FF90               ; SETMSG with bit 7: control messages on
rdy_main:
    jmp (IMAIN)             ; main_def unless a program changed it

; The default of IMAIN: one line, typed at the keyboard. A line that starts
; with a number goes into the program; anything else is run at once.
main_def:
    lda #$FF                ; direct mode
    sta CURLIN+1            ; CURLIN high $FF
    jsr read_line           ; the line, into BUF
    jsr delay               ; 3.1 ms (read_line leaves A = 0): without this a
    jsr delay_1ms           ; typed RUN is that much faster than on stock, and
    jsr delay_1ms           ; some programs (Luna, Galaga 2021) hang when they
                            ; start at another moment of the timer interrupt
    jsr txt_buf             ; TXTPTR = BUF - 1, for CHRGET
    jsr CHRGET              ; the first character
    tax                     ; (sets Z; C stays CHRGET's)
    beq main_def            ; empty line
    bcc main_line           ; a line number: store the line
    jsr crunch              ; keywords to tokens
    jmp (IGONE)             ; the statement, as if it stood in a program
main_line:
    jsr linget              ; LINNUM = the number
    jsr crunch              ; the rest of the line
    jsr store_line          ; into the program, then CLR
    jmp (IMAIN)

crunch:
    jmp (ICRNCH)            ; crunch_def unless a program changed it

; INLIN ($A560): read a line into BUF, ending in 0: CHRIN up to RETURN (from
; the keyboard that is the screen editor, which also echoes; a file's line
; also ends when its status is not 0). A line longer than BUFLEN is
; ?STRING TOO LONG, as stock. Returns X/Y = BUF - 1 (for TXTPTR).
read_line:
    ldy #0                  ; index into BUF
rl_loop:
    jsr CHRIN               ; one character
    cmp #$0D                ; RETURN ends the line
    beq rl_done
    sta BUF,y
    iny
    cpy #BUFLEN+1           ; 88 characters and the end mark
    bcc rl_next
    jmp err_long            ; ?STRING TOO LONG
rl_next:
    ldx CHANNL              ; reading from a file?
    beq rl_loop             ; no: the keyboard has no status
    ldx STATUS              ; end of file, or an error
    beq rl_loop
rl_done:
    lda #0                  ; the 0 that ends the line
    sta BUF,y
    ldx #<BUFM1             ; X/Y ready to become TXTPTR
    ldy #>BUFM1
    rts

; --- crunching (the ICRNCH default) -------------------------------------------
; The text from TXTPTR to its 0 goes back into BUF with keywords replaced by
; their tokens: not inside quotes, not after REM, not inside DATA (up to a
; colon). ? is PRINT. A keyword may be cut short by a shifted letter (pO for
; POKE). Ends with TXTPTR = BUF - 1.
crunch_def:
    lda #0
    sta MODE                ; an ordinary part of the line
    sta SCR1                ; output starts at BUF
cr_next:
    ldy #0
    lda (TXTPTR),y          ; the next character
    beq cr_end              ; 0: the end of the line
    ldx MODE
    beq cr_norm             ; not in quotes, DATA or REM
    bmi cr_quote            ; inside quotes
    cpx #$40                ; $40: in DATA
    bne cr_copy             ; REM: the rest as it is
    cmp #$3A                ; DATA: a colon ends it
    bne cr_dquote
    ldx #0                  ; back to normal
    stx MODE
    beq cr_copy             ; (always) the colon itself
cr_dquote:
cr_quote:
    cmp #$22                ; a quote?
    bne cr_copy
    lda MODE                ; turn quote mode over; DATA mode is kept
    eor #$80
    sta MODE
    lda #$22                ; the quote is copied
    bne cr_copy             ; (always)
cr_norm:
    cmp #$22
    beq cr_quote            ; a string starts
    cmp #$3F                ; ?
    bne cr_n3
    lda #$99                ; ? is PRINT
    bne cr_copy             ; (always)
cr_n3:
    cmp #$FF                ; pi stays, other codes from $80 on (such as
    beq cr_copy             ; SHIFT + space) are left out
    cmp #$80
    bcs cr_skip
    cmp #$30                ; below "0": may be an operator, a token too
    bcc cr_try
    cmp #$3C                ; digits, colon, semicolon: never keywords
    bcc cr_copy
cr_try:
    jmp kw_match            ; goes on at cr_tok or cr_copy
; A keyword was found: A = its token.
cr_tok:
    ldx #$20                ; REM: copy the rest of the line
    cmp #$8F                ; REM
    beq cr_mode
    ldx #$40                ; DATA: copy up to a colon
    cmp #$83                ; DATA
    bne cr_copy
cr_mode:
    stx MODE
cr_copy:
    ldx SCR1                ; (the output is never ahead of the input, so
    sta BUF,x               ; both can use BUF)
    inc SCR1
; on to the next character
cr_skip:
    inc TXTPTR
    bne cr_next
    inc TXTPTR+1
    bne cr_next             ; (always)
cr_end:
    ldx #4                  ; (what stock leaves in $0F: a program sets
    stx CNT                 ; $D011 from it)
    ldx SCR1                ; A = 0
    sta BUF,x               ; the end of the line
    sta BUF+2,x             ; as the link after it: the end in direct mode
txt_buf:                    ; TXTPTR = BUF - 1
    lda #<BUFM1             ; low byte of BUF - 1
    sta TXTPTR
    lda #>BUFM1             ; high byte
    sta TXTPTR+1            ; CHRGET steps to the first character
    rts

; the keyword at TXTPTR: to cr_tok with A = its token and TXTPTR on its last
; character; to cr_copy with A = the character when none matches
;
; The list kwtab holds the keywords in token order; the first letter of each
; has bit 7 set, and a 0 ends it. An abbreviation matches when the letters
; before it agree and the typed letter differs in bit 7 only.
kw_match:
    lda #<kwtab             ; PTRA: the entry
    sta PTRA
    lda #>kwtab
    sta PTRA+1
    lda #$7F                ; (one below $80, since INC comes first)
    sta CNT                 ; the entry's token
km_entry:
    inc CNT
    ldy #0
    lda (PTRA),y            ; the entry's first letter
    beq km_fail             ; the end of the list
    eor (TXTPTR),y          ; the first letter (marked in the list)
    cmp #$80                ; equal but for bit 7: the same letter
    bne km_skip
km_cmp:
    iny                     ; the next letter
    lda (PTRA),y
    beq km_full             ; the end of the list: matched to its end
    bmi km_full             ; the next keyword: all letters matched
    eor (TXTPTR),y
    beq km_cmp
    cmp #$80                ; the same letter shifted: an abbreviation
    beq km_hit
km_skip:                    ; this keyword does not match
    iny                     ; to the next letter with bit 7 set
    lda (PTRA),y
    beq km_next
    bpl km_skip
km_next:
    tya                     ; PTRA + Y: the next entry
    ldx #PTRA
    jsr add16
    jmp km_entry
km_full:
    dey                     ; TXTPTR + (length - 1)
km_hit:
    jsr add_txtptr
    lda CNT                 ; A = the token
    jmp cr_tok
km_fail:
    lda (TXTPTR),y          ; (Y = 0)
    jmp cr_copy

; --- program lines -------------------------------------------------------------

; LINNUM = the line number at TXTPTR (current character); TXTPTR ends on the
; first character after it. No digits: 0.
; Each digit does LINNUM = LINNUM * 10 + digit. The largest line number is
; 63999.
linget:
    ldx #0
    stx LINNUM
    stx LINNUM+1
    jsr CHRGOT              ; the first character, C clear for a digit
lg_loop:
    bcs lg_done             ; not a digit: done
    sbc #$2F                ; C clear: minus "0"
    pha                     ; the digit's value
    lda LINNUM+1
    cmp #$19                ; 6400 * 10 would pass 63999
    bcs lg_syn              ; C set: ?SYNTAX ERROR
    lda LINNUM              ; A/X = the old value
    ldx LINNUM+1
    asl LINNUM              ; * 2
    rol LINNUM+1
    asl LINNUM
    rol LINNUM+1            ; * 4
    clc
    adc LINNUM              ; + 1 = * 5
    sta LINNUM
    txa
    adc LINNUM+1
    sta LINNUM+1            ; * 5
    asl LINNUM
    rol LINNUM+1            ; * 10
    pla                     ; the digit
    ldx #LINNUM
    jsr add16               ; LINNUM + digit
lg_next:
    jsr CHRGET              ; the next character
    jmp lg_loop             ; is it a digit, too?
lg_done:
    rts
lg_syn:
    jmp syntax_err          ; ?SYNTAX ERROR

; the same, with the line's address in $5F/$60 (FNDLIN, $A613)
e_fndlin:
    jsr find_line
    lda PTRA                ; where programs look for it
    sta $5F
    lda PTRA+1
    sta $60
    rts

; the line LINNUM: C set and PTRA at it; else C clear and PTRA at the first
; line after it (or the end of the program)
;
; The lines are in ascending order, chained by their links.
find_line:
    lda TXTTAB              ; start with the first line
    ldx TXTTAB+1
fl_loop:
    sta PTRA                ; PTRA = this line
    stx PTRA+1
    ldy #1                  ; high byte of the link
    lda (PTRA),y
    beq fl_no               ; 0: the end of the program
    ldy #3
    lda (PTRA),y            ; line number, high byte
    cmp LINNUM+1
    bne fl_cmp
    dey                     ; low byte
    lda (PTRA),y
    cmp LINNUM
    bne fl_cmp
    rts                     ; equal: C set
fl_cmp:
    bcs fl_no               ; a later line
    ldy #1                  ; X/A = the link: the next line
    lda (PTRA),y            ; high byte of the link
    tax                     ; X = high byte
    dey
    lda (PTRA),y            ; low byte
    jmp fl_loop             ; go on with that line
fl_no:
    clc                     ; C clear: no such line
    rts

; store the crunched line in BUF as line LINNUM: an old line of that number
; goes first; an empty line only deletes
store_line:
    jsr find_line
    bcc sl_ins              ; there is no such line yet
    ldy #0                  ; delete: the rest moves down over it
    lda (PTRA),y            ; PTRB = the next line, where the copy starts
    sta PTRB
    iny
    lda (PTRA),y
    sta PTRB+1
    lda PTRA                ; INDEX2 = this line, where it goes to
    sta INDEX2              ; low byte
    lda PTRA+1              ; high byte
    sta INDEX2+1
    ldy #0                  ; the bytes go down one by one
sl_down:
    lda PTRB                ; the end of the program reached?
    cmp VARTAB              ; low bytes first
    bne sl_dcopy            ; not yet
    lda PTRB+1              ; high bytes
    cmp VARTAB+1
    beq sl_ddone            ; all moved
sl_dcopy:
    lda (PTRB),y            ; one byte down
    sta (INDEX2),y
    ldx #PTRB
    jsr inc16               ; both pointers on
    ldx #INDEX2
    jsr inc16
    jmp sl_down
sl_ddone:
    lda INDEX2              ; the new end of the program
    sta VARTAB
    lda INDEX2+1
    sta VARTAB+1
; Insert: open a gap in front of the line PTRA points at.
sl_ins:
    lda BUF
    beq sl_done             ; nothing after the number: that was all
    ldy #0                  ; size: link, number, text, 0
sl_len:
    lda BUF,y               ; Y = length of the text
    beq sl_lend             ; the 0 at its end
    iny                     ; one more character
    bne sl_len
sl_lend:
    tya                     ; A = the length
    clc
    adc #5                  ; + link, number and the 0
    sta CNT                 ; the size (kept for nothing later)
    adc VARTAB              ; the new end must stay below the strings
    sta INDEX2              ; INDEX2 = the new end
    lda VARTAB+1
    adc #0
    sta INDEX2+1
    cmp MEMSIZ+1
    bcc sl_room             ; (compared by page)
    jmp out_of_mem          ; ?OUT OF MEMORY
sl_room:
    lda VARTAB              ; PTRB = the old end
    sta PTRB                ; low byte
    lda VARTAB+1            ; high byte
    sta PTRB+1
    lda INDEX2              ; VARTAB = the new end
    sta VARTAB
    lda INDEX2+1            ; high byte
    sta VARTAB+1
    jsr move_up             ; [PTRA, PTRB) up to INDEX2
sl_put:
    ldy #0
    lda #1                  ; any link with a high byte: relink sets it
    sta (PTRA),y
    iny
    sta (PTRA),y
    iny
    lda LINNUM              ; the line number
    sta (PTRA),y            ; low byte at +2
    iny
    lda LINNUM+1            ; high byte
    sta (PTRA),y            ; at +3
    ldx #$FF                ; X = 0 after the first INX
sl_text:
    iny                     ; the text and its 0
    inx                     ; the next character
    lda BUF,x               ; from the input buffer
    sta (PTRA),y            ; into the line
    bne sl_text             ; up to its 0
sl_done:
    jsr relink              ; all links anew
    jmp clr_vars            ; variables are lost with every change

; Rebuild every line link from the line contents (after each edit and after
; LOAD). A link with high byte 0 ends the program.
relink:
    ldx TXTTAB
    lda TXTTAB+1
rk_line:                    ; X/A = the line; programs find where the program
    stx INDEX               ; ends in X and in INDEX
    sta INDEX+1
    ldy #1
    lda (INDEX),y           ; high byte of the link
    beq rk_done             ; 0: the end
    ldy #5                  ; (a first character 0 does not end the line)
rk_scan:
    lda (INDEX),y           ; look for the 0 that ends the line
    beq rk_end
    iny
    bne rk_scan             ; (a line is shorter than 256 bytes)
rk_end:
    iny                     ; one past the 0
    tya
    clc
    adc INDEX               ; X/A = the start of the next line
    tax
    lda INDEX+1
    adc #0
    ldy #1                  ; store it as this line's link
    sta (INDEX),y           ; high byte at +1
    pha                     ; keep it
    txa                     ; low byte
    dey
    sta (INDEX),y           ; at +0
    pla                     ; A/X = the next line
    bcc rk_line             ; (always: C clear from the ADC)
rk_done:
    rts

; move the bytes [PTRA, PTRB) up so that they end at INDEX2, top first
move_up:
    ldx #1                  ; three pointers of two bytes
mu_args:
    lda PTRA,x              ; start
    sta MVLO,x
    lda PTRB,x              ; end
    sta MVEND,x
    lda INDEX2,x            ; end of the new place
    sta MVTO,x
    dex
    bpl mu_args
; the same for the bytes from (MVLO) up to, not including, (MVEND), to end
; below (MVTO): the published $A3BF, whose pointers these are
blk_up:
    ldy #0
mu_loop:
    lda MVEND               ; down to the start?
    cmp MVLO                ; low bytes first
    bne mu_copy             ; not yet
    lda MVEND+1             ; high bytes
    cmp MVLO+1
    beq mu_done             ; all of it moved
; working from the top down, so that overlapping blocks are safe
mu_copy:
    ldx #MVEND              ; the source, one byte down
    jsr dec16
    ldx #MVTO               ; the target, one byte down
    jsr dec16
    lda (MVEND),y           ; one byte
    sta (MVTO),y
    jmp mu_loop             ; the next one
mu_done:
    rts

; 16-bit increment / decrement of the zero-page word at X
inc16:
    inc $00,x
    bne i16_done
    inc $01,x               ; carry into the high byte
i16_done:
    rts
dec16:
    lda $00,x               ; is the low byte 0?
    bne d16_lo              ; no: no borrow
    dec $01,x               ; borrow from the high byte
d16_lo:
    dec $00,x
    rts

; --- LIST [from][-[to]] ---------------------------------------------------------
;
; In: flags from CHRGET (C clear = a digit follows).
do_list:
    ldx #0                  ; from line 0
    stx LINNUM
    stx LINNUM+1
    dex                     ; $FF
    stx LSTEND              ; to line 65535
    stx LSTEND+1
    bcs dl_nofrom           ; no number first
    jsr dl_to               ; a number: only that line, so far
dl_nofrom:
    jsr CHRGOT              ; the character after it
    beq dl_go               ; the end: go
    cmp #$AB                ; -
    bne dl_syn
    ldx #$FF                ; the end is open again
    stx LSTEND
    stx LSTEND+1
    jsr CHRGET
    beq dl_go               ; LIST 100-
    lda LINNUM              ; keep the first number: linget uses LINNUM
    pha
    lda LINNUM+1
    pha
    jsr dl_to               ; the last line
    pla                     ; the first line, kept on the stack
    sta LINNUM+1            ; high byte
    pla
    sta LINNUM              ; low byte
    jsr CHRGOT              ; is there anything else?
    beq dl_go               ; no: list
dl_syn:
    jmp syntax_err          ; ?SYNTAX ERROR
dl_go:
    pla                     ; LIST ends the program: READY. follows
    pla
    jsr find_line           ; the first line in range
dl_line:
    ldy #1
    lda (PTRA),y            ; high byte of the link
    beq dl_done             ; 0: the end of the program
    jsr STOP                ; RUN/STOP ends the list
    beq dl_done
    lda #$0D                ; (before the range check, as stock: a listing
    jsr CHROUT              ; cut short ends with an empty line)
    ldy #2
    lda (PTRA),y            ; X/A = the line number
    tax
    iny
    lda (PTRA),y
    cmp LSTEND+1            ; past the last line wanted?
    bcc dl_show             ; surely before it
    bne dl_done             ; surely after it: done
    cpx LSTEND              ; the same page: low bytes
    beq dl_show             ; the last line itself
    bcs dl_done             ; past it
dl_show:
    jsr print_ax            ; the number
    lda #$20                ; and a space
    jsr CHROUT
    lda #0                  ; not inside quotes
    sta QUOTE
    lda #4                  ; the text starts at offset 4
    sta CNT
dl_char:
    ldy CNT
    lda (PTRA),y
    beq dl_eol              ; the 0: the end of the line
    inc CNT
    cmp #$22
    bne dl_out
    pha
    lda QUOTE               ; a quote turns the mode over
    eor #$FF
    sta QUOTE
    pla
dl_out:
    jsr qplop               ; print it, or its keyword
    jmp dl_char
dl_eol:
    ldy #0                  ; PTRA = the link
    lda (PTRA),y            ; low byte
    tax                     ; in X
    iny
    lda (PTRA),y            ; high byte
    stx PTRA                ; PTRA = the next line
    sta PTRA+1
    jmp dl_line             ; list it
dl_done:
    jmp ready               ; READY., and the main loop

; LSTEND = the line number at TXTPTR
dl_to:
    jsr linget              ; the digits as a number
    lda LINNUM              ; low byte
    sta LSTEND
    lda LINNUM+1            ; high byte
    sta LSTEND+1
    rts

qplop:
    jmp (IQPLOP)            ; qplop_def unless a program changed it

; IQPLOP default: print the program byte in A, a token as its keyword
; (inside quotes as it is)
qplop_def:
    bit QUOTE               ; bit 7: inside quotes
    bmi qp_raw
    cmp #$80                ; not a token
    bcc qp_raw
    cmp #$CC                ; past GO (and pi): as it is
    bcs qp_raw
    and #$7F                ; the keyword's place in the list
    tax
    lda #<kwtab
    ldy #>kwtab
    jmp tbl_nth             ; (and tbl_print)
qp_raw:
    jmp CHROUT

; INDEX2 = entry X (from 0) of the list at A/Y, whose entries each start
; with a byte with bit 7 set
tbl_nth:
    sta INDEX2
    sty INDEX2+1
    inx                     ; count from 1
    ldy #0
tn_loop:
    lda (INDEX2),y
    bpl tn_next             ; not the start of an entry
    dex
    beq tn_done             ; the one wanted
tn_next:
    inc INDEX2
    bne tn_loop
    inc INDEX2+1
    bne tn_loop             ; (always)
tn_done:                    ; then print it:

; print the entry at INDEX2 (bit 7 of its first byte dropped)
tbl_print:
    ldy #0                  ; the first character
    lda (INDEX2),y          ; of the word
    and #$7F                ; without the end mark
tp_loop:
    jsr txt_out             ; one character
    iny
    lda (INDEX2),y
    beq tp_done             ; the end of the list
    bpl tp_loop             ; until the next entry begins
tp_done:
    rts

; --- errors (the IERROR default) -------------------------------------------------
; X = error number; X with bit 7 set: just READY.
syntax_err:
    ldx #ERR_SYNTAX
basic_error:
    jmp (IERROR)            ; err_def unless a program changed it
; The default of IERROR: "?", the message, " ERROR", " IN line", READY.
err_def:
    txa
    bmi err_ready
    stx CNT                 ; (CHROUT and others change X)
    jsr chan_off            ; messages go to the screen
    sta OLDTXT+1            ; an error cannot be continued (A = 0)
    lda #$0D                ; a new line
    jsr CHROUT
    lda #$3F                ; ?
    jsr CHROUT
    ldx CNT
    dex                     ; the list counts from 0
    lda #<err_msgs
    ldy #>err_msgs
    jsr tbl_nth             ; (and tbl_print)
    lda #<err_word          ; " ERROR"
    ldy #>err_word
    jsr strout
    jsr print_in
err_ready:
    ldx #STKTOP             ; forget all loops and subroutines
    txs
    jmp ready

; " IN <line>" when a program is running
print_in:
    ldx CURLIN+1
    inx                     ; $FF: direct mode
    beq pi_done
    lda #<err_in            ; " IN "
    ldy #>err_in
    jsr strout
    lda CURLIN+1
    ldx CURLIN
; print A (high) / X (low) as an unsigned number
;
; (as a floating point number, so that FOUT does the digits)
print_ax:
    sta $63                 ; high byte
    txa
    ldy #0
    sty $62                 ; the top byte of three is 0
    jsr fac_low             ; (FAC = $00 A X)
    jsr fp_fout             ; to text
    lda #<FOTXT             ; without the sign column
    ldy #>FOTXT
    jmp strout
pi_done:
    rts

out_of_mem:
    ldx #ERR_OOM
    bne basic_error         ; (always)

.include "eval.asm"
.include "get.asm"


; STROUT (published BASIC entry point): print the zero-terminated string
; whose address is in A (low) / Y (high)
.org $AB1E
    jmp strout
.include "entries_a.asm"


.include "fp_fin.asm"
.include "fp_fout.asm"
.include "fp.asm"
.include "io.asm"
.include "fp_const.asm"
.include "fp_io.asm"
.include "exec.asm"

; LINPRT (published BASIC entry point): print A (high) / X (low) unsigned
.org $BDCD
    jmp print_ax

.org $BDDD
fp_fout:                    ; FOUT ($BDDD): the text starts at $0100 (Y = 1)
    ldy #1
    jmp fp_fouty            ; ($BDDF: programs call it with Y set)
.include "entries.asm"

.include "m5.asm"
.include "stmt.asm"
.include "on.asm"
.include "filecmd.asm"

; (PRINT's spacing, kept here for room)
out_spcs:                   ; A = how many
    tax
    beq os_done             ; none
os_loop:
    jsr out_spc             ; one space
    dex                     ; count
    bne os_loop
os_done:
    rts
out_spc:
    lda CHANNL              ; 0 = the screen
    beq os_right
    lda #$20                ; to a file: a space
    .byte $2C               ; (BIT abs: skips the LDA)
os_right:
    lda #$1D                ; to the screen: cursor right
    jmp CHROUT

; SGN(x): 0, 1 or -1.
fn_sgn:
    jsr fp_sign             ; A = the sign of FAC
    tay
; Y = 0 / 1 / $FF -> FAC
fp_from_ay_sx:
    tya
    bpl fy_pos              ; the high byte is 0 for 0 and 1
    lda #$FF                ; and $FF for -1
    .byte $2C               ; (BIT abs: skips the LDA)
fy_pos:
    lda #0
    jmp fp_from_ay          ; A (high) / Y (low) to FAC

; Statements that only make sense in a program: error in direct mode.
chk_direct:
    ldx CURLIN+1
    inx                     ; $FF + 1 = 0: direct mode
    bne cd_ok
    ldx #ERR_DIRECT
    jmp basic_error         ; ?ILLEGAL DIRECT
cd_ok:
    rts

; PEEK(address)
fn_peek:
    jsr facadr              ; LINNUM = the address
    ldy #0
    lda (LINNUM),y
    jmp fac_byte            ; the byte as a number
; ABS(x): clear the sign bit.
fn_abs:
    lsr FACSGN              ; (bit 7 is the sign)
    rts
; POS(x): the cursor column; x is ignored.
fn_pos:
    lda $D3
    jmp fac_byte

; RESTORE: READ goes on with the first DATA of the program.
do_restore:
    jsr tt_m1               ; X/A = TXTTAB - 1
    tay
    txa
    nop                     ; (keeps the next address)
    nop
    sta DATPTR              ; ($A824: DATA from A (low) / Y (high))
    sty DATPTR+1
    rts
