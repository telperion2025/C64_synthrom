"""Indirect vector table oracle: RESTORE defaults for $0314-$0333.

Vector addresses are documented interface (PRG appendix); targets are our own
ROM entry labels, kept symbolic here. Oracle for do_restor in kernal.asm.
"""

VECTOR_RANGE = range(0x0314, 0x0334)

# Each vector takes two bytes, low byte first. ($0317 is the high byte of
# BRK's vector, which starts at $0316.)
DEFAULT_VECTORS = {
    0x0314: "irq",
    0x0317: "brk",
    0x0318: "nmi",
    0x031A: "open",
    0x031C: "close",
    0x031E: "chkin",
    0x0320: "chkout",
    0x0322: "clrchn",
    0x0324: "basin",
    0x0326: "bsout",
    0x0328: "stop",
    0x032A: "getin",
    0x032C: "clall",
    0x032E: "load",
    0x0330: "save",
}


# What RESTOR does, in outline: every vector gets a value (1 stands for "set";
# the real targets are ROM addresses).
def restor(mem):
    for addr, label in DEFAULT_VECTORS.items():
        mem[addr] = 1
        mem[addr + 1] = 1
    return mem
