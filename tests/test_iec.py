"""Tests for the IEC bus + disk device oracle."""

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "tools"))

from iec import BusError, DiskDevice8, IecBus


def make():
    bus = IecBus()
    disk = DiskDevice8()
    disk.files["GAME"] = b"\x01\x08\x00\x00PRG"
    bus.attach(8, disk)
    return bus, disk


def test_talk_listen_handshake():
    bus, disk = make()
    bus.set_atn(True)
    bus.listen(8, 0)
    for b in b'LOAD"GAME",8':
        bus.ciout(b)
    bus.set_atn(False)
    bus.unlisten()
    assert disk.last_load == ("GAME", b"\x01\x08\x00\x00PRG")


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


def test_device_not_present():
    bus, _ = make()
    try:
        bus.listen(9, 0)
        assert False
    except BusError:
        pass


def test_save_writes_file():
    bus, disk = make()
    disk.pending_save = b"DATA"
    bus.listen(8, 0)
    for b in b'SAVE"NEW",8':
        bus.ciout(b)
    bus.unlisten()
    assert disk.files["NEW"] == b"DATA"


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


def test_read_error_status():
    bus, disk = make()
    bus.listen(8, 0)
    for b in b'LOAD"MISSING",8':
        bus.ciout(b)
    bus.unlisten()
    assert bus.readst() == 21


def test_load_prg_into_memory():
    bus, disk = make()
    mem = bytearray(65536)
    addr, n, ok = bus.load_prg("GAME", mem)
    assert addr == 0x0801
    assert n == 7
    assert ok
    assert bytes(mem[0x0801:0x0808]) == b"\x01\x08\x00\x00PRG"


def test_verify_mismatch():
    bus, disk = make()
    mem = bytearray(65536)
    mem[0x0801] = 0xFF
    addr, n, ok = bus.load_prg("GAME", mem, verify=True)
    assert ok is False


def test_directory_via_bus():
    bus, disk = make()
    disk.files["DEMO"] = b"\x01\x08\x00\x00"
    text = bus.directory()
    assert '"GAME"' in text and '"DEMO"' in text


def test_verify_match():
    bus, disk = make()
    mem = bytearray(65536)
    bus.load_prg("GAME", mem)
    addr, n, ok = bus.load_prg("GAME", mem, verify=True)
    assert ok is True


def test_setlfs_setnam_setmsg_set_second_tksa():
    import re
    import subprocess
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
    subprocess.run([sys.executable, "tools/asm6502.py", "src/kernal/kernal.asm",
                    "-o", "/tmp/iec-kernal.bin"], cwd=root, check=True)
    k = open("/tmp/iec-kernal.bin", "rb").read()

    def jmp_target(addr):
        off = addr - 0xE000
        assert k[off] == 0x4C, "$%04X is not a jmp" % addr
        return k[off + 1] | (k[off + 2] << 8)

    # SETTMO/SECOND/TKSA must no longer be a bare rts at $F04C
    for addr in (0xFFA2, 0xFF93, 0xFF96):
        t = jmp_target(addr)
        assert k[t - 0xE000] != 0x60, "$%04X still a bare rts" % addr
    # SETLFS register convention (PRG): A=LFN, X=device (FA), Y=secondary (SA)
    src = open(os.path.join(root, "src/kernal/iec.asm")).read()
    assert re.search(r"do_setlfs:\s*\n\s*sta LFN\s*\n\s*stx FA\s*\n\s*sty SA", src)
    assert re.search(r"do_setnam:\s*\n\s*sta FNLEN\s*\n\s*stx FNADR\s*\n\s*sty FNADR\+1", src)
    assert re.search(r"do_setmsg:\s*\n\s*sta MSGFLG", src)
    assert re.search(r"do_settmo:\s*\n\s*sta TIMEOUT", src)
    # SECOND/TKSA send A unchanged (callers pass the combined byte)
    assert re.search(r"do_second:\s*\n\s*jsr iec_send_atn_byte\s*\n\s*rts", src)
    assert re.search(r"do_tksa:\s*\n\s*jsr iec_send_atn_byte", src)
    assert not re.search(r"do_second:\s*\n\s*ora", src)
    assert not re.search(r"do_tksa:\s*\n\s*ora", src)
    # $DD00 line map (PRG): bit3 ATN, bit4 CLK OUT, bit5 DATA OUT,
    # bit6 CLK IN, bit7 DATA IN; outputs active-low
    assert re.search(r"IEC_ATN\s*=\s*\$08", src)
    assert re.search(r"IEC_CLK_OUT\s*=\s*\$10", src)
    assert re.search(r"IEC_DATA_OUT\s*=\s*\$20", src)
    assert re.search(r"IEC_CLK_IN\s*=\s*\$40", src)
    assert re.search(r"IEC_DATA_IN\s*=\s*\$80", src)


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
