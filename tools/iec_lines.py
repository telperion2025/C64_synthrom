"""Line-level IEC oracle: $DD00 port model (open-collector, active-low) and a
line-level disk device that performs the real handshake.

Bit map per PRG: bit 3 ATN OUT, bit 4 CLK OUT, bit 5 DATA OUT (outputs),
bit 6 CLK IN, bit 7 DATA IN. A 0 written to an output bit pulls the line
low (asserted); inputs read 0 when the line is low.

Used by tests/test_iec_lines.py to run the assembled KERNAL serial routines
in sim6502 against a device that actually answers the handshake.
"""

ATN_OUT = 0x08
CLK_OUT = 0x10
DATA_OUT = 0x20
CLK_IN = 0x40
DATA_IN = 0x80


class LineBus:
    def __init__(self, device):
        self.dev = device
        self.port = 0xFF

    def write(self, v):
        self.port = v & 0xFF
        self.dev.update(self)

    def read(self):
        self.dev.update(self)
        p = self.port
        clk_low = (not (p & CLK_OUT)) or self.dev.dev_clk
        data_low = (not (p & DATA_OUT)) or self.dev.dev_data
        v = p
        v = (v & ~CLK_IN) if clk_low else (v | CLK_IN)
        v = (v & ~DATA_IN) if data_low else (v | DATA_IN)
        return v & 0xFF


class LineDisk:
    """Device 8 at the line level. Mirrors the handshake the KERNAL uses:
    send: ready = DATA low/CLK high, CLK IN low = ready, per bit CLK pulse,
    DATA IN low = ack. receive: per bit CLK IN low = bit ready, DATA IN
    sampled, ack by pulling DATA low after CLK releases."""

    def __init__(self):
        self.files = {"DEMO": b"\x01\x08\x00\x00PRG"}
        self.dev_clk = False
        self.dev_data = False
        self.prev_port = 0xFF
        self.rx_shift = 0
        self.rx_bits = 0
        self.rx_state = "idle"
        self.rx_started = False
        self.rx_wait = 0
        self.cmd = bytearray()
        self.listening = False
        self.talking = False
        self.sa = 0
        self.out_buf = bytearray()
        self.tx_bits = 0
        self.tx_state = "idle"
        self.tx_wait = 0
        self.talk_armed = False
        self.passive = False
        self.eoi = False
        self.status = 0
        self.log = []

    def lines(self, bus):
        p = bus.port
        atn = not (p & ATN_OUT)
        clk = bool(p & CLK_OUT) and not self.dev_clk
        data = bool(p & DATA_OUT) and not self.dev_data
        return atn, clk, data

    def update(self, bus):
        atn, clk, data = self.lines(bus)
        port, p_port = bus.port, self.prev_port
        if self.passive and not atn:
            pass  # bus idle after talk: ignore ack pulses
        elif atn or not self.talking:
            self._listen(atn, clk, data, port, p_port)
        else:
            self._talk(atn, clk, data, port, p_port)
        self.prev_port = bus.port

    # ---- device as listener (computer sends) ----
    # Edges are tracked on the computer's raw output bits: the device's own
    # pulls would mask them on the combined line.
    def _listen(self, atn, clk, data, port, p_port):
        if self.rx_state == "idle":
            if not (port & DATA_OUT) and (port & CLK_OUT):
                self.dev_clk = True
                self.rx_shift = 0
                self.rx_bits = 0
                self.rx_started = False
                self.rx_state = "rx"
        elif self.rx_state == "rx":
            if (p_port & CLK_OUT) and not (port & CLK_OUT):
                bit = 1 if data else 0
                self.rx_shift |= bit << self.rx_bits
                self.rx_bits += 1
                self.rx_started = True
                self.dev_data = True
                self.rx_wait = 0
            elif not (p_port & CLK_OUT) and (port & CLK_OUT):
                self.dev_clk = False
                self.dev_data = False
            else:
                pass
            if self.rx_bits == 8:
                self._deliver(self.rx_shift, atn)
                self.rx_shift = 0
                self.rx_bits = 0
            if (port & CLK_OUT) and (port & DATA_OUT) and self.rx_bits == 0 and self.rx_started:
                self.dev_clk = False
                self.rx_state = "idle"

    def _deliver(self, b, atn):
        self.log.append(("byte", b, atn))
        if atn:
            self._atn_byte(b)
        elif self.listening:
            self.cmd.append(b)

    def _atn_byte(self, b):
        self.passive = False
        if b == 0x3F:
            self.listening = False
            if self.sa == 0 and self.cmd:
                self._exec(bytes(self.cmd))
            self.cmd = bytearray()
        elif b == 0x5F:
            self.talking = False
        elif 0x20 <= b <= 0x3F:
            if b - 0x20 == 8:
                self.listening = True
                self.sa = 0
        elif 0x40 <= b <= 0x5F:
            if b - 0x40 == 8:
                self.talking = True
                self.sa = 0
                self._start_talk()
        elif 0x60 <= b <= 0x7F:
            self.sa = b - 0x60
            if self.talking:
                self.talk_armed = True
        elif 0xE0 <= b <= 0xFF:
            self.sa = b - 0xE0
            if self.talking:
                self.talk_armed = True

    def _exec(self, cmd):
        name = cmd.decode("ascii", "replace").strip()
        if name.startswith("L") and len(name) > 1:
            fname = name[1:]
            if fname == "$":
                self.out_buf = bytearray(self._directory())
                self.status = 0
            else:
                data = self.files.get(fname)
                if data is None:
                    self.status = 21
                else:
                    self.out_buf = bytearray(data)
                    self.status = 0
        elif name.startswith("S") and len(name) > 1:
            self.files[name[1:]] = b""
            self.status = 0

    def _directory(self):
        lines = ["0 \"%s\" %d" % (n, len(d)) for n, d in self.files.items()]
        return ("\n".join(lines) + "\n").encode("ascii")

    # ---- device as talker (device sends, computer receives) ----
    def _start_talk(self):
        if self.sa == 15:
            self.out_buf = bytearray(b"00,OK,00,00\r")
        self.tx_state = "idle"
        self.eoi = False

    def _talk(self, atn, clk, data, port, p_port):
        # Two-phase per bit: CLK held low with DATA set; the computer samples
        # then pulses DATA OUT low (one bit consumed per pulse). Talking
        # starts only after ATN is released following the secondary address.
        if self.tx_state == "idle":
            if not self.out_buf:
                if self.talking:
                    self.talking = False
                    self.eoi = True
                    self.dev_clk = False
                    self.dev_data = False
                    self.rx_state = "idle"
                    self.rx_bits = 0
                    self.passive = True
                return
            if self.talk_armed and not atn and (port & DATA_OUT) and (port & CLK_OUT):
                self.talk_armed = False
                self._tx_bit()
        elif self.tx_state == "tx":
            if (p_port & DATA_OUT) and not (port & DATA_OUT):
                self.tx_bits += 1
                if self.tx_bits == 8:
                    self.out_buf.pop(0)
                    self.tx_bits = 0
                    if not self.out_buf:
                        self.eoi = True
                        self.talking = False
                        self.dev_clk = False
                        self.dev_data = False
                        self.tx_state = "idle"
                        self.rx_state = "idle"
                        self.rx_bits = 0
                        self.passive = True
                        return
                self._tx_bit()

    def _tx_bit(self):
        b = self.out_buf[0]
        bit = (b >> self.tx_bits) & 1
        self.dev_data = not bit
        self.dev_clk = True
        self.tx_wait = 0
        self.tx_state = "tx"
