/* oltrace: deterministic run recorder for VICE's x64sc (tools/oltrace/README.md).
 *
 * Included into src/c64/c64cpusc.c by apply.sh. Everything is driven by
 * environment variables, so an unpatched command line still works:
 *   OL_OUT     prefix of the output files (nothing happens when unset)
 *   OL_SCRIPT  input script: "<frame> <action> <args>" per line
 *                j <port 1|2> <bits>       joystick (1 up 2 down 4 left 8 right 16 fire)
 *                k <row> <col> <0|1>       key matrix
 *                p <hex addr> <hex byte>   poke RAM
 *                s                         save the screen
 *                t <0|1>                   datasette: STOP, or PLAY pressed
 *                x                         write the results and exit
 *   OL_PRG     program put into RAM and RUN at frame OL_PRGFRAME (default 200)
 *   OL_SYNC    a hex PC, or "cart" for the first instruction outside the ROMs:
 *              when it is reached the CPU waits for a fixed raster position,
 *              both CIAs' timers restart and frame 0 begins. Two runs on
 *              different ROMs are then in step, and stay in step until a ROM
 *              does something different.
 *   OL_RESYNC  with a value N: sync again when the program returns from its first
 *              ROM call (packed programs unpack first, then set the machine up
 *              through the ROM), or at frame N if there is none
 *   OL_TRACE   write the first N instructions outside ROM (and each entry into
 *              ROM) to <out>.trace: PC, A, X, Y, SP, frame, 8 bytes each
 *   OL_TRACEFROM a frame: start the trace there
 *   OL_RASTER  put the raster line in the trace in place of the frame
 *   OL_TRACEROM a frame: from there on trace the instructions inside the ROMs too
 *   OL_BREAK   a hex PC: stop there (after the sync), write the RAM and exit
 *   OL_SKEW    extra cycles to wait at the sync point (the noise baseline)
 */
#include <stdlib.h>
#include <string.h>
#include "c64.h"
#include "c64mem.h"
#include "c64memrom.h"
#include "cia.h"
#include "datasette.h"
#include "joystick.h"
#include "keyboard.h"
#include "mem.h"
#include "raster.h"
#include "sid.h"
#include "video.h"
#include "videoarch.h"
#include "viciitypes.h"

int ol_on = 0;  // 1 when OL_OUT is set; else every hook returns at once
int ol_rom_pc = 1;          /* the running instruction is in BASIC/KERNAL ROM */
static unsigned ol_pc, ol_prev_pc;  // PC of this instruction and of the one before
// The variables below hold the options of the same name (see the top) and the
// state of the synchronisation.
static long ol_tracerom = -1, ol_tracefrom;
// frame to hold RAMTAS's caller until, and its stack pointer
static long ol_ramtas; static uint8_t ol_ramtas_sp;
// ol_called: the program has called the ROM. ol_restarted: the frame of the
// second sync. ol_waiting: 0 no, 1 for the raster position, 2 for the extra
// cycles.
static int ol_resync, ol_called, ol_restarted, ol_synced, ol_waiting, ol_syncpc = -2, ol_skew;
static long ol_frame, ol_prgframe = 200;  // frames since the sync; frame at which OL_PRG is put in
static const char *ol_out;
static uint8_t *ol_prg; static size_t ol_prglen;  // the program with its load address, and its length
// For every address: how often it was called (ol_call) or read as data
// (ol_data) from outside the ROM, the first and last frame, and for the first
// time the caller's PC, its opcode and the registers.
static struct ol_ent { uint32_t n; uint32_t frame, last; uint16_t from; uint8_t op; uint8_t a, x, y; } ol_call[65536], ol_data[65536];
static uint8_t ol_exec[65536];      /* 1 = run outside ROM, 2 = run in ROM */
// per frame: hash of the picture; hash of the SID registers
static uint64_t *ol_hash; static uint32_t *ol_sid; static size_t ol_cap;
static uint32_t *ol_romins; static uint32_t ol_romcount;  // per frame: instructions run in the ROMs
// the script's actions, how many, and the next one
static struct ol_act { long f; char c; int a, b, d; } *ol_acts; static int ol_nacts, ol_act;
static FILE *ol_shots;  // output file for saved screens
static uint16_t ol_joy[JOYPORT_MAX_PORTS];  // joystick bits of each port
// Breakpoint; instructions still to trace; raster line instead of frame; the
// trace file; where and when the CPU jammed.
static int ol_break = -1; static long ol_trace; static int ol_tracer; static FILE *ol_tracef; static int ol_jam = -1; static long ol_jamframe;

