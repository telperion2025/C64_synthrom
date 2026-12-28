"""IEC serial bus + device-8 disk oracle: line-level protocol and disk channel.

Models TALK/LISTEN/UNLSN/UNTLK/ATN handshake and the 1541 command channel
enough to test LOAD/SAVE/directory behaviour. Oracle for src/kernal/iec.asm.
"""

ATN = "ATN"  # (name of the attention line, for the log)


# Raised where the KERNAL would report ?DEVICE NOT PRESENT.
class BusError(Exception):
    pass


# A very small disk drive. Files are kept in a dictionary, name to bytes;
# commands arrive as bytes on a channel (secondary address) and take effect
# when the computer says UNLISTEN, as on a 1541.
class DiskDevice8:
    def __init__(self):
        self.files = {}  # name to contents (a .PRG with its load address)
        self.in_buf = bytearray()  # bytes received since LISTEN
        self.out_buf = bytearray()  # bytes still to be sent
        self.listening = False  # the drive is the listener ...
        self.talking = False  # ... or the talker
        self.secondary = None  # channel: 0 load, 1 save, 15 command/error
        self.eoi = False  # End Or Identify: the last byte is on its way
        self.status = 0  # 0 is OK; 21 stands for a failed load

    # LISTEN with a secondary address: start collecting bytes for it.
    def on_listen(self, secondary):
        self.listening = True
        self.secondary = secondary
        self.in_buf = bytearray()

    # UNLISTEN ends what was sent. On channel 0 it is a command to carry out.
    def on_unlisten(self):
        self.listening = False
        if self.secondary == 0:
            self._exec_command(bytes(self.in_buf))
        self.in_buf = bytearray()

    # TALK: work out all the output for the channel now; next_byte() hands it
    # out.
    def on_talk(self, secondary):
        self.talking = True
        self.secondary = secondary
        out = self._channel_output()
        self.eoi = len(out) > 0
        self.out_buf = bytearray(out)

    def on_untalk(self):
        self.talking = False

    # One byte from the computer.
    def receive(self, b):
        self.in_buf.append(b)

    # One byte to the computer, or None when there is nothing left. EOI goes
    # up with the last one.
    def next_byte(self):
        if not self.out_buf:
            return None
        b = self.out_buf.pop(0)
        if not self.out_buf:
            self.eoi = True
        return b

    # Carry out a command in the text form this model uses: LOAD"name",
    # SAVE"name", or $ for the directory. (Real drives get only the name; the
    # text form keeps the tests readable.)
    def _exec_command(self, cmd):
        name = cmd.decode("ascii", "replace").strip()
        if name.startswith("LOAD"):
            fname = name.split('"')[1] if '"' in name else "*"  # the part between the quotes
            if fname == "$":
                self.last_dir = True
                self.status = 0
                return
            if fname == "*":
                fname = next(iter(self.files), None)  # "*" is the first file on the disk
            data = self.files.get(fname)
            self.last_load = (fname, data)  # what TALK on channel 0 will send
            self.status = 0 if data is not None else 21
        elif name.startswith("SAVE"):
            parts = name.split('"')
            fname = parts[1] if len(parts) > 1 else "*"
            self.files[fname] = self.pending_save or b""
        elif name in ("$", "$0", "DIRECTORY"):
            self.last_dir = True

    # What a TALK on the current channel sends: the status on channel 15, a
    # loaded file's bytes, the directory as text lines, or else the OK
    # message.
    def _channel_output(self):
        if self.secondary == 15:
            return bytearray(self.status_text(), "ascii")
        if getattr(self, "last_load", None) and self.last_load[1] is not None:
            return bytearray(self.last_load[1])
        if getattr(self, "last_dir", False):
            lines = []
            for name, data in self.files.items():
                lines.append("0 \"%s\" %d" % (name, len(data)))
            return bytearray(("\n".join(lines) + "\n").encode("ascii"))
        return bytearray(b"00,OK,00,00\n")

    # The answer on the error channel (always the good one here).
    def status_text(self):
        return "00,OK,00,00\r"


# The bus from the computer's side, with the calls named after the KERNAL's.
# Every action is put in `log`, which is what the protocol tests check.
class IecBus:
    def __init__(self):
        self.devices = {}  # device number to device
        self.atn = False  # attention line
        self.talker = None  # (device, secondary) now talking, or None
        self.listeners = set()  # those now listening
        self.last_dev = None  # the one READST answers for
        self.log = []

    def attach(self, dev, device):
        self.devices[dev] = device

    # TALK: only one device can talk, so whoever had the bus gives it up
    # first.
    def talk(self, dev, secondary=0):
        self.untalk()
        self.unlisten()
        if dev not in self.devices:
            raise BusError("device not present")
        self.talker = (dev, secondary)
        self.last_dev = dev
        self.devices[dev].on_talk(secondary)
        self.log.append(("talk", dev, secondary))

    # LISTEN: more than one device may listen at the same time.
    def listen(self, dev, secondary=0):
        if dev not in self.devices:
            raise BusError("device not present")
        self.listeners.add((dev, secondary))
        self.last_dev = dev
        self.devices[dev].on_listen(secondary)
        self.log.append(("listen", dev, secondary))

    # UNLISTEN goes to all of them.
    def unlisten(self):
        for dev, sa in list(self.listeners):
            self.devices[dev].on_unlisten()
        self.listeners.clear()

    def untalk(self):
        if self.talker:
            self.devices[self.talker[0]].on_untalk()
            self.talker = None

    def set_atn(self, on):
        self.atn = on
        self.log.append(("atn", on))

    # CIOUT: a byte to every listener.
    def ciout(self, b):
        for dev, _ in self.listeners:
            self.devices[dev].receive(b)
        self.log.append(("byte", b))

    # ACPTR: a byte from the talker; None with no talker or at the end.
    def acptr(self):
        if not self.talker:
            return None
        return self.devices[self.talker[0]].next_byte()

    # LOAD"$",8 as one call: send the command under ATN, then read until the
    # drive has nothing more. Returns the text.
    def directory(self):
        self.set_atn(True)
        self.listen(8, 0)
        for b in b'LOAD"$",8':
            self.ciout(b)
        self.set_atn(False)
        self.unlisten()
        self.talk(8, 0)
        out = bytearray()
        while True:
            b = self.acptr()
            if b is None:
                break
            out.append(b)
        self.untalk()
        return bytes(out).decode("ascii", "replace")

    # LOAD (or VERIFY) a program into `mem` at the address in its first two
    # bytes. Returns (address, length, whether the bytes match). The two
    # address bytes are counted, and stored, as part of the data here.
    def load_prg(self, name, mem, verify=False):
        disk = self.devices[8]
        self.set_atn(True)
        self.listen(8, 0)
        for b in ('LOAD"%s",8' % name).encode("ascii"):
            self.ciout(b)
        self.set_atn(False)
        self.unlisten()
        self.talk(8, 0)
        raw = bytearray()
        while True:
            b = self.acptr()
            if b is None:
                break
            raw.append(b)
        self.untalk()
        addr = raw[0] | (raw[1] << 8)
        data = bytes(raw)
        n = len(data)
        if verify:  # VERIFY: compare and change nothing
            match = all(mem[addr + i] == data[i] for i in range(n))
            return addr, n, match
        for i, b in enumerate(data):
            mem[addr + i] = b
        return addr, n, True

    # Has the talker signalled its last byte?
    def eoi(self):
        if not self.talker:
            return False
        return self.devices[self.talker[0]].eoi

    # READST for the device used last.
    def readst(self):
        if self.last_dev is None:
            return 0
        return self.devices[self.last_dev].status
