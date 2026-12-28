"""Tests for the IEC bus + disk device oracle."""

import os
import sys

# The modules under test are in tools/.
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from iec import BusError, DiskDevice8, IecBus


# A bus with a drive 8 that holds one file.
def make():
    bus = IecBus()
    disk = DiskDevice8()
    disk.files["GAME"] = b"\x01\x08\x00\x00PRG"  # $0801, then five bytes
    bus.attach(8, disk)
    return bus, disk


# A LOAD command sent under ATN reaches the drive.
def test_talk_listen_handshake():
    bus, disk = make()
    bus.set_atn(True)
    bus.listen(8, 0)
    for b in b'LOAD"GAME",8':
        bus.ciout(b)
    bus.set_atn(False)
    bus.unlisten()
    assert disk.last_load == ("GAME", b"\x01\x08\x00\x00PRG")


# After the command the drive sends the file, byte by byte.
def test_talk_reads_bytes():
    bus, disk = make()
    bus.listen(8, 0)
    for b in b'LOAD"GAME",8':
        bus.ciout(b)
    bus.unlisten()
    bus.talk(8, 0)
    data = bytearray()
    while True:
        b = bus.acptr()
        if b is None:
            break
        data.append(b)
    bus.untalk()
    assert bytes(data) == b"\x01\x08\x00\x00PRG"


# The name $ gives the directory.
def test_directory_listing():
    bus, disk = make()
    bus.listen(8, 0)
    for b in b'LOAD"$",8':
        bus.ciout(b)
    bus.unlisten()
    bus.talk(8, 0)
    out = bytearray()
    while True:
        b = bus.acptr()
        if b is None:
            break
        out.append(b)
    bus.untalk()
    assert b'"GAME"' in bytes(out)


# Nobody answers for device 9.
def test_device_not_present():
    bus, _ = make()
    try:
        bus.listen(9, 0)
        assert False
    except BusError:
        pass


# SAVE stores what was sent as the file's contents.
def test_save_writes_file():
    bus, disk = make()
    disk.pending_save = b"DATA"
    bus.listen(8, 0)
    for b in b'SAVE"NEW",8':
        bus.ciout(b)
    bus.unlisten()
    assert disk.files["NEW"] == b"DATA"


# EOI is set after the last byte, and the status is OK.
def test_eoi_and_status():
    bus, disk = make()
    bus.listen(8, 0)
    for b in b'LOAD"GAME",8':
        bus.ciout(b)
    bus.unlisten()
    bus.talk(8, 0)
    n = 0
    while bus.acptr() is not None:
        n += 1
    assert bus.eoi()
    assert bus.readst() == 0
    bus.untalk()


# A file that is not there: the status is not 0.
def test_read_error_status():
    bus, disk = make()
    bus.listen(8, 0)
    for b in b'LOAD"MISSING",8':
        bus.ciout(b)
    bus.unlisten()
    assert bus.readst() == 21


# LOAD puts the file at the address in its first two bytes (the model stores
# those two bytes as well).
def test_load_prg_into_memory():
    bus, disk = make()
    mem = bytearray(65536)
    addr, n, ok = bus.load_prg("GAME", mem)
    assert addr == 0x0801
    assert n == 7
    assert ok
    assert bytes(mem[0x0801:0x0808]) == b"\x01\x08\x00\x00PRG"


# VERIFY sees a wrong byte ...
def test_verify_mismatch():
    bus, disk = make()
    mem = bytearray(65536)
    mem[0x0801] = 0xFF
    addr, n, ok = bus.load_prg("GAME", mem, verify=True)
    assert ok is False


# The directory names both files.
def test_directory_via_bus():
    bus, disk = make()
    disk.files["DEMO"] = b"\x01\x08\x00\x00"
    text = bus.directory()
    assert '"GAME"' in text and '"DEMO"' in text


# ... and is content when all are right.
def test_verify_match():
    bus, disk = make()
    mem = bytearray(65536)
    bus.load_prg("GAME", mem)
    addr, n, ok = bus.load_prg("GAME", mem, verify=True)
    assert ok is True


def _call(k, addr, a=0, x=0, y=0):
    """Run the real KERNAL bytes in sim6502: JSR addr from a stub, return
    (cpu, mem) once it comes back."""
    sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))
    import sim6502
    mem = bytearray(65536)
    mem[0xE000:] = k
    mem[0xC000:0xC004] = bytes([0x20, addr & 0xFF, addr >> 8, 0x00])  # jsr addr; brk
    cpu = sim6502.CPU(mem)
    cpu.pc, cpu.a, cpu.x, cpu.y = 0xC000, a, x, y
    for _ in range(10000):
        if cpu.pc == 0xC003:  # back at the BRK after the JSR
            return cpu, mem
        cpu.step()
    raise AssertionError("call $%04X did not return" % addr)


def test_setlfs_setnam_setmsg_settmo_contract():
    """Register conventions from the Programmer's Reference Guide, checked by
    executing the assembled jump table entries (not by reading the source)."""
    import subprocess
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
    subprocess.run([sys.executable, "tools/asm6502.py", "src/kernal/kernal.asm",
                    "-o", "/tmp/iec-kernal.bin"], cwd=root, check=True)
    k = open("/tmp/iec-kernal.bin", "rb").read()
    # SETLFS ($FFBA): A = logical file -> $B8, X = device -> $BA, Y = SA -> $B9
    _, mem = _call(k, 0xFFBA, a=15, x=8, y=2)
    assert (mem[0xB8], mem[0xBA], mem[0xB9]) == (15, 8, 2)
    # SETNAM ($FFBD): A = length -> $B7, X/Y = address -> $BB/$BC
    _, mem = _call(k, 0xFFBD, a=5, x=0x34, y=0x12)
    assert (mem[0xB7], mem[0xBB], mem[0xBC]) == (5, 0x34, 0x12)
    # SETMSG ($FF90): A -> MSGFLG $9D
    _, mem = _call(k, 0xFF90, a=0xC0)
    assert mem[0x9D] == 0xC0
    # SETTMO ($FFA2): A -> $0285
    _, mem = _call(k, 0xFFA2, a=0x80)
    assert mem[0x0285] == 0x80
    # READST ($FFB7): A = ST ($90)
    sys.path.insert(0, os.path.join(root, "tools"))
    import sim6502
    mem = bytearray(65536)
    mem[0xE000:] = k
    mem[0x90] = 0x42
    mem[0xC000:0xC004] = bytes([0x20, 0xB7, 0xFF, 0x00])
    cpu = sim6502.CPU(mem)
    cpu.pc = 0xC000
    while cpu.pc != 0xC003:  # (JSR READST, up to the BRK)
        cpu.step()
    assert cpu.a == 0x42
    # SECOND/TKSA/LISTEN/TALK bus behaviour is checked in VICE against the
    # real 1541 DOS (tools/vice_test.py, case_disk_*): a wrong byte there
    # makes the drive misbehave.


# Run every function here whose name starts with test_, in the order of the
# names, and count the failures. The exit code is 1 when one failed, which
# stops make.
def main():
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    failed = 0
    for t in tests:
        try:
            t()
            print("ok   %s" % t.__name__)
        except AssertionError as e:
            failed += 1
            print("FAIL %s: %s" % (t.__name__, e))
    print("%d/%d passed" % (len(tests) - failed, len(tests)))
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
