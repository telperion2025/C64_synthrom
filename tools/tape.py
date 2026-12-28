"""Datasette model: the documented CBM tape format as pulses, and .TAP files.

Written from public format descriptions (the C64 Programmer's Reference
Guide's tape buffer / header layout, and the community TAP format notes).
It is the oracle side of src/kernal/tape.asm: VICE plays the .TAP files this
writes to our KERNAL, and this reads back the .TAP files VICE records.

Pulses (one full square-wave cycle each, length in CPU cycles):
  S short ~384, M medium ~528, L long ~688   (TAP byte = cycles / 8)
Byte:   new-data marker L M, then 8 data bits LSB first, then a check bit
        that makes the count of 1s in the 9 bits odd.
        bit 0 = S M, bit 1 = M S.
End of data marker: L S (where the next byte's L M would be).
Block:  leader of S pulses; countdown $89..$81 (first copy) or $09..$01
        (repeat copy); the data bytes; one checksum byte (XOR of the data);
        end of data marker. Every block is written twice.
Header block (192 bytes, the tape buffer at $033C):
  0 type (1 relocatable program, 3 program at its own address, 4 data file
  header, 2 data file block, 5 end-of-tape), 1-2 start, 3-4 end (exclusive),
  5-20 file name padded with spaces, rest spaces.
"""

SHORT, MEDIUM, LONG = 384, 528, 688  # pulse lengths in CPU cycles
HEADER_LEN = 192
TAPE_BUFFER = 0x033C

# Block types: the first byte of a header or data block.
T_PRG, T_DATA, T_SEQ_HDR, T_PRG_ABS, T_EOT = 1, 2, 4, 3, 5


# The pulses of one byte: the marker, eight data bits, the check bit.
def byte_pulses(b):
    p = [LONG, MEDIUM]  # the marker: "a byte follows"
    ones = 0
    for i in range(8):  # lowest bit first
        if (b >> i) & 1:
            p += [MEDIUM, SHORT]
            ones += 1
        else:
            p += [SHORT, MEDIUM]
    if ones % 2 == 0:                       # check bit: odd count of 1s
        p += [MEDIUM, SHORT]
    else:
        p += [SHORT, MEDIUM]
    return p


def block_pulses(data, leader, repeat_leader=79, trailer=78):
    """Both copies of one block, leader first."""
    out = []
    for copy, lead in ((0x80, leader), (0x00, repeat_leader)):  # $80 marks the first copy's countdown
        out += [SHORT] * lead  # leader: lets the reader find the tape speed
        for n in range(9, 0, -1):  # countdown 9..1: where the data starts
            out += byte_pulses(copy | n)
        chk = 0  # checksum: XOR of all the data bytes
        for b in data:
            out += byte_pulses(b)
            chk ^= b
        out += byte_pulses(chk)
        out += [LONG, SHORT]  # end of data marker, no byte follows
    out += [SHORT] * trailer
    return out


# A 192-byte header block for the tape buffer: type, start, end, name.
def header(kind, start, end, name):
    h = bytearray(b" " * HEADER_LEN)  # the unused rest is spaces
    h[0] = kind
    h[1], h[2], h[3], h[4] = start & 0xFF, start >> 8, end & 0xFF, end >> 8
    nb = name.encode("ascii") if isinstance(name, str) else bytes(name)
    h[5:5 + len(nb[:16])] = nb[:16]  # at most 16 characters of the name
    return bytes(h)


def program_pulses(name, start, data, kind=T_PRG):
    """A whole program file: header block, then the data block."""
    return (block_pulses(header(kind, start, start + len(data), name), leader=0x6A00) +
            block_pulses(bytes(data), leader=0x1500))  # the data block has the shorter leader


def data_file_pulses(name, data, eot=False):
    """A data file as OPEN 1,1,1 writes it: a type-4 header, then 192-byte
    blocks of type 2 + 191 data bytes; a 0 byte follows the last data byte
    (in a block of its own when the data fills the last one exactly)."""
    p = block_pulses(header(T_SEQ_HDR, 0, 0, name), leader=0x6A00)
    body = bytes(data) + b"\x00"  # the 0 byte ends the file
    for i in range(0, len(body), 191):  # the type byte leaves 191 bytes a block
        chunk = body[i:i + 191]
        p += block_pulses(bytes([T_DATA]) + chunk + b" " * (191 - len(chunk)), leader=0x1500)
    if eot:
        p += block_pulses(header(T_EOT, 0, 0, ""), leader=0x6A00)
    return p


def data_file_bytes(blocks):
    """The data of a file from its type-2 blocks, up to the 0 terminator."""
    out = bytearray()
    for b in blocks:
        assert b[0] == T_DATA and len(b) == HEADER_LEN, "not a data block"
        body = b[1:]
        if 0 in body:
            return bytes(out + body[:body.index(0)])
        out += body
    raise ValueError("no terminator")


