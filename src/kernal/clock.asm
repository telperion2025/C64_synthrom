; Clean-room TOD clock (M5): CIA1 TOD $DC08-$DC0B, jiffy counter $A0-$A2.

TOD_TENTHS = $DC08
TOD_SEC_LO = $DC09
TOD_SEC_HI = $DC0A
TOD_MIN    = $DC0B

do_settim:
    lda $A0
    sta TOD_TENTHS
    lda $A1
    sta TOD_SEC_LO
    lda $A2
    sta TOD_SEC_HI
    rts

do_rdtim:
    lda TOD_TENTHS
    sta $A0
    lda TOD_SEC_LO
    sta $A1
    lda TOD_SEC_HI
    sta $A2
    rts

do_udtim:
    inc $A0
    lda $A0
    cmp #60
    bcc udt_done
    lda #0
    sta $A0
    inc $A1
    lda $A1
    cmp #60
    bcc udt_done
    lda #0
    sta $A1
    inc $A2
udt_done:
    jmp do_settim
