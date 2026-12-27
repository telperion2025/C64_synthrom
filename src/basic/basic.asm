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
INDEX2 = $24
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
FACSGN = $66
FACOV  = $70
ARGEXP = $69
ARGSGN = $6E
ARGOV  = $68
FPPTR  = $22
FPRES  = $26
FPCNT  = $67
FPTMP  = $71
FPCUT  = $72
EVOP   = $5D        ; evaluator: operator being pushed (never $02: it is the
                    ; one byte stock leaves alone, and interrupts use it)
FODEXP = $5D        ; decimal exponent while a number is converted
FOIDX  = $5E        ; FIN: digits after the point; FOUT: output index
FOFLAG = $5F        ; FIN: bit 7 point seen, bit 6 minus sign
FOEXP  = $60        ; FIN: the E exponent
TXTPTR = $7A
CHRGET = $0073
CHRGOT = $0079

FOBUF  = $0100      ; FOUT writes the text here (the documented place)
FODIG  = $0110      ; FOUT's nine digits before they are laid out
FOTXT  = $0101      ; the text after the sign column
BUF    = $0200      ; input buffer
BUFM1  = $01FF      ; BUF - 1
BUFLEN = 88         ; the longest line INLIN takes (BUF runs to $0258)
STKTOP = $FA        ; empty BASIC stack
STKMIN = $40        ; below this: out of memory

IERROR = $0300      ; BASIC vectors
IMAIN  = $0302
ICRNCH = $0304
IQPLOP = $0306
IGONE  = $0308
IEVAL  = $030A
USRJMP = $0310

CHROUT = $FFD2
GETIN  = $FFE4
STOP   = $FFE1
CLRCHN = $FFCC

; error numbers (as documented for the BASIC error vector)
ERR_NFOUND = 4
ERR_NDEV   = 5
ERR_NAME   = 8
ERR_ILDEV  = 9
ERR_NEXT   = 10
ERR_SYNTAX = 11
ERR_RETURN = 12
ERR_ILLQ   = 14
ERR_OVER   = 15
ERR_OOM    = 16
ERR_DATA   = 13
ERR_UNDEF  = 17
ERR_BADSUB = 18
ERR_REDIM  = 19
ERR_DIV0   = 20
ERR_DIRECT = 21
ERR_TYPE   = 22
ERR_LONG   = 23
ERR_FDATA  = 24
ERR_COMPLEX = 25
ERR_CONT   = 26
ERR_UNDEFN = 27
ERR_VERIFY = 28
ERR_LOAD   = 29
ERR_BREAK  = 30

.org $A000
rom_head:
    .word $E394             ; cold start (kernal.asm)
    .word $E37B             ; warm start
    .text "CBMBASIC"

; the keywords and messages: the long stretch no published entry point is in
.org $A00C
.include "texts.asm"

; --- cold start (its steps are at $E394, kernal.asm) -------------------------
; The three parts of a cold start return, because cartridges call them (at
; $E453, $E3BF and $E422, pinned in kernal.asm).
init_msg:
    lda #<banner
    ldy #>banner
    jsr strout
    jmp new_go              ; an empty program, with TXTPTR at its start

; NEW: an empty program (a null link) and no variables. RAM is not zero at
; power-on, so the end marker is written, not assumed.
scrub:
    ldy #1
    lda #0
scr_zero:
    sta (TXTTAB),y
    dey
    bpl scr_zero
    lda TXTTAB+1
    sta VARTAB+1
    ldx TXTTAB
    inx
    inx
    stx VARTAB
    cpx #2
    bcs clr_vars
    inc VARTAB+1
; CLR: forget variables, arrays and strings
clr_vars:
    jsr CLALL               ; open files are forgotten (through $032C)
clr_ptrs:
    lda VARTAB
    ldx VARTAB+1
    sta ARYTAB
    stx ARYTAB+1
    sta STREND
    stx STREND+1
    lda MEMSIZ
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
    jsr txt_top
    lda #0
    bne clr_none            ; ($A65E: programs come in with Z clear to do nothing)
clr_stack:                  ; $A660
    jsr CLALL
    jsr clr_ptrs            ; $A663
    jmp stk_restore
clr_none:
    rts
.org $A677                  ; RESTORE, then an empty stack
stk_restore:
    jsr do_restore
stk_init:                   ; ($A67A) no temporary strings,
    lda #TEMPST
    sta TEMPPT
    pla                     ; ($A67E) empty BASIC stack: the return address
    tay                     ; moves to its top
    ldx #STKTOP
    pla
    txs
    pha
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
    sta CURLIN+1
