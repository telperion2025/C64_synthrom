"""IEC serial bus + device-8 disk oracle: line-level protocol and disk channel.

Models TALK/LISTEN/UNLSN/UNTLK/ATN handshake and the 1541 command channel
enough to test LOAD/SAVE/directory behaviour. Oracle for src/kernal/iec.asm.
"""

ATN = "ATN"


class BusError(Exception):
    pass


class DiskDevice8:
    def __init__(self):
        self.files = {}
        self.in_buf = bytearray()
        self.out_buf = bytearray()
        self.listening = False
        self.talking = False
        self.secondary = None
        self.eoi = False
        self.status = 0

    def on_listen(self, secondary):
        self.listening = True
        self.secondary = secondary
        self.in_buf = bytearray()

    def on_unlisten(self):
        self.listening = False
        if self.secondary == 0:
            self._exec_command(bytes(self.in_buf))
        self.in_buf = bytearray()

    def on_talk(self, secondary):
        self.talking = True
        self.secondary = secondary
        out = self._channel_output()
        self.eoi = len(out) > 0
        self.out_buf = bytearray(out)

    def on_untalk(self):
        self.talking = False

    def receive(self, b):
        self.in_buf.append(b)

    def next_byte(self):
        if not self.out_buf:
            return None
        b = self.out_buf.pop(0)
        if not self.out_buf:
            self.eoi = True
        return b

    def _exec_command(self, cmd):
        name = cmd.decode("ascii", "replace").strip()
        if name.startswith("LOAD"):
            fname = name.split('"')[1] if '"' in name else "*"
            if fname == "$":
                self.last_dir = True
                self.status = 0
                return
            if fname == "*":
                fname = next(iter(self.files), None)
            data = self.files.get(fname)
            self.last_load = (fname, data)
            self.status = 0 if data is not None else 21
        elif name.startswith("SAVE"):
            parts = name.split('"')
            fname = parts[1] if len(parts) > 1 else "*"
            self.files[fname] = self.pending_save or b""
        elif name in ("$", "$0", "DIRECTORY"):
            self.last_dir = True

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

    def status_text(self):
        return "00,OK,00,00\r"


class IecBus:
    def __init__(self):
        self.devices = {}
        self.atn = False
        self.talker = None
        self.listeners = set()
        self.last_dev = None
        self.log = []

    def attach(self, dev, device):
        self.devices[dev] = device

    def talk(self, dev, secondary=0):
        self.untalk()
        self.unlisten()
        if dev not in self.devices:
            raise BusError("device not present")
        self.talker = (dev, secondary)
        self.last_dev = dev
        self.devices[dev].on_talk(secondary)
        self.log.append(("talk", dev, secondary))

    def listen(self, dev, secondary=0):
        if dev not in self.devices:
            raise BusError("device not present")
        self.listeners.add((dev, secondary))
        self.last_dev = dev
        self.devices[dev].on_listen(secondary)
        self.log.append(("listen", dev, secondary))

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

    def ciout(self, b):
        for dev, _ in self.listeners:
            self.devices[dev].receive(b)
        self.log.append(("byte", b))

    def acptr(self):
        if not self.talker:
            return None
        return self.devices[self.talker[0]].next_byte()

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
        if verify:
            match = all(mem[addr + i] == data[i] for i in range(n))
            return addr, n, match
        for i, b in enumerate(data):
            mem[addr + i] = b
        return addr, n, True

    def eoi(self):
        if not self.talker:
            return False
        return self.devices[self.talker[0]].eoi

    def readst(self):
        if self.last_dev is None:
            return 0
        return self.devices[self.last_dev].status
