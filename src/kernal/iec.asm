; Clean-room IEC serial bus layer (M3). Lines on CIA2 port A $DD00.
; PRG line map: bit 3 ATN OUT, bit 4 CLK OUT, bit 5 DATA OUT (outputs),
; bit 6 CLK IN, bit 7 DATA IN (inputs). All lines active-low: writing a 0
; to an output bit pulls the line low (asserted), 1 releases it.

IEC_PORT     = $DD00
IEC_ATN      = $08
IEC_CLK_OUT  = $10
IEC_DATA_OUT = $20
IEC_CLK_IN   = $40
IEC_DATA_IN  = $80

SA     = $B9
FA     = $BA
FNADR  = $BB
FNLEN  = $B7
LFN    = $B8
STATUS = $90
MSGFLG = $9D
TIMEOUT = $0285

iec_set_atn:
    pha
    lda IEC_PORT
    and #<~IEC_ATN & $FF
    sta IEC_PORT
    pla
    rts

iec_clear_atn:
    pha
    lda IEC_PORT
    ora #IEC_ATN
    sta IEC_PORT
    pla
    rts

; LISTEN: A = device number, sends $20|A under ATN. Secondary address is
; sent separately by the caller via SECOND.
iec_listen:
    ora #$20
    jsr iec_send_atn_byte
    rts

; TALK: A = device number, sends $40|A under ATN. Secondary via TKSA.
iec_talk:
    ora #$40
    jsr iec_send_atn_byte
    rts

; internal helper: send $60|SA (listen-side secondary) under ATN
iec_secondary:
    lda SA
    ora #$60
    jsr iec_send_atn_byte
    rts

iec_unlsn:
    lda #$3F
    jsr iec_send_atn_byte
    rts

iec_untlk:
    lda #$5F
    jsr iec_send_atn_byte
    rts

iec_send_atn_byte:
    pha
    jsr iec_set_atn
    jsr iec_send_byte
    jsr iec_clear_atn
    pla
    rts

iec_send_byte:
    sta $02
    ; ready-to-send: release CLK, assert DATA
    lda IEC_PORT
    ora #IEC_CLK_OUT
    and #<~IEC_DATA_OUT & $FF
    sta IEC_PORT
    ; wait for listener ready: CLK IN low
isb_wait:
    lda IEC_PORT
    and #IEC_CLK_IN
    bne isb_wait
    ldx #8
isb_loop:
    lsr $02
    bcc isb_zero
    lda IEC_PORT
    ora #IEC_DATA_OUT
    bne isb_clk
isb_zero:
    lda IEC_PORT
    and #<~IEC_DATA_OUT & $FF
isb_clk:
    sta IEC_PORT
    ; assert CLK, then wait for receiver ack: DATA IN low
    lda IEC_PORT
    and #<~IEC_CLK_OUT & $FF
    sta IEC_PORT
isb_ack:
    lda IEC_PORT
    and #IEC_DATA_IN
    bne isb_ack
    ; release CLK
    lda IEC_PORT
    ora #IEC_CLK_OUT
    sta IEC_PORT
    dex
    bne isb_loop
    ; release DATA
    lda IEC_PORT
    ora #IEC_DATA_OUT
    sta IEC_PORT
    rts

iec_ciout:
    jmp iec_send_byte

iec_acptr:
    ; release DATA (we are receiving), then clock bits in
    lda IEC_PORT
    ora #IEC_DATA_OUT
    sta IEC_PORT
    lda #0
    sta $02
    ldx #8
iab_loop:
    ; wait for sender bit: CLK IN low (bounded: timeout = EOI)
    ldy #$FF
iab_wait:
    lda IEC_PORT
    and #IEC_CLK_IN
    beq iab_got
    dey
    bne iab_wait
    lda STATUS
    ora #$40
    sta STATUS
    lda $02
    rts
iab_got:
    ; sample DATA IN (active-low: low = 0 bit)
    lda IEC_PORT
    and #IEC_DATA_IN
    beq iab_zero
    sec
    jmp iab_rol
iab_zero:
    clc
