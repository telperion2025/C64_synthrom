"""PETSCII / C64 screen-code conversion and hashing helpers."""

import hashlib

SCREEN_W = 40
SCREEN_H = 25

_GRAPHICS = "▁▂▃▄▅▆▇█▉▊▋▌▍▎▏▐░▒▓▔▕▖▗▘▙▚▛▜▝▞▟■□▢▣▤▥▦▧▨▩▪▫▬▭▮▯▰▱▲△▴▵▶▷▸▹►▻"


def _build_table():
    t = ["@"] + [chr(ord("A") + i) for i in range(26)]
    t += ["[", "£", "]", "↑", "←"]
    t += [chr(c) for c in range(0x20, 0x40)]
    t += list(_GRAPHICS)[:32]
    t += list(_GRAPHICS)[:32]
    t = (t + ["?"] * 128)[:128]
    return t


SCREEN_TO_CHAR = _build_table()


def screen_grid(screen_ram: bytes) -> str:
    if len(screen_ram) < SCREEN_W * SCREEN_H:
        raise ValueError("screen RAM too short: %d bytes" % len(screen_ram))
    lines = []
    for row in range(SCREEN_H):
        base = row * SCREEN_W
        lines.append("".join(SCREEN_TO_CHAR[screen_ram[base + col] & 0x7F] for col in range(SCREEN_W)))
    return "\n".join(lines)


def screen_hash(screen_ram: bytes) -> str:
    return hashlib.sha256(screen_ram[: SCREEN_W * SCREEN_H]).hexdigest()


def ram_hash(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()