txt_first:
    jsr tt_m1
    stx TXTPTR
    sta TXTPTR+1
    rts

; X (low) / A (high) = TXTTAB - 1, the 0 before the program
tt_m1:
    lda TXTTAB
    sec
    sbc #1
    tax
    lda TXTTAB+1
    sbc #0
    rts

; warm start ($A002: RUN/STOP + RESTORE, BRK): the program and variables
; stay; output back to the screen
warm:
    jsr chan_off
    ldx #$80                ; (through the error vector: programs take the
    jmp basic_error         ; warm start over there)

; --- READY. and the main loop ------------------------------------------------
ready_msg:
    lda #<ready_txt
    ldy #>ready_txt
    sta TEMPST+1            ; as if it were a temporary string: two games take
    sty TEMPST+2            ; what that leaves as their first values
    ldx #TEMPPT
    stx INSTMT
    jmp strout
; LOAD in direct mode ends here: READY. comes before the program is changed,
; because files loaded over CHROUT's vector start themselves through it
load_ready:
    jsr ready_msg
    jsr relink
    jsr txt_first           ; (seen by a program that comes in through IMAIN)
    jsr clr_stack
    beq rdy_main            ; (always)
ready:
    jsr ready_msg
rdy_quiet:                  ; ($A47B: programs come in without the READY.)
    lda #$80                ; the KERNAL's messages: on from READY. to RUN
    jsr $FF90
rdy_main:
    jmp (IMAIN)

main_def:
    lda #$FF                ; direct mode
    sta CURLIN+1
    jsr read_line
    jsr delay               ; 3.1 ms (read_line leaves A = 0): without this a
    jsr delay_1ms           ; typed RUN is that much faster than on stock, and
    jsr delay_1ms           ; some programs (Luna, Galaga 2021) hang when they
                            ; start at another moment of the timer interrupt
    jsr txt_buf             ; timer interrupt is due that it does not expect
    jsr CHRGET
    tax
    beq main_def            ; empty line
    bcc main_line           ; a line number: store the line
    jsr crunch
    jmp (IGONE)
main_line:
    jsr linget
    jsr crunch
    jsr store_line
    jmp (IMAIN)

crunch:
    jmp (ICRNCH)

; INLIN ($A560): read a line into BUF, ending in 0: CHRIN up to RETURN (from
; the keyboard that is the screen editor, which also echoes; a file's line
; also ends when its status is not 0). A line longer than BUFLEN is
; ?STRING TOO LONG, as stock. Returns X/Y = BUF - 1 (for TXTPTR).
read_line:
    ldy #0
rl_loop:
    jsr CHRIN
    cmp #$0D
    beq rl_done
    sta BUF,y
    iny
    cpy #BUFLEN+1
    bcc rl_next
    jmp err_long
rl_next:
    ldx CHANNL
    beq rl_loop
    ldx STATUS
    beq rl_loop
rl_done:
    lda #0
    sta BUF,y
    ldx #<BUFM1
    ldy #>BUFM1
    rts

; --- crunching (the ICRNCH default) -------------------------------------------
; The text from TXTPTR to its 0 goes back into BUF with keywords replaced by
; their tokens: not inside quotes, not after REM, not inside DATA (up to a
; colon). ? is PRINT. A keyword may be cut short by a shifted letter (pO for
; POKE). Ends with TXTPTR = BUF - 1.
crunch_def:
    lda #0
    sta MODE
    sta SCR1
cr_next:
    ldy #0
    lda (TXTPTR),y
    beq cr_end
    ldx MODE
    beq cr_norm
    bmi cr_quote            ; inside quotes
    cpx #$40
    bne cr_copy             ; REM: the rest as it is
    cmp #$3A                ; DATA: a colon ends it
    bne cr_dquote
    ldx #0
    stx MODE
    beq cr_copy
cr_dquote:
cr_quote:
    cmp #$22
    bne cr_copy
    lda MODE
    eor #$80
    sta MODE
    lda #$22
    bne cr_copy
cr_norm:
    cmp #$22
    beq cr_quote
    cmp #$3F
    bne cr_n3
    lda #$99                ; ? is PRINT
    bne cr_copy
cr_n3:
    cmp #$FF                ; pi stays, other codes from $80 on (such as
    beq cr_copy             ; SHIFT + space) are left out
    cmp #$80
    bcs cr_skip
    cmp #$30
    bcc cr_try
    cmp #$3C                ; digits, colon, semicolon: never keywords
    bcc cr_copy
