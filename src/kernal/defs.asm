; Shared KERNAL constants: zero page, page 2/3 and I/O used by more than one
; module. Included first so every module can use them.

; from iec.asm
; ---------------------------------------------------------------------------
; Serial (IEC) bus. CIA 2 port A carries the three bus lines. The output bits
; go through inverting drivers: writing a 1 pulls the line low (asserted),
; writing a 0 lets it go. The input bits read the line itself: 0 = low, 1 =
; released.
; ---------------------------------------------------------------------------
IEC_PORT     = $DD00        ; CIA 2 port A: VIC bank (bits 0-1), RS-232 TXD (2), serial bus (3-7)
IEC_ATN      = $08          ; bit 3, output: attention, "the next bytes are commands"
IEC_CLK_OUT  = $10          ; bit 4, output: clock
IEC_DATA_OUT = $20          ; bit 5, output: data
IEC_CLK_IN   = $40          ; bit 6, input: state of the CLK line
IEC_DATA_IN  = $80          ; bit 7, input: state of the DATA line (so BIT/ASL test it easily)
;
; The current file, as SETLFS and SETNAM leave it for OPEN, LOAD and SAVE.
SA     = $B9                ; secondary address (channel) of the current file
FA     = $BA                ; device number: 0 keyboard, 1 tape, 2 RS-232, 3 screen, 4+ serial bus
FNADR  = $BB                ; $BB/$BC -> the file name
FNLEN  = $B7                ; length of the file name, 0 = no name
LFN    = $B8                ; logical file number
STATUS = $90                ; ST: the I/O status byte READST returns and BASIC shows as ST
MSGFLG = $9D                ; bit 7: control messages (SEARCHING...) on; bit 6: error messages on
VERCK  = $93        ; 0 = LOAD, 1 = VERIFY
;
; State of the serial byte transfer (iec.asm).
C3PO   = $94        ; bit 7: a byte is buffered in BSOUR for CIOUT
BSOUR  = $95        ; CIOUT's buffered byte
LDTND  = $98        ; number of open files
DFLTN  = $99        ; current input device (0 = keyboard)
DFLTO  = $9A        ; current output device (3 = screen)
IECBYT = $A4        ; byte being shifted in or out
IECCNT = $A5        ; bit counter
IECEOI = $A3        ; bit 7: EOI seen in the current ACPTR
;
; Load and save pointers, shared by the disk and the tape code.
EAL    = $AE        ; $AE/$AF load/save pointer
STAL   = $C1        ; $C1/$C2 save start
MEMUSS = $C3        ; $C3/$C4 LOAD address from X/Y
TIMEOUT = $0285             ; SETTMO's flag (only the IEEE-488 cartridge ever used it)
;
; The table of open files: three parallel arrays of ten entries. LDTND says
; how many are in use; entry n is LAT+n, FAT+n, SAT+n.
LAT    = $0259      ; logical file numbers
FAT    = $0263      ; their device numbers
SAT    = $026D      ; their secondary addresses (| $60)
T_FILE = $02A5      ; tape data file: 0 none, $80 reading (+$40 at its end), 1 writing, 2 writing + end-of-tape

; from tape.asm
;
; ---------------------------------------------------------------------------
; Tape. The buffer holds one 192-byte block: a header, or a block of a data
; file. Several addresses below double as serial-bus variables above; that is
; safe because only one of the two devices can be busy at a time.
; ---------------------------------------------------------------------------
TAPE_BUF = $033C            ; start of the 192-byte cassette buffer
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
T_MODE   = $A9          ; 0 store, 1 compare (VERIFY)
T_ERR    = $A8          ; errors in the copy just read (ST bits; bit 0 = verify mismatch)
T_XTRA   = $B5          ; bytes read beyond the block end
T_LOCK   = $C0          ; motor interlock: set by a tape operation until the buttons are let go
; pulse timing, in units of 4 cycles. The thresholds are set from each
; block's leader (speed tracking). All in the zero page: tape
; loaders load over $02A3-$0313 (LOAD must not keep anything there). A
; program finds 0 in $A8 and $A9 and $80 in $AA after a good load
T_EL     = $A7          ; length of the pulse just read
T_SM     = $97          ; shorter than this: short
T_ML     = $92          ; shorter than this: medium; else long
T_AVG    = $AA          ; leader: running average of the pulse length
T_TMP    = $B4          ; scratch

; offsets of the tape prompts in t_msgs (tape.asm)
;
; Each value is the distance in bytes from t_msgs to the start of that text,
; so a routine can pick a message with one 8-bit index.
m_play = 16                 ; "PRESS PLAY ON TAPE"
m_rec = 7                   ; "RECORD & PLAY": tail shared with the text before it
m_ok = 28                   ; "OK"
m_search = 31               ; "SEARCHING"
m_for = 42                  ; "FOR", before the wanted file name
m_found = 46                ; "FOUND"
m_load = 53                 ; "LOADING"
m_verify = 61               ; "VERIFYING"
m_save = 71                 ; "SAVING"
