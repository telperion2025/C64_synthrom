#!/usr/bin/env python3
"""Run programs and cartridges on the stock ROMs and on ours in the oltrace
build of x64sc, and compare the runs (tools/oltrace/README.md).

  compare.py extract <Tapecart folder> <games folder>
      take the single-load programs out of OneLoad64 .tcrt volumes: one
      .prg each, and index.json with their names
  compare.py run -o <results> [-j N] [--only id,id...] <games folder or .crt files>
      run each one on both ROM sets and write <results>/<id>.json. A second
      call goes on where the first stopped; the stock runs are kept in
      <results>/stock and used again for the next build
  compare.py report <results>
      how many ran the same, and a line for each one that has to be looked at
  compare.py sheet <results> <picture.png> <id>...
      screens of both runs, stock above ours

The ROMs and the emulator come from the environment:
  OL_VICE   the patched VICE tree (default ~/vice-3.9)
  OL_STOCK  folder with kernal-901227-03.bin and basic-901226-01.bin
            (default: VICE's own data/C64)
  OL_OURS   folder with synth-kernal.bin, synth-basic.bin and
            synth-chargen.bin (default: build/ of this repository)
Both sides use our character set, so that the pictures compare. Games and
stock ROM images stay out of the repository.
"""
import argparse, glob, hashlib, json, os, random, struct, subprocess, sys, zlib
from concurrent.futures import ThreadPoolExecutor

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
VICE = os.path.expanduser(os.environ.get("OL_VICE", "~/vice-3.9"))
STOCK = os.environ.get("OL_STOCK", VICE + "/data/C64")
OURS = os.environ.get("OL_OURS", os.path.join(HERE, "..", "..", "build"))
ROMS = {"stock": (STOCK + "/kernal-901227-03.bin", STOCK + "/basic-901226-01.bin"),
        "ours": (OURS + "/synth-kernal.bin", OURS + "/synth-basic.bin")}
FRAMES = 1800                   # 36 seconds
# The frames at which a screen is saved.
SHOTS = (50, 250, 480, 800, 1120, 1450, FRAMES - 1)
SKEWS = (7001, 14503)           # cycles; how much a mere delay changes a run


