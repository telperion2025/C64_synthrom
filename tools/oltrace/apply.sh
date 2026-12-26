#!/bin/sh
# apply.sh <vice-3.9 source tree>: add oltrace to x64sc (configure the tree first)
set -e
here=$(cd "$(dirname "$0")" && pwd); src=$1/src
cp "$here/oltrace.c" "$src/c64/oltrace.c"
cd "$src"
grep -q oltrace c64/c64cpusc.c && exit 0
sed -i '/^#define SKIP_CYCLE 0/a #define OLTRACE\n#include "oltrace.c"' c64/c64cpusc.c
# the hook goes in after interrupts are taken and before the opcode fetch
python3 - <<'P'
p = "6510dtvcore.c"; s = open(p).read(); k = "    {\n        opcode_t opcode;\n"
assert s.count(k) == 1
s = s.replace(k, "#if defined(OLTRACE) && !defined(DRIVE_CPU)\n    while (ol_step(reg_pc, reg_a_read, reg_x, reg_y, CPU_IS_JAMMED, reg_sp)) {\n        CLK_INC();\n        while (CLK >= alarm_context_next_pending_clk(ALARM_CONTEXT)) {\n            alarm_context_dispatch(ALARM_CONTEXT, CLK);\n        }\n    }\n#endif\n" + k)
open(p, "w").write(s)
p = "mainc64cpu.c"; s = open(p).read(); k = "    bank_base_ready = true;\n"
assert s.count(k) == 1
s = s.replace(k, k + "#ifdef OLTRACE\n    ol_init();\n#endif\n"); open(p, "w").write(s)
p = "viciisc/vicii.c"; s = open(p).read()
s = s.replace("vsync_do_vsync(vicii.raster.canvas);", "{ extern void ol_vsync(void); vsync_do_vsync(vicii.raster.canvas); ol_vsync(); }"); open(p, "w").write(s)
# (a crash in 3.9 when a message has no colours and stdout is not a terminal)
p = "log.c"; s = open(p).read(); q = "        if (archdep_default_logger_is_terminal() == 0) {\n"
s = s.replace(q, q.replace("== 0)", "== 0 && nocolorpre)")); open(p, "w").write(s)
p = "c64/c64memrom.c"; s = open(p).read()
for r in ("kernal64", "basic64"):
    k = "uint8_t c64memrom_%s_read(uint16_t addr)\n{\n" % r
    assert k in s
    s = s.replace(k, k + "    { extern int ol_on, ol_rom_pc; extern void ol_data_read(unsigned); if (ol_on && !ol_rom_pc) { ol_data_read(addr); } }\n")
open(p, "w").write(s)
P