iab_rol:
    ror $02
    ; ack: pulse DATA OUT low then high
    lda IEC_PORT
    and #<~IEC_DATA_OUT & $FF
    sta IEC_PORT
    lda IEC_PORT
    ora #IEC_DATA_OUT
    sta IEC_PORT
    dex
    bne iab_loop
    lda $02
    rts

do_readst:
    lda STATUS
    rts

do_second:
    jsr iec_send_atn_byte
    rts

do_tksa:
    jsr iec_send_atn_byte
    ; talk turnaround: release CLK, hold DATA so the drive can start talking
    lda IEC_PORT
    ora #IEC_CLK_OUT
    and #<~IEC_DATA_OUT & $FF
    sta IEC_PORT
    rts

do_settmo:
    sta TIMEOUT
    rts

do_setlfs:
    sta LFN
    stx FA
    sty SA
    rts

do_setnam:
    sta FNLEN
    stx FNADR
    sty FNADR+1
    rts

do_setmsg:
    sta MSGFLG
    rts

do_open:
    lda FA
    cmp #2
    bne do_open_disk
    jmp do_rs232_init
do_open_disk:
    cmp #8
    bne do_open_done
    lda FA
    jsr iec_listen
    lda SA
    ora #$F0
    jsr iec_send_atn_byte
    lda FNLEN
    beq do_open_unlsn
    ldy #0
open_loop:
    lda (FNADR),y
    jsr iec_ciout
    iny
    cpy FNLEN
    bne open_loop
do_open_unlsn:
    jsr iec_unlsn
do_open_done:
    rts

do_close:
    lda FA
    cmp #8
    bne do_close_done
    jsr iec_listen
    lda LFN
    ora #$E0
    jsr iec_send_atn_byte
    jsr iec_unlsn
do_close_done:
    rts

do_chkin:
    lda FA
    cmp #8
    bne do_chkin_done
    jsr iec_listen
    lda SA
    ora #$F0
    jsr iec_send_atn_byte
do_chkin_done:
    rts

do_chkout:
    lda FA
    cmp #8
    bne do_chkout_done
    jsr iec_talk
    lda SA
    ora #$F0
    jsr iec_send_atn_byte
    lda IEC_PORT
    ora #IEC_CLK_OUT
    and #<~IEC_DATA_OUT & $FF
    sta IEC_PORT
do_chkout_done:
    rts

do_clrchn:
    jsr iec_unlsn
    jsr iec_untlk
    rts

do_load:
    sta $03
    lda FA
    cmp #8
    bne do_load_done
    lda FA
    jsr iec_listen
    jsr iec_secondary
    lda #'L' & $7F
    jsr iec_ciout
    lda FNLEN
    beq do_load_cmd_done
    ldy #0
load_loop:
    lda (FNADR),y
    jsr iec_ciout
    iny
    cpy FNLEN
    bne load_loop
do_load_cmd_done:
    jsr iec_unlsn
    lda FA
    jsr iec_talk
    lda SA
    ora #$E0
    jsr iec_send_atn_byte
    jsr iec_acptr
    sta $FB
    jsr iec_acptr
    sta $FC
load_rx:
    jsr iec_acptr
    pha
    lda STATUS
    and #$40
    bne load_eoi
    pla
    ldy #0
    ldx $03
    bne load_verify
    sta ($FB),y
    jmp load_adv
load_verify:
    cmp ($FB),y
    bne load_mismatch
load_adv:
    inc $FB
    bne load_rx
    inc $FC
    jmp load_rx
load_mismatch:
    lda #$10
    sta STATUS
    rts
load_eoi:
    pla
do_load_done:
    rts

do_save:
    lda FA
    cmp #8
    bne do_save_done
    jsr iec_listen
    jsr iec_secondary
    lda #'S' & $7F
    jsr iec_ciout
    lda FNLEN
    beq do_save_cmd_done
    ldy #0
save_loop:
    lda (FNADR),y
    jsr iec_ciout
    iny
    cpy FNLEN
    bne save_loop
do_save_cmd_done:
    jsr iec_unlsn
do_save_done:
    rts
