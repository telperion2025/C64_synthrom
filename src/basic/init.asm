; BASIC's start-up steps that leave its RAM set up. They live in the KERNAL
; image and touch no other BASIC ROM: cartridges that cover $A000-$BFFF call
; them (at $E3BF and $E453).
init_ram:
    ldx #28                 ; CHRGET into zero page, then RND's seed
c_chrget:
    lda $E3A2,x             ; (chrget_rom, kernal.asm)
    sta $73,x
    dex
    bpl c_chrget
    ldx #3                  ; the conversion vectors at $03-$06
c_adray:
    lda adray_init,x        ; low and high bytes of both
    sta ADRAY1,x            ; into $03-$06
    dex
    bpl c_adray
    lda #$4C                ; USR: JMP to ?ILLEGAL QUANTITY until set
    sta USRJMP
    sta $54                 ; (stock keeps a JMP here too; programs use it)
    lda #$48                ; ($B248: one tape loader looks at its high byte)
    sta USRJMP+1
    lda #$B2                ; USR jumps to $B248
    sta USRJMP+2
    lda #0
    sta CHANNL              ; output to the screen
    lda #TEMPST             ; no temporary strings
    sta TEMPPT
    sec                     ; strings below MEMTOP, program from MEMBOT + 1
    jsr $FF99               ; MEMTOP: read it
    sty FRETOP+1
    sty MEMSIZ+1            ; the heap is empty
    stx FRETOP
    stx MEMSIZ
    sec
    jsr $FF9C               ; MEMBOT: read it
    stx PTRA
    sty PTRA+1
    inx                     ; the program starts one byte further on
    bne c_bot
    iny                     ; a carry into the high byte
c_bot:
    stx TXTTAB              ; low byte
    sty TXTTAB+1            ; high byte
    lda #0                  ; the byte before the program must be 0
    tay
    tax                     ; (programs use X = 0)
    sta (PTRA),y
    rts
init_vec:
    ldx #11                 ; the BASIC vectors $0300-$030B
c_vec:
    lda vec_init,x          ; six addresses
    sta IERROR,x            ; into the RAM vectors
    dex
    bpl c_vec
    rts
vec_init:
    .word $E38B, $A483, $A57C, $A71A, $A7E4, $AE86  ; (pinned: programs that
                            ; save page 3 with their code bring these back)
adray_init:
    .word $B1AA, $B391      ; FAC to integer, integer to FAC