cr_try:
    jmp kw_match            ; goes on at cr_tok or cr_copy
cr_tok:
    ldx #$20
    cmp #$8F                ; REM
    beq cr_mode
    ldx #$40
    cmp #$83                ; DATA
    bne cr_copy
cr_mode:
    stx MODE
cr_copy:
    ldx SCR1
    sta BUF,x
    inc SCR1
cr_skip:
    inc TXTPTR
    bne cr_next
    inc TXTPTR+1
    bne cr_next
cr_end:
    ldx #4                  ; (what stock leaves in $0F: a program sets
    stx CNT                 ; $D011 from it)
    ldx SCR1
    sta BUF,x
    sta BUF+2,x
txt_buf:                    ; TXTPTR = BUF - 1
    lda #<BUFM1
    sta TXTPTR
    lda #>BUFM1
    sta TXTPTR+1
    rts

; the keyword at TXTPTR: to cr_tok with A = its token and TXTPTR on its last
; character; to cr_copy with A = the character when none matches
kw_match:
    lda #<kwtab             ; PTRA: the entry
    sta PTRA
    lda #>kwtab
    sta PTRA+1
    lda #$7F
    sta CNT                 ; the entry's token
km_entry:
    inc CNT
    ldy #0
    lda (PTRA),y
    beq km_fail             ; the end of the list
    eor (TXTPTR),y          ; the first letter (marked in the list)
    cmp #$80
    bne km_skip
km_cmp:
    iny
    lda (PTRA),y
    beq km_full
    bmi km_full             ; the next keyword: all letters matched
    eor (TXTPTR),y
    beq km_cmp
    cmp #$80                ; the same letter shifted: an abbreviation
    beq km_hit
km_skip:
    iny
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
    lda CNT
    jmp cr_tok
km_fail:
    lda (TXTPTR),y          ; (Y = 0)
    jmp cr_copy

; --- program lines -------------------------------------------------------------

; LINNUM = the line number at TXTPTR (current character); TXTPTR ends on the
; first character after it. No digits: 0.
linget:
    ldx #0
    stx LINNUM
    stx LINNUM+1
    jsr CHRGOT
lg_loop:
    bcs lg_done
    sbc #$2F                ; C clear: minus "0"
    pha
    lda LINNUM+1
    cmp #$19                ; 6400 * 10 would pass 63999
    bcs lg_syn
    lda LINNUM
    ldx LINNUM+1
    asl LINNUM
    rol LINNUM+1
    asl LINNUM
    rol LINNUM+1            ; * 4
    clc
    adc LINNUM
    sta LINNUM
    txa
    adc LINNUM+1
    sta LINNUM+1            ; * 5
    asl LINNUM
    rol LINNUM+1            ; * 10
    pla
    ldx #LINNUM
    jsr add16
lg_next:
    jsr CHRGET
    jmp lg_loop
lg_done:
    rts
lg_syn:
    jmp syntax_err

; the same, with the line's address in $5F/$60 (FNDLIN, $A613)
e_fndlin:
    jsr find_line
    lda PTRA
    sta $5F
    lda PTRA+1
    sta $60
    rts

; the line LINNUM: C set and PTRA at it; else C clear and PTRA at the first
; line after it (or the end of the program)
find_line:
    lda TXTTAB
    ldx TXTTAB+1
fl_loop:
    sta PTRA
    stx PTRA+1
    ldy #1
    lda (PTRA),y
    beq fl_no
    ldy #3
    lda (PTRA),y
    cmp LINNUM+1
    bne fl_cmp
    dey
    lda (PTRA),y
    cmp LINNUM
    bne fl_cmp
    rts                     ; equal: C set
fl_cmp:
    bcs fl_no               ; a later line
    ldy #1
    lda (PTRA),y
    tax
    dey
    lda (PTRA),y
    jmp fl_loop
fl_no:
    clc
    rts

; store the crunched line in BUF as line LINNUM: an old line of that number
; goes first; an empty line only deletes
store_line:
    jsr find_line
    bcc sl_ins
    ldy #0                  ; delete: the rest moves down over it
    lda (PTRA),y
    sta PTRB
    iny
    lda (PTRA),y
    sta PTRB+1
    lda PTRA
    sta INDEX2
    lda PTRA+1
    sta INDEX2+1
    ldy #0
sl_down:
    lda PTRB
    cmp VARTAB
    bne sl_dcopy
    lda PTRB+1
    cmp VARTAB+1
    beq sl_ddone