def script():
    """The input for every run: the keys and buttons that start most games,
    then play at random (always the same way)."""
    rng, acts = random.Random(64), []

    def joy(f, port, bits):
        acts.append((f, "j %d %d" % (port, bits)))

    def key(f, row, col, n=6):
        acts.append((f, "k %d %d 1" % (row, col)))
        acts.append((f + n, "k %d %d 0" % (row, col)))

    for f, port in ((80, 2), (160, 1), (380, 2), (470, 2)):
        joy(f, port, 16)
        joy(f + 8, port, 0)
    for f, row, col in ((120, 7, 4), (200, 0, 4), (230, 0, 1), (270, 7, 0),     # space F1 RETURN 1
                        (310, 0, 3), (340, 0, 5), (420, 4, 7), (440, 7, 4)):    # F7 F3 N space
        key(f, row, col)
    f = 500
    while f < FRAMES - 60:
        port = 1 if (f // 300) % 2 == 0 else 2
        bits = rng.choice([1, 2, 4, 8, 8, 4, 5, 9, 6, 10, 0]) | (16 if rng.random() < .45 else 0)
        n = rng.randint(6, 30)
        joy(f, port, bits)
        joy(f + n, port, 0)
        f += n + 2
        if rng.random() < .05:
            key(f, 7, 4)
            f += 8
        if rng.random() < .02:
            key(f, 0, 1)
            f += 8
    acts += [(f, "s") for f in SHOTS] + [(FRAMES - 1, "x")]
    return "".join("%d %s\n" % a for a in sorted(acts, key=lambda a: a[0]))


# Take the programs out of the volumes. The files' place in a volume is not
# written down in a way this uses; it finds the directory by its byte pattern
# and the start of the data by the first program's BASIC line.
def extract(src, out):
    os.makedirs(out, exist_ok=True)
    index = []
    for path in sorted(glob.glob(os.path.join(glob.escape(src), "*.tcrt"))):
        d = open(path, "rb").read()
        s = d.find(b"\xff\xff" + bytes(8), d.find(b"TapcrtFileSys")) + 2
        # 32-byte entries: name, type, offset / 256, length (3), load address;
        # the first one starts at $0801
        e = d.find(b"\x00\x01\x08" + bytes(8), s) + 11 - 32
        base = None
        while d[e] != 0xFF:
            ent = d[e:e + 32]
            off, size = struct.unpack("<H", ent[17:19])[0] * 256, int.from_bytes(ent[19:22], "little")
            if base is None:            # the files start with a BASIC line "30 SYS"
                base = next(b for b in range(4096) if d[b + off:b + off + 5] == b"\x0b\x08\x1e\x00\x9e")
            prg = ent[22:24] + d[base + off:base + off + size]
            name = "".join(chr(c).lower() if 32 <= c < 91 else chr(c & 0x5F) if chr(c & 0x5F).isalpha()
                           else "?" for c in ent[:16] if c)  # (names are in PETSCII)
            # the id is made from the contents, so a program has the same one
            # everywhere
            ident = hashlib.md5(prg).hexdigest()[:10]
            open(os.path.join(out, ident + ".prg"), "wb").write(prg)
            index.append({"id": ident, "name": name, "from": os.path.basename(path)})
            e += 32
    json.dump(index, open(os.path.join(out, "index.json"), "w"), indent=0)
    print("%d programs" % len(index))


# One job for each game: from a folder made by extract, or for a cartridge
# file.
def jobs_from(paths):
    for p in paths:
        if os.path.isdir(p):
            for g in json.load(open(os.path.join(p, "index.json"))):
                yield {"id": g["id"], "name": g["name"], "prg": os.path.join(p, g["id"] + ".prg")}
        else:
            yield {"id": "c" + hashlib.md5(os.path.basename(p).encode()).hexdigest()[:9],
                   "name": os.path.basename(p)[:-4], "crt": p}


class Run:
    """One run: hash per frame of picture, SID and RAM reads, which addresses
    ran, the screens."""
    def __init__(self, path, take=None):
        read = lambda ext: zlib.decompress(open(path + ext, "rb").read())
        self.hash = np.frombuffer(read(".hash"), "<u8")
        self.exec = np.frombuffer(read(".exec"), "u1")
        self.log = read(".log").decode()
        d, o, self.shots = read(".shots"), 0, []
        while o < len(d):
            _, frame, w, h = struct.unpack("<4I", d[o:o + 16])
            self.shots.append((frame, np.frombuffer(d, "u1", w * h, o + 16).reshape(h, w)))
            o += 16 + w * h


# Run one job on one ROM set and return its Run. Everything random or slow in
# VICE is switched off, so that two runs with the same ROMs are the same.
def emulate(job, which, out, skew=0):
    env = dict(os.environ, OL_OUT=out, OL_SCRIPT=out + ".in", OL_SKEW=str(skew))
    open(out + ".in", "w").write(script())
    args = []
    if "prg" in job:            # in step from the program's own start line on
        env.update(OL_PRG=job["prg"], OL_SYNC="080d", OL_RESYNC="450", OL_PRGFRAME="140")
    else:                       # from the cartridge's first instruction on
        env.update(OL_SYNC="cart")
        args = ["-cartcrt", job["crt"]]
    kernal, basic = ROMS[which]
    # stop it after 170 seconds, whatever it does
    subprocess.run(["timeout", "-k", "2", "170", VICE + "/src/x64sc",
                    "-directory", VICE + "/data", "-console", "-config", "/dev/null",
                    "-kernal", kernal, "-basic", basic, "-chargen", OURS + "/synth-chargen.bin",
                    "-warp", "+sound", "-seed", "1", "-drive8type", "0", "-jamaction", "1",
                    "-raminitrandomchance", "0"] + args,
                   env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    # Keep the results compressed (memory dumps are mostly zeros) and delete
    # the others.
    for f in glob.glob(glob.escape(out) + ".*"):
        if f.rsplit(".", 1)[1] in ("hash", "exec", "log", "shots", "ram"):
            data = zlib.compress(open(f, "rb").read(), 1)
            open(f, "wb").write(data)
        else:
            os.remove(f)
    return Run(out)


def compare(a, b):
    """same: share of frames with the same picture and sound registers;
    code: share of the program's addresses that ran in both runs; pix: share
    of equal pixels in each saved screen."""
    n = min(len(a.hash), len(b.hash))  # the frames both runs have
    differ = np.nonzero(a.hash[:n] != b.hash[:n])[0]  # the frames that look or sound different
    ea, eb = (a.exec & 1) > 0, (b.exec & 1) > 0  # bit 0: run outside ROM
    return {"first": int(differ[0]) if len(differ) else -1,
            "same": round(1 - len(differ) / max(n, 1), 4),
            "code": round(float((ea & eb).sum() / max(1, (ea | eb).sum())), 4),
            "pix": [round(float((x == y).mean()), 3) if x.shape == y.shape else 0.0
                    for (_, x), (_, y) in zip(a.shots, b.shots)]}

# The runs count as the same when nearly every frame is, or when the saved
# screens and the code that ran are.

def alike(c):
    return c["same"] >= .98 or (min(c["pix"] or [0]) >= .97 and c["code"] >= .98)


# Run and compare one job, unless its result is there already.
def one(job, out):
    result = os.path.join(out, job["id"] + ".json")
    if os.path.exists(result):
        return
    stock = os.path.join(out, "stock", job["id"])
    res = {"id": job["id"], "name": job["name"]}
    try:
        # the stock run is only made once
        a = Run(stock) if os.path.exists(stock + ".shots") else emulate(job, "stock", stock)
        c = res["ours"] = compare(a, emulate(job, "ours", os.path.join(out, job["id"])))
        # Any delay shifts what a game takes from a timer or the raster. So
        # run the stock ROMs again, started a little later, to see how much
        # that changes.
        if not alike(c):        # does a delay alone change the stock run as much?
            res["delay"] = []
            for skew in SKEWS:
                t = os.path.join(out, "%s.skew%d" % (job["id"], skew))
                res["delay"].append(compare(a, emulate(job, "stock", t, skew)))
                for f in glob.glob(glob.escape(t) + ".*"):
                    os.remove(f)
    except Exception as x:
        res["error"] = repr(x)
    json.dump(res, open(result, "w"))


# same; delay (differs no more than the delayed stock runs do); look (needs a
# person); or error.
def verdict(r):
    if "error" in r:
        return "error"
    c = r["ours"]
    if alike(c):
        return "same"
    pix = min(min(d["pix"] or [0]) for d in r["delay"])
    code = min(d["code"] for d in r["delay"])
    return "delay" if min(c["pix"] or [0]) >= pix - .05 and c["code"] >= code - .05 else "look"


# Count the verdicts and list the programs to look at, worst first.
def report(out):
    rs = [json.load(open(f)) for f in sorted(glob.glob(os.path.join(glob.escape(out), "*.json")))]
    count = {}
    for r in rs:
        count[verdict(r)] = count.get(verdict(r), 0) + 1
    print("%d runs: %d the same, %d that a delay changes as much, %d to look at, %d errors" % (
        len(rs), *(count.get(k, 0) for k in ("same", "delay", "look", "error"))))
    look = [r for r in rs if verdict(r) == "look"]
    for r in sorted(look, key=lambda r: r["ours"]["code"]):
        c = r["ours"]
        print("%s  code %.2f  screen %.2f  from frame %-4d  %s" % (
            r["id"], c["code"], min(c["pix"] or [0]), c["first"], r["name"]))
    for r in rs:
        if "error" in r:
            print(r["id"], r["error"], r["name"])


# The saved screens side by side, half size, stock above ours, with a white
# line between the programs.
def sheet(out, picture, ids):
    from PIL import Image
    colours = np.array([(0, 0, 0), (255, 255, 255), (136, 57, 50), (103, 182, 189), (139, 63, 150),
                        (85, 160, 73), (64, 49, 141), (191, 206, 114), (139, 84, 41), (87, 66, 0),
                        (184, 105, 98), (80, 80, 80), (120, 120, 120), (148, 224, 137),
                        (120, 105, 196), (159, 159, 159)], "u1")
    rows = []
    for i in ids:
        for path in (os.path.join(out, "stock", i), os.path.join(out, i)):
            rows.append(np.concatenate([colours[s[24:260] & 15][::2, ::2]
                                        for _, s in Run(path).shots[1:]], 1))
        rows.append(np.full((3, rows[-1].shape[1], 3), 255, "u1"))
    Image.fromarray(np.concatenate(rows, 0)).save(picture)


# The command line; see the top.
def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    p = sub.add_parser("extract")
    p.add_argument("src")
    p.add_argument("out")
    p = sub.add_parser("run")
    p.add_argument("-o", "--out", required=True)
    p.add_argument("-j", type=int, default=os.cpu_count())
    p.add_argument("--only", help="ids, separated by commas")
    p.add_argument("games", nargs="+")
    p = sub.add_parser("report")
    p.add_argument("out")
    p = sub.add_parser("sheet")
    p.add_argument("out")
    p.add_argument("picture")
    p.add_argument("ids", nargs="+")
    a = ap.parse_args()
    if a.cmd == "extract":
        extract(a.src, a.out)
    elif a.cmd == "run":
        os.makedirs(os.path.join(a.out, "stock"), exist_ok=True)
        jobs = [j for j in jobs_from(a.games) if not a.only or j["id"] in a.only.split(",")]
        with ThreadPoolExecutor(a.j) as pool:  # VICE does the work, so threads are enough
            list(pool.map(lambda j: one(j, a.out), jobs))
        report(a.out)
    elif a.cmd == "report":
        report(a.out)
    else:
        sheet(a.out, a.picture, a.ids)


if __name__ == "__main__":
    main()