// Open <OL_OUT>.<ext> for writing; without it the run is useless, so stop.
static FILE *ol_open(const char *ext)
{
    char b[1024]; FILE *f;
    snprintf(b, sizeof b, "%s.%s", ol_out, ext);
    if (!(f = fopen(b, "wb"))) { perror(b); exit(3); }
    return f;
}

// Called once at the start: read the environment and the script.
static void ol_init(void)
{
    const char *s; char line[256]; FILE *f;
    if (!(ol_out = getenv("OL_OUT"))) { return; }
    ol_on = 1;
    // -1: from the first instruction outside the ROMs
    if ((s = getenv("OL_SYNC"))) { ol_syncpc = strcmp(s, "cart") ? (int)strtol(s, 0, 16) : -1; }
    else { ol_synced = 1; }  // no sync asked for: count from power-on
    if ((s = getenv("OL_RESYNC"))) { ol_resync = atoi(s); }
    if ((s = getenv("OL_BREAK"))) { ol_break = (int)strtol(s, 0, 16); }
    if ((s = getenv("OL_TRACE"))) { ol_trace = atol(s); ol_tracef = ol_open("trace"); }
    if ((s = getenv("OL_TRACEROM"))) { ol_tracerom = atol(s); }
    if ((s = getenv("OL_TRACEFROM"))) { ol_tracefrom = atol(s); }
    ol_tracer = getenv("OL_RASTER") != 0;
    if ((s = getenv("OL_SKEW"))) { ol_skew = atoi(s); }
    if ((s = getenv("OL_PRGFRAME"))) { ol_prgframe = atol(s); }
    if ((s = getenv("OL_PRG")) && (f = fopen(s, "rb"))) {
        // up to 64K and the load address
        ol_prg = malloc(65538); ol_prglen = fread(ol_prg, 1, 65538, f); fclose(f);
    }
    if ((s = getenv("OL_SCRIPT")) && (f = fopen(s, "r"))) {
        // One action a line: frame, letter, and up to three numbers (hex for
        // a poke, else decimal). Lines that do not fit are left out.
        while (fgets(line, sizeof line, f)) {
            struct ol_act a = {0};
            if (sscanf(line, "%ld %c", &a.f, &a.c) != 2) { continue; }
            sscanf(line, a.c == 'p' ? "%*d %*c %x %x" : "%*d %*c %d %d %d", &a.a, &a.b, &a.d);
            ol_acts = realloc(ol_acts, (ol_nacts + 1) * sizeof a);
            ol_acts[ol_nacts++] = a;
        }
        fclose(f);
    }
    ol_shots = ol_open("shots");
}

// Save the picture as it is: "SHOT", frame, width, height, then one colour
// number for each pixel.
static void ol_shot(void)
{
    draw_buffer_t *d = vicii.raster.canvas->draw_buffer;
    uint32_t h[4];
    h[0] = 0x544f4853; h[1] = (uint32_t)ol_frame; h[2] = d->draw_buffer_width; h[3] = d->draw_buffer_height;
    fwrite(h, 4, 4, ol_shots);
    // row by row: the buffer has a margin
    for (unsigned y = 0; y < h[3]; y++) { fwrite(d->draw_buffer + y * d->draw_buffer_pitch, 1, h[2], ol_shots); }
}