sl_dcopy:
    lda (PTRB),y
    sta (INDEX2),y
    ldx #PTRB
    jsr inc16
    ldx #INDEX2
    jsr inc16
    jmp sl_down
sl_ddone:
    lda INDEX2
    sta VARTAB
    lda INDEX2+1
    sta VARTAB+1
sl_ins:
    lda BUF
    beq sl_done
    ldy #0                  ; size: link, number, text, 0
sl_len:
    lda BUF,y
    beq sl_lend
    iny
    bne sl_len
sl_lend:
    tya
    clc
    adc #5
    sta CNT
    adc VARTAB              ; the new end must stay below the strings
    sta INDEX2
    lda VARTAB+1
    adc #0
    sta INDEX2+1
    cmp MEMSIZ+1
    bcc sl_room
    jmp out_of_mem
sl_room:
    lda VARTAB
    sta PTRB
    lda VARTAB+1
    sta PTRB+1
    lda INDEX2
    sta VARTAB
    lda INDEX2+1
    sta VARTAB+1
    jsr move_up
sl_put:
    ldy #0
    lda #1                  ; any link with a high byte: relink sets it
    sta (PTRA),y
    iny
    sta (PTRA),y
    iny
    lda LINNUM
    sta (PTRA),y
    iny
    lda LINNUM+1
    sta (PTRA),y
    ldx #$FF
sl_text:
    iny
    inx
    lda BUF,x
    sta (PTRA),y
    bne sl_text
sl_done:
    jsr relink
    jmp clr_vars

; Rebuild every line link from the line contents (after each edit and after
; LOAD). A link with high byte 0 ends the program.
relink:
    ldx TXTTAB
    lda TXTTAB+1
rk_line:                    ; X/A = the line; programs find where the program
    stx INDEX               ; ends in X and in INDEX
    sta INDEX+1
    ldy #1
    lda (INDEX),y
    beq rk_done
    ldy #5                  ; (a first character 0 does not end the line)
rk_scan:
    lda (INDEX),y
    beq rk_end
    iny
    bne rk_scan
rk_end:
    iny
    tya
    clc
    adc INDEX
    tax
    lda INDEX+1
    adc #0
    ldy #1
    sta (INDEX),y
    pha
    txa
    dey
    sta (INDEX),y
    pla
    bcc rk_line             ; (always: C clear from the ADC)
rk_done:
    rts

; move the bytes [PTRA, PTRB) up so that they end at INDEX2, top first
move_up:
    ldx #1
mu_args:
    lda PTRA,x
    sta MVLO,x
    lda PTRB,x
    sta MVEND,x
    lda INDEX2,x
    sta MVTO,x
    dex
    bpl mu_args
; the same for the bytes from (MVLO) up to, not including, (MVEND), to end
; below (MVTO): the published $A3BF, whose pointers these are
blk_up:
    ldy #0
mu_loop:
    lda MVEND
    cmp MVLO
    bne mu_copy
    lda MVEND+1
    cmp MVLO+1
    beq mu_done
mu_copy:
    ldx #MVEND
    jsr dec16
    ldx #MVTO
    jsr dec16
    lda (MVEND),y
    sta (MVTO),y
    jmp mu_loop
mu_done:
    rts

; 16-bit increment / decrement of the zero-page word at X
inc16:
    inc $00,x
    bne i16_done
    inc $01,x
i16_done:
    rts
dec16:
    lda $00,x
    bne d16_lo
    dec $01,x
d16_lo:
    dec $00,x
    rts

; --- LIST [from][-[to]] ---------------------------------------------------------
do_list:
    ldx #0
    stx LINNUM
    stx LINNUM+1
    dex
    stx LSTEND
    stx LSTEND+1
    bcs dl_nofrom
    jsr dl_to
dl_nofrom:
    jsr CHRGOT
    beq dl_go
    cmp #$AB                ; -
    bne dl_syn
    ldx #$FF
    stx LSTEND
    stx LSTEND+1
    jsr CHRGET
    beq dl_go
    lda LINNUM
    pha
    lda LINNUM+1
    pha
    jsr dl_to
    pla
    sta LINNUM+1
    pla
    sta LINNUM
    jsr CHRGOT
    beq dl_go
dl_syn:
    jmp syntax_err
dl_go:
    pla                     ; LIST ends the program: READY. follows
    pla
    jsr find_line
