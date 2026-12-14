"""RetroAchievements' ROM hashes, as rcheevos computes them (src/hash/rc_hash.c, rc_hash_rom.c, rc_hash_disc.c)."""

import hashlib
import os
import re

MAX_BYTES = 64 * 1024 * 1024
SECTOR = 2048

RAW_SYNC = b"\x00" + b"\xff" * 10 + b"\x00"

# Game platforms of the runners that talk to RetroAchievements, with the console ids its hash lists are filed under.
CONSOLES = {
    "Nintendo 64": (2,),
    "Nintendo SNES": (3,),
    "Nintendo Game Boy": (4, 6),
    "Nintendo Game Boy Advance": (5,),
    "Sony PlayStation": (12,),
    "Nintendo GameCube": (16,),
    "Nintendo DS": (18,),
    "Sony PlayStation 2": (21,),
    "Sony PlayStation Portable": (41,),
}


class Unhashable(Exception):
    """The file is of a kind this module does not hash: the message says which, for the person."""


UNHASHED = {
    "Nintendo Wii": "Wii discs are encrypted: this module cannot hash them yet",
    "Sega Dreamcast": "Dreamcast discs are not hashed here yet",
}


def consoles_for(platform, path):
    ids = CONSOLES.get(platform)
    if ids is None:
        raise Unhashable(UNHASHED.get(platform) or f"RetroAchievements has no games for {platform or 'a game with no platform'} here")
    if platform == "Nintendo Game Boy" and os.path.splitext(path)[1].lower() == ".gbc":
        return (6, 4)
    return ids


def hash_rom(console, path):
    """The 32-hex MD5 RetroAchievements files `path` under for `console`; Unhashable when it cannot be told."""
    ext = os.path.splitext(path)[1].lower()
    if ext in (".zip", ".7z", ".rvz", ".wia", ".gcz", ".ciso", ".wbfs", ".chd", ".cso", ".zso"):
        raise Unhashable(f"{ext} is a compressed image: RetroAchievements hashes the plain file")
    if console == 2:
        return _n64(path)
    if console == 3:
        return _snes(path)
    if console == 18:
        return _nds(path)
    if console == 16:
        return _gamecube(path)
    if console in (12, 21, 41):
        return _playstation(console, path)
    return _whole_file(path)


def _md5_bytes(data):
    return hashlib.md5(data[:MAX_BYTES]).hexdigest()


def _open(path):
    try:
        return open(path, "rb")
    except OSError as e:
        raise Unhashable(f"{path}: {e.strerror or e}") from None


def _read(path, limit=MAX_BYTES):
    try:
        with open(path, "rb") as f:
            return f.read(limit)
    except OSError as e:
        raise Unhashable(f"{path}: {e.strerror or e}") from None


def _whole_file(path):
    return _md5_bytes(_read(path))


def _snes(path):
    data = _read(path)
    if len(data) - len(data) // 0x2000 * 0x2000 == 512:
        data = data[512:]
    return _md5_bytes(data)


def _swap(data, width):
    out = bytearray(data)
    if width == 2:
        out[0::2], out[1::2] = data[1::2], data[0::2]
    else:
        for i in range(4):
            out[i::4] = data[3 - i :: 4]
    return bytes(out)


