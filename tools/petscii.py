"""PETSCII / C64 screen-code conversion and hashing helpers."""

import hashlib

SCREEN_W = 40
SCREEN_H = 25

# Stand-ins for the graphics characters: they make a screen dump readable but
# are not the exact shapes.
_GRAPHICS = "▁▂▃▄▅▆▇█▉▊▋▌▍▎▏▐░▒▓▔▕▖▗▘▙▚▛▜▝▞▟■□▢▣▤▥▦▧▨▩▪▫▬▭▮▯▰▱▲△▴▵▶▷▸▹►▻"


# One character for each screen code 0-127: @ and the letters, five signs, the
# ASCII characters from space to ?, then graphics.
def _build_table():
    t = ["@"] + [chr(ord("A") + i) for i in range(26)]
    t += ["[", "£", "]", "↑", "←"]
    t += [chr(c) for c in range(0x20, 0x40)]
    t += list(_GRAPHICS)[:32]
    t += list(_GRAPHICS)[:32]
    t = (t + ["?"] * 128)[:128]  # exactly 128 entries
    return t


SCREEN_TO_CHAR = _build_table()


# Screen memory as 25 lines of text. Bit 7 (reversed) is ignored.
def screen_grid(screen_ram: bytes) -> str:
    if len(screen_ram) < SCREEN_W * SCREEN_H:
        raise ValueError("screen RAM too short: %d bytes" % len(screen_ram))
    lines = []
    for row in range(SCREEN_H):
        base = row * SCREEN_W
        lines.append("".join(SCREEN_TO_CHAR[screen_ram[base + col] & 0x7F] for col in range(SCREEN_W)))
    return "\n".join(lines)


# One hash for what is on the screen; two runs with the same one show the same
# characters.
def screen_hash(screen_ram: bytes) -> str:
    return hashlib.sha256(screen_ram[: SCREEN_W * SCREEN_H]).hexdigest()


def ram_hash(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()