dl_line:
    ldy #1
    lda (PTRA),y
    beq dl_done
    jsr STOP
    beq dl_done
    lda #$0D                ; (before the range check, as stock: a listing
    jsr CHROUT              ; cut short ends with an empty line)
    ldy #2
    lda (PTRA),y
    tax
    iny
    lda (PTRA),y
    cmp LSTEND+1
    bcc dl_show
    bne dl_done
    cpx LSTEND
    beq dl_show
    bcs dl_done
dl_show:
    jsr print_ax
    lda #$20
    jsr CHROUT
    lda #0
    sta QUOTE
    lda #4
    sta CNT
dl_char:
    ldy CNT
    lda (PTRA),y
    beq dl_eol
    inc CNT
    cmp #$22
    bne dl_out
    pha
    lda QUOTE
    eor #$FF
    sta QUOTE
    pla
dl_out:
    jsr qplop
    jmp dl_char
dl_eol:
    ldy #0
    lda (PTRA),y
    tax
    iny
    lda (PTRA),y
    stx PTRA
    sta PTRA+1
    jmp dl_line
dl_done:
    jmp ready

; LSTEND = the line number at TXTPTR
dl_to:
    jsr linget
    lda LINNUM
    sta LSTEND
    lda LINNUM+1
    sta LSTEND+1
    rts

qplop:
    jmp (IQPLOP)

; IQPLOP default: print the program byte in A, a token as its keyword
; (inside quotes as it is)
qplop_def:
    bit QUOTE
    bmi qp_raw
    cmp #$80
    bcc qp_raw
    cmp #$CC                ; past GO (and pi): as it is
    bcs qp_raw
    and #$7F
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
    inx
    ldy #0
tn_loop:
    lda (INDEX2),y
    bpl tn_next
    dex
    beq tn_done
tn_next:
    inc INDEX2
    bne tn_loop
    inc INDEX2+1
    bne tn_loop
tn_done:                    ; then print it:

; print the entry at INDEX2 (bit 7 of its first byte dropped)
tbl_print:
    ldy #0
    lda (INDEX2),y
    and #$7F
tp_loop:
    jsr txt_out
    iny
    lda (INDEX2),y
    beq tp_done
    bpl tp_loop
tp_done:
    rts

; --- errors (the IERROR default) -------------------------------------------------
; X = error number; X with bit 7 set: just READY.
syntax_err:
    ldx #ERR_SYNTAX
basic_error:
    jmp (IERROR)
err_def:
    txa
    bmi err_ready
    stx CNT
    jsr chan_off
    sta OLDTXT+1            ; an error cannot be continued (A = 0)
    lda #$0D
    jsr CHROUT
    lda #$3F
    jsr CHROUT
    ldx CNT
    dex
    lda #<err_msgs
    ldy #>err_msgs
    jsr tbl_nth             ; (and tbl_print)
    lda #<err_word
    ldy #>err_word
    jsr strout
    jsr print_in
err_ready:
    ldx #STKTOP
    txs
    jmp ready

; " IN <line>" when a program is running
print_in:
    ldx CURLIN+1
    inx
    beq pi_done
    lda #<err_in
    ldy #>err_in
    jsr strout
    lda CURLIN+1
    ldx CURLIN
; print A (high) / X (low) as an unsigned number
print_ax:
    sta $63
    txa
    ldy #0
    sty $62
    jsr fac_low             ; (FAC = $00 A X)
    jsr fp_fout
    lda #<FOTXT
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
out_spcs:
    tax
    beq os_done
os_loop:
    jsr out_spc
    dex
    bne os_loop
os_done:
    rts
out_spc:
    lda CHANNL
    beq os_right
    lda #$20
    .byte $2C
os_right:
    lda #$1D
    jmp CHROUT

fn_sgn:
    jsr fp_sign
    tay
; Y = 0 / 1 / $FF -> FAC
fp_from_ay_sx:
    tya
    bpl fy_pos
    lda #$FF
    .byte $2C
fy_pos:
    lda #0
    jmp fp_from_ay

chk_direct:
    ldx CURLIN+1
    inx
    bne cd_ok
    ldx #ERR_DIRECT
    jmp basic_error
cd_ok:
    rts

fn_peek:
    jsr facadr
    ldy #0
    lda (LINNUM),y
    jmp fac_byte
fn_abs:
    lsr FACSGN              ; (bit 7 is the sign)
    rts
fn_pos:
    lda $D3
    jmp fac_byte

do_restore:
    jsr tt_m1
    tay
    txa
    nop
    nop
    sta DATPTR              ; ($A824: DATA from A (low) / Y (high))
    sty DATPTR+1
    rts