// Write all results and end the program at once.
static void ol_finish(void)
{
    // log: a line about the run, then "C address count opcode from first last
    // A X Y" for each ROM address called, and "D address count from first"
    // for each one read.
    FILE *f = ol_open("log"); int i;
    fprintf(f, "frames %ld synced %d resync %d jam %d %ld pc %04x cpuport %02x clk %llu\n", ol_frame, ol_synced, ol_restarted, ol_jam,
            ol_jamframe, ol_pc, mem_ram[1], (unsigned long long)maincpu_clk);
    for (i = 0; i < 65536; i++) {
        struct ol_ent *e = &ol_call[i];
        if (e->n) { fprintf(f, "C %04x %u %02x %04x %u %u %02x %02x %02x\n", i, e->n, e->op, e->from, e->frame, e->last, e->a, e->x, e->y); }
    }
    for (i = 0; i < 65536; i++) {
        struct ol_ent *e = &ol_data[i];
        if (e->n) { fprintf(f, "D %04x %u %04x %u\n", i, e->n, e->from, e->frame); }
    }
    fclose(f);
    // The numbers of each frame, and which addresses ran; then the memory at
    // the end.
    f = ol_open("hash"); fwrite(ol_hash, 8, ol_frame, f); fclose(f);
    f = ol_open("sid"); fwrite(ol_sid, 4, ol_frame, f); fclose(f);
    f = ol_open("romins"); fwrite(ol_romins, 4, ol_frame, f); fclose(f);
    f = ol_open("exec"); fwrite(ol_exec, 1, 65536, f); fclose(f);
    f = ol_open("ram"); fwrite(mem_ram, 1, 65536, f); fclose(f);
    fclose(ol_shots);
    fflush(NULL);
    _Exit(0);  // _Exit: no clean-up by VICE, which might ask or hang
}

// Called at the end of each frame.
void ol_vsync(void)
{
    static long boot; int i;  // frames since power-on
    if (!ol_on) { return; }
    boot++;
    // Put the program into memory, set the pointers LOAD would set (end of
    // program in $2D-$32 and $AE/$AF), and type RUN.
    if (ol_prg && boot == ol_prgframe) {
        unsigned la = ol_prg[0] | ol_prg[1] << 8, end = la + (unsigned)ol_prglen - 2;
        memcpy(mem_ram + la, ol_prg + 2, ol_prglen - 2);
        for (i = 0x2d; i < 0x33; i += 2) { mem_ram[i] = end & 255; mem_ram[i + 1] = end >> 8; }
        mem_ram[0xae] = end & 255; mem_ram[0xaf] = end >> 8;
        memcpy(mem_ram + 0x277, "RUN\r", 4); mem_ram[0xc6] = 4;
    }
    if (!ol_synced) {
        // (the sync point was not reached in time)
        if (boot > ol_prgframe + 500) { ol_finish(); }  /* never started */
        return;
    }
    // Make the tables larger when they are full.
    if ((size_t)ol_frame >= ol_cap) {
        ol_cap = ol_cap ? 2 * ol_cap : 4096;
        ol_hash = realloc(ol_hash, 8 * ol_cap); ol_sid = realloc(ol_sid, 4 * ol_cap); ol_romins = realloc(ol_romins, 4 * ol_cap);
    }
    // Hash the picture, 8 pixels at a time, and the 25 SID registers
    // (FNV-style: XOR, then multiply).
    {
        draw_buffer_t *d = vicii.raster.canvas->draw_buffer;
        uint64_t h = 1469598103934665603ULL, w; unsigned x, y; const uint8_t *s = sid_get_siddata(0); uint32_t q = 2166136261u;
        for (y = 0; y < d->draw_buffer_height; y++) {
            const uint8_t *p = d->draw_buffer + y * d->draw_buffer_pitch;
            for (x = 0; x + 8 <= d->draw_buffer_width; x += 8) { memcpy(&w, p + x, 8); h = (h ^ w) * 0x9E3779B97F4A7C15ULL; h ^= h >> 29; }
        }
        for (x = 0; x < 25; x++) { q = (q ^ s[x]) * 16777619u; }
        ol_hash[ol_frame] = h; ol_sid[ol_frame] = q; ol_romins[ol_frame] = ol_romcount; ol_romcount = 0;
    }
    // Do what the script has for this frame.
    for (; ol_act < ol_nacts && ol_acts[ol_act].f <= ol_frame; ol_act++) {
        struct ol_act *a = &ol_acts[ol_act];
        switch (a->c) {
            case 'j': ol_joy[a->a - 1] = a->b; joystick_event_playback(0, ol_joy); break;
            // VICE keeps the key matrix twice, by row and by column.
            case 'k':
                if (a->d) { keyarr[a->a] |= 1 << a->b; rev_keyarr[a->b] |= 1 << a->a; }
                else { keyarr[a->a] &= ~(1 << a->b); rev_keyarr[a->b] &= ~(1 << a->a); }
                break;
            case 'p': mem_ram[a->a & 0xffff] = a->b; break;
            case 't': datasette_control(0, a->a ? DATASETTE_CONTROL_START : DATASETTE_CONTROL_STOP); break;
            case 's': ol_shot(); break;
            case 'x': ol_frame++; ol_finish(); break;
        }
    }
    ol_frame++;
}