def _n64(path):
    data = _read(path)
    first = data[:1]
    if first == b"\x37":
        data = _swap(data[: len(data) // 2 * 2], 2) + data[len(data) // 2 * 2 :]
    elif first == b"\x40":
        whole = len(data) // 4 * 4
        data = _swap(data[:whole], 4) + data[whole:]
    elif first not in (b"\x80", b"\xe8", b"\x22"):
        raise Unhashable("not a Nintendo 64 ROM")
    return _md5_bytes(data)


def _u32(buf, at):
    return int.from_bytes(buf[at : at + 4], "little")


def _nds(path):
    with _open(path) as f:
        header = f.read(512)
        if len(header) != 512:
            raise Unhashable("not a Nintendo DS ROM: the header is cut short")
        offset = 0
        if header[:4] == b"\x2e\x00\x00\xea" and header[0xB0:0xB4] == b"\x44\x46\x96\x00":
            offset = 512
            f.seek(offset)
            header = f.read(512)
        arm9_addr, arm9_size = _u32(header, 0x20), _u32(header, 0x2C)
        arm7_addr, arm7_size = _u32(header, 0x30), _u32(header, 0x3C)
        icon_addr = _u32(header, 0x68)
        if arm9_size + arm7_size > 16 * 1024 * 1024:
            raise Unhashable("not a Nintendo DS ROM: its code is larger than 16 MB")
        md5 = hashlib.md5(header[:0x160])
        for addr, size in ((arm9_addr, arm9_size), (arm7_addr, arm7_size)):
            f.seek(addr + offset)
            md5.update(f.read(size))
        f.seek(icon_addr + offset)
        icon = f.read(0xA00)
        md5.update(icon + b"\x00" * (0xA00 - len(icon)))
    return md5.hexdigest()


def _be32(buf, at):
    return int.from_bytes(buf[at : at + 4], "big")


def _gamecube(path):
    with _open(path) as f:
        f.seek(0x1C)
        if f.read(4) != b"\xc2\x33\x9f\x3d":
            raise Unhashable("not a GameCube disc image")
        base = 0x2440
        f.seek(base + 0x14)
        sizes = f.read(8)
        body, trailer = _be32(sizes, 0), _be32(sizes, 4)
        header_size = min(base + 0x20 + body + trailer, 1024 * 1024)
        f.seek(0)
        header = f.read(header_size)
        md5 = hashlib.md5(header)
        dol = _be32(header, 0x420)
        f.seek(dol)
        table = f.read(0xD8)
        for i in range(18):
            offset, size = _be32(table, i * 4), _be32(table, 0x90 + i * 4)
            if size:
                f.seek(offset)
                md5.update(f.read(size))
    return md5.hexdigest()


class Disc:
    """A CD or DVD image read as 2048-byte sectors: a plain .iso, or the first data track of a .cue's .bin."""

    def __init__(self, path):
        if path.lower().endswith(".cue"):
            path = _first_track(path)
        self.f = _open(path)
        head = self.f.read(16)
        self.stride, self.skip = SECTOR, 0
        if head[:12] == RAW_SYNC:
            self.stride, self.skip = 2352, 24 if head[15] == 2 else 16

    def close(self):
        self.f.close()

    def sector(self, n, size=SECTOR):
        self.f.seek(n * self.stride + self.skip)
        return self.f.read(size)

    def _directory(self, sector, length):
        data = b""
        while len(data) < length:
            chunk = self.sector(sector + len(data) // SECTOR)
            if not chunk:
                break
            data += chunk
        data = data[:length]
        at = 0
        while at + 34 <= len(data):
            n = data[at]
            if not n:
                at = (at // SECTOR + 1) * SECTOR
                continue
            record = data[at : at + n]
            at += n
            yield record[33 : 33 + record[32]].decode("latin-1"), int.from_bytes(record[2:5], "little"), _u32(record, 10), bool(record[25] & 2)

    def find(self, path):
        """`(sector, size)` of `path` (backslash-separated, any case, version suffix ignored), else None."""
        volume = self.sector(16, 256)
        if volume[:6] != b"\x01CD001":
            raise Unhashable("not an ISO 9660 disc image")
        sector, length = int.from_bytes(volume[158:161], "little"), _u32(volume, 166)
        parts = [p for p in path.split("\\") if p]
        for i, part in enumerate(parts):
            for name, lba, size, is_dir in self._directory(sector, length):
                if name.split(";")[0].lower() == part.lower() and is_dir == (i < len(parts) - 1):
                    sector, length = lba, size
                    break
            else:
                return None
        return sector, length

    def file(self, sector, size):
        data = b""
        size = min(size, MAX_BYTES)
        while len(data) < size:
            chunk = self.sector(sector + len(data) // SECTOR, min(SECTOR, size - len(data)))
            if not chunk:
                break
            data += chunk
        return data


def _first_track(cue):
    try:
        with open(cue, encoding="utf-8", errors="replace") as f:
            text = f.read()
    except OSError as e:
        raise Unhashable(f"{cue}: {e.strerror or e}") from None
    m = re.search(r'^\s*FILE\s+(?:"([^"]+)"|(\S+))\s+BINARY', text, re.MULTILINE | re.IGNORECASE)
    if not m:
        raise Unhashable("the cue sheet names no binary track")
    return os.path.join(os.path.dirname(cue), m.group(1) or m.group(2))


def _boot_name(disc, key, prefix):
    found = disc.find("SYSTEM.CNF")
    if not found:
        return None
    text = disc.file(*found)[:2047].decode("latin-1")
    m = re.search(rf"^\s*{key}\s*=\s*(?:{re.escape(prefix)})?\\*([^\s;]+)", text, re.MULTILINE)
    return m.group(1) if m else None


def _playstation(console, path):
    disc = Disc(path)
    try:
        if console == 41:
            sfo, boot = disc.find("PSP_GAME\\PARAM.SFO"), disc.find("PSP_GAME\\SYSDIR\\EBOOT.BIN")
            if not sfo or not boot:
                raise Unhashable("not a PSP game disc")
            return hashlib.md5(disc.file(*sfo) + disc.file(*boot)).hexdigest()
        name = _boot_name(disc, "BOOT2" if console == 21 else "BOOT", "cdrom0:" if console == 21 else "cdrom:")
        found = disc.find(name) if name else None
        if not found and console == 12:
            name, found = "PSX.EXE", disc.find("PSX.EXE")
        if not name or not found:
            raise Unhashable("no primary executable on the disc")
        sector, size = found
        if console == 12:
            head = disc.sector(sector, 32)
            if head[:7] == b"PS-X EXE":
                size = _u32(head, 28) + SECTOR
        return hashlib.md5(name.encode("latin-1") + disc.file(sector, size)).hexdigest()
    finally:
        disc.close()
