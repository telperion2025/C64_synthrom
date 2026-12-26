; Shared KERNAL constants: zero page, page 2/3 and I/O used by more than one
; module. Included first so every module can use them.

; from iec.asm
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
VERCK  = $93        ; 0 = LOAD, 1 = VERIFY
C3PO   = $94        ; bit 7: a byte is buffered in BSOUR for CIOUT
BSOUR  = $95        ; CIOUT's buffered byte
LDTND  = $98        ; number of open files
DFLTN  = $99        ; current input device (0 = keyboard)
DFLTO  = $9A        ; current output device (3 = screen)
IECBYT = $A4        ; byte being shifted in or out
IECCNT = $A5        ; bit counter
IECEOI = $A3        ; bit 7: EOI seen in the current ACPTR
IECTMP = $9F        ; line-settle scratch (shared with tape block scratch; never at the same time)
EAL    = $AE        ; $AE/$AF load/save pointer
STAL   = $C1        ; $C1/$C2 save start
MEMUSS = $C3        ; $C3/$C4 LOAD address from X/Y
TIMEOUT = $0285
LAT    = $0259      ; logical file numbers
FAT    = $0263      ; their device numbers
SAT    = $026D      ; their secondary addresses (| $60)
T_FILE = $02A5      ; tape data file: 0 none, $80 reading (+$40 at its end), 1 writing, 2 writing + end-of-tape

; from tape.asm
TAPE_BUF = $033C
TAPE_END = $03FC        ; TAPE_BUF + 192
T_RUN    = $AC          ; $AC/$AD running data pointer
T_BEG    = $B0          ; $B0/$B1 block start
T_END    = $9E          ; $9E/$9F block end (exclusive)
T_BYTE   = $BF          ; byte being shifted in or out
IRQTMP   = $029F        ; $029F/$02A0 the IRQ vector during a tape operation
T_CHK    = $9B          ; checksum
T_CD     = $9C          ; countdown: which copy to read / next to write
T_CNT    = $A5          ; bit or pulse counter
T_ONES   = $A4          ; count of 1 bits (check bit)
T_LEAD   = $A3          ; leader length, low
T_LEADH  = $B6          ; leader length, high
BUFPNT   = $A6          ; data file: index of the next byte in the tape buffer
T_WANT   = $BD          ; header search: 0 a program (type 1/3), 4 a data file
T_TICK   = $96          ; jiffy ticks seen while interrupts were off
T_TICKH  = $BE
T_MODE   = $92          ; 0 store, 1 compare (VERIFY)
T_ERR    = $97          ; errors in the copy just read (ST bits; bit 0 = verify mismatch)
T_XTRA   = $B5          ; bytes read beyond the block end
T_LOCK   = $C0          ; motor interlock: set by a tape operation until the buttons are let go
; pulse timing, in units of 4 cycles. The thresholds are set from each
; block's leader (speed tracking). All in the zero page: tape
; loaders load over $02A3-$0313 (LOAD must not keep anything there)
T_EL     = $A7          ; length of the pulse just read
T_SM     = $A8          ; shorter than this: short
T_ML     = $A9          ; shorter than this: medium; else long
T_AVG    = $AA          ; leader: running average of the pulse length
T_TMP    = $B4          ; scratch

; offsets of the tape prompts in t_msgs (tape.asm)
m_play = 16
m_rec = 7
m_ok = 28
m_search = 31
m_for = 42
m_found = 46
m_load = 53
m_verify = 61
m_save = 71