// In a cartridge machine or with the ROMs switched out the same address is
// something else, so ask the table through which the CPU reads.
/* is `pc` in BASIC or KERNAL ROM as the CPU sees memory now? */
static inline int ol_in_rom(unsigned pc)
{
    read_func_ptr_t r;
    if (pc < 0xa000 || (pc >= 0xc000 && pc < 0xe000)) { return 0; }
    r = _mem_read_tab_ptr[pc >> 8];
    return r == c64memrom_kernal64_read || r == c64memrom_basic64_read;
}

// Called for each byte read from the ROMs. The hardware vectors at
// $FFFA-$FFFF are read by the CPU itself and do not count.
void ol_data_read(unsigned addr)
{
    if (ol_synced && !ol_rom_pc && addr < 0xfffa) {
        struct ol_ent *e = &ol_data[addr];
        if (!e->n++) { e->from = ol_pc; e->frame = ol_frame; }  // the first time: note who and when
    }
}

/* wait for raster line 290, cycle 10 (plus OL_SKEW cycles), then restart the
 * CIA timers from their latches with no interrupt pending */
static int ol_align(void)
{
    static int skew;
    if (ol_waiting == 1) {
        if (vicii.raster_line != 290 || vicii.raster_cycle != 10) { return 1; }
        ol_waiting = 2; skew = ol_skew;
    }
    if (skew-- > 0) { return 1; }
    for (int c = 0; c < 2; c++) {
        cia_context_t *cia = c ? machine_context.cia2 : machine_context.cia1;
        ciacore_store(cia, 0x0e, cia->c_cia[0x0e] | 0x10);  // CRA bit 4: load timer A from its latch
        ciacore_store(cia, 0x0f, cia->c_cia[0x0f] | 0x10);  // the same for timer B
        ciacore_read(cia, 0x0d);  // reading the interrupt register clears it
    }
    ol_waiting = 0;
    return 0;
}