def worn(pulses, speed=1.0, flutter=0.0, period=2000, jitter=0, seed=1):
    """A tape as preservation copies come: played at another speed (each
    pulse scaled by 1/speed), with flutter (a slow +-fraction wave over
    period pulses) and random jitter (+-cycles on each pulse)."""
    import math
    import random
    # A fixed seed, so that a failing test fails again.
    rng = random.Random(seed)
    out = []
    for i, c in enumerate(pulses):
        # speed and flutter both scale the pulse
        k = (1 + flutter * math.sin(2 * math.pi * i / period)) / speed
        # never shorter than one TAP unit
        out.append(max(8, int(round(c * k + rng.uniform(-jitter, jitter)))))
    return out


def write_tap(path, pulses):
    """TAP version 1: one byte per pulse (cycles / 8); 0 + 24-bit for long."""
    body = bytearray()
    for c in pulses:
        v = (c + 4) // 8  # to the nearest 8 cycles
        if 0 < v < 256:
            body.append(v)
        else:
            # too long for a byte: 0, then 24 bits
            body += bytes([0, c & 0xFF, (c >> 8) & 0xFF, (c >> 16) & 0xFF])
    with open(path, "wb") as f:
        # signature, version 1, length, pulses
        f.write(b"C64-TAPE-RAW" + bytes([1, 0, 0, 0]) + len(body).to_bytes(4, "little") + body)


# The pulse lengths, in cycles, of a .TAP file, version 0 or 1.
def read_tap(path):
    raw = open(path, "rb").read()
    assert raw[:12] in (b"C64-TAPE-RAW", b"C16-TAPE-RAW"), "not a TAP file"
    ver = raw[12]
    n = int.from_bytes(raw[16:20], "little")
    body = raw[20:20 + n]
    pulses, i = [], 0
    while i < len(body):
        v = body[i]
        if v:  # one byte: units of 8 cycles
            pulses.append(v * 8)
            i += 1
        elif ver == 0:  # version 0: a 0 only means "longer than that"
            pulses.append(256 * 8)
            i += 1
        else:
            # version 1: the exact length follows
            pulses.append(int.from_bytes(body[i + 1:i + 4], "little"))
            i += 4
    return pulses


# Which of the three pulses a length is; the limits lie half way between.
def classify(c):
    if c < (SHORT + MEDIUM) // 2:
        return "S"
    if c < (MEDIUM + LONG) // 2:
        return "M"
    if c < 1200:
        return "L"
    return "-"                              # silence / gap


def decode_blocks(pulses):
    """Every block copy found: list of (countdown first byte, data bytes
    without the checksum, checksum ok)."""
    s = "".join(classify(c) for c in pulses)  # the whole tape as a string of letters
    blocks = []
    i = 0
    while True:
        i = s.find("SSSSSSSSLM", i)  # leader pulses, then the first byte's marker
        if i < 0:
            return blocks
        i += 8  # skip the leader; i is at "LM"
        got = []
        while s.startswith("LM", i):
            bits = s[i + 2:i + 20]  # 9 pairs: 8 bits and the check bit
            if len(bits) < 18:
                break
            b, ones, ok = 0, 0, True
            for k in range(9):
                pair = bits[2 * k:2 * k + 2]
                if pair == "MS":  # medium-short: a 1
                    if k < 8:
                        b |= 1 << k
                    ones += 1
                elif pair != "SM":  # anything but short-medium is an error
                    ok = False
            if not ok or ones % 2 == 0:  # bad pair or wrong check bit: the block ends here
                break
            got.append(b)
            i += 20  # marker (2) + 18 pulses
        ended = s.startswith("LS", i)
        # A block has a countdown of 9 and a checksum at least, and its end
        # marker. Anything shorter was noise, or a read that broke off.
        if len(got) >= 10 and ended and got[0] in (0x89, 0x09):
            cd = got[:9]
            if cd == [got[0] - k for k in range(9)]:  # $89..$81 or $09..$01, complete
                data, chk = got[9:-1], got[-1]
                x = 0
                for b in data:
                    x ^= b
                blocks.append((got[0], bytes(data), x == chk))
        i += 2  # look on after the marker


def files_on_tape(pulses):
    """[(header bytes, data bytes or None)] from first copies (repeat copy
    when the first is bad)."""
    blocks = decode_blocks(pulses)
    out, k = [], 0
    while k < len(blocks):
        cd, data, ok = blocks[k]
        # A repeat copy whose first copy was good adds nothing.
        if cd == 0x09 and k and blocks[k - 1][0] == 0x89 and blocks[k - 1][2]:
            k += 1
            continue
        # a header: starts a new file
        if len(data) == HEADER_LEN and data[0] in (T_PRG, T_PRG_ABS, T_SEQ_HDR, T_EOT):
            out.append([data, None])
        elif out and out[-1][1] is None:  # the block after a header is its data
            out[-1][1] = data
        k += 1
    return [tuple(f) for f in out]