/* before each instruction; returns 1 while the CPU has to wait a cycle */
static inline int ol_step(unsigned pc, uint8_t a, uint8_t x, uint8_t y, int jammed, uint8_t sp)
{
    static uint8_t prev_op; int rom;
    if (!ol_on) { return 0; }
    rom = ol_in_rom(pc);
    if (!ol_synced) {  // first wait for the sync point
        if (!ol_waiting && (ol_syncpc == -1 ? !rom : pc == (unsigned)ol_syncpc)) { ol_waiting = 1; }
        if (!ol_waiting) { return 0; }
        if (ol_align()) { return 1; }
        // the jiffy clock starts at 0 too
        if (ol_syncpc != -1) { mem_ram[0xa0] = mem_ram[0xa1] = mem_ram[0xa2] = 0; }
        ol_synced = 1; ol_rom_pc = 0; prev_op = 0;
    }
    // The second sync. A ROM call is an entry from outside by JSR, JMP, JMP
    // () or RTS; the start of the IRQ handler ($FFFE) does not count.
    if (ol_resync) {
        if (rom && !ol_rom_pc && (prev_op == 0x20 || prev_op == 0x4c || prev_op == 0x6c || prev_op == 0x60)
            && pc != (c64memrom_kernal64_rom[0x1ffe] | c64memrom_kernal64_rom[0x1fff] << 8)) { ol_called = 1; }
        if ((ol_called && !rom) || ol_frame >= ol_resync) {
            FILE *f;
            if (!ol_waiting) { ol_waiting = 1; }
            if (ol_align()) { return 1; }
            mem_ram[0xa0] = mem_ram[0xa1] = mem_ram[0xa2] = 0;
            // the memory at the second sync
            f = ol_open("ram0"); fwrite(mem_ram, 1, 65536, f); fclose(f);
            ol_restarted = ol_frame; ol_frame = 0; ol_romcount = 0; ol_resync = 0;
            // forget what was counted before it
            memset(ol_exec, 0, sizeof ol_exec); memset(ol_data, 0, sizeof ol_data);
            for (int i = 0; i < 65536; i++) { ol_call[i].frame = 0; }   /* the first call stays listed */
        }
    }
    /* RAMTAS takes stock 110 frames (it tests every byte) and ours one: hold its
     * caller until 130 frames after the call on both, so that they compare */
    // +2: after its RTS
    if (rom && !ol_rom_pc && (pc == 0xfd50 || pc == 0xff87) && (prev_op == 0x20 || prev_op == 0xff)) { ol_ramtas = ol_frame + 130; ol_ramtas_sp = (uint8_t)(sp + 2); }
    if (ol_ramtas && !rom && ol_rom_pc && sp == ol_ramtas_sp) {
        if (ol_frame < ol_ramtas) { return 1; }
        if (!ol_waiting) { ol_waiting = 1; }
        if (ol_align()) { return 1; }
        ol_ramtas = 0;
    }
    if ((int)pc == ol_break) {
        ol_prev_pc = ol_pc; ol_pc = pc;  // breakpoint reached
        printf("break %04x from %04x a %02x x %02x y %02x sp %02x frame %ld\n", pc, ol_prev_pc, a, x, y, sp, ol_frame);
        ol_finish();
    }
    // Eight bytes for each instruction, low bytes first.
    if (ol_trace > 0 && ol_frame >= ol_tracefrom && !ol_resync && (!rom || !ol_rom_pc || (ol_tracerom >= 0 && ol_frame >= ol_tracerom))) {
        uint8_t r[8];
        r[0] = pc; r[1] = pc >> 8; r[2] = a; r[3] = x; r[4] = y; r[5] = sp; r[6] = ol_frame; r[7] = ol_frame >> 8;
        if (ol_tracer) { r[6] = vicii.raster_line; r[7] = vicii.raster_line >> 8; }
        fwrite(r, 1, 8, ol_tracef); ol_trace--;
    }
    if (jammed && ol_jam < 0) { ol_jam = pc; ol_jamframe = ol_frame; }
    ol_exec[pc] |= rom ? 2 : 1;  // this address ran, in ROM or outside
    if (rom) {
        ol_romcount++;
        if (!ol_rom_pc) {  // came from outside: an entry
            struct ol_ent *e = &ol_call[pc];
            if (!e->n++) { e->from = ol_pc; e->frame = ol_frame; e->op = prev_op; e->a = a; e->x = x; e->y = y; }
            e->last = ol_frame;
        }
    }
    ol_prev_pc = ol_pc; ol_pc = pc; ol_rom_pc = rom;
    // Remember the opcode for the next instruction: it tells how the ROM was
    // entered. Only read it from RAM; reading I/O could change something.
    prev_op = rom ? 0 : _mem_read_tab_ptr[pc >> 8] == ram_read || pc < 0x100 ? mem_ram[pc] : 0xff;
    return 0;
}
