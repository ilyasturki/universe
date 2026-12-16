import hashlib
import os
import threading

from PySide6.QtCore import QRectF, Qt
from PySide6.QtGui import QColor, QFont, QFontMetricsF, QImage, QLinearGradient, QPainter, QPen

SLOTS = {
    "box_front": (600, 900),
    "square": (600, 600),
    "banner": (920, 430),
    "background": (1920, 1080),
    "logo": (960, 300),
    "wallpaper": (1920, 1080),
    "screenshot": (1280, 720),
}


def _palette(ident):
    h = hashlib.sha1(ident.encode()).digest()
    hue = h[0] * 360 // 256
    return QColor.fromHsl(hue, 120, 60), QColor.fromHsl((hue + 40) % 360, 140, 28)


def _paint(path, size, ident, title, kind):
    if os.path.exists(path):
        return
    w, h = size
    image = QImage(w, h, QImage.Format.Format_ARGB32_Premultiplied)
    image.fill(Qt.GlobalColor.transparent if kind == "logo" else Qt.GlobalColor.black)
    light, dark = _palette(ident)
    p = QPainter(image)
    p.setRenderHint(QPainter.RenderHint.Antialiasing)
    p.setRenderHint(QPainter.RenderHint.TextAntialiasing)
    if kind != "logo":
        grad = QLinearGradient(0, 0, w, h)
        grad.setColorAt(0.0, light)
        grad.setColorAt(1.0, dark)
        p.fillRect(0, 0, w, h, grad)
        p.setPen(QPen(QColor(255, 255, 255, 40), max(2, w // 120)))
        step = max(40, w // 12)
        for x in range(-h, w, step):
            p.drawLine(x, h, x + h, 0)
    if kind in ("box_front", "square", "banner", "logo"):
        font = QFont("Archivo", max(18, w // (14 if kind in ("logo", "banner") else 9)))
        font.setBold(True)
        margin = w // 12
        rect = QRectF(margin, margin, w - margin * 2, h - margin * 2)
        longest = max(title.split(), key=len, default="")
        align = Qt.AlignmentFlag.AlignLeft | Qt.AlignmentFlag.AlignBottom if kind == "logo" else Qt.AlignmentFlag.AlignCenter
        flags = int(align | Qt.TextFlag.TextWordWrap)

        def overflows():
            metrics = QFontMetricsF(font)
            return metrics.horizontalAdvance(longest) > rect.width() or metrics.boundingRect(rect, flags, title).height() > rect.height()

        while font.pointSize() > 12 and overflows():
            font.setPointSize(font.pointSize() - 1)
        p.setFont(font)
        p.setPen(QColor(255, 255, 255, 235))
        p.drawText(rect, flags, title)
    if kind == "screenshot":
        p.setBrush(QColor(0, 0, 0, 90))
        p.setPen(Qt.PenStyle.NoPen)
        x, y, cw, ch = SHOT_CAPTION
        caption = QRectF(w * x, h * y, w * cw, h * ch)
        p.drawRoundedRect(caption, 12, 12)
        font = QFont("Archivo", h // 20)
        p.setFont(font)
        p.setPen(QColor(255, 255, 255, 220))
        p.drawText(caption, int(Qt.AlignmentFlag.AlignCenter), title)
    p.end()
    part = f"{path}.{os.getpid()}.{threading.get_ident()}{os.path.splitext(path)[1]}"
    image.save(part)
    os.replace(part, path)


HERO = (1920, 620)
# Where a screenshot prints its title, as fractions of its size: inside the middle square a card crops it to, above the text a card lays at its foot.
SHOT_CAPTION = (0.25, 0.06, 0.5, 0.16)
KEYLESS = ("steam", "gamesdb", "gamesdb")
SGDB_CANDIDATES = 3


def paint_candidates(art_dir, ident, slot, title, sgdb_key):
    size = SLOTS.get(slot) or SLOTS["box_front"]
    providers = KEYLESS + (("sgdb",) * SGDB_CANDIDATES if sgdb_key else ())
    items = []
    for n, provider in enumerate(providers):
        # A background's first GamesDB candidate is key art, too tall for a hero, as the core sizes and ranks it.
        shape = (size if n == 1 else HERO) if slot == "background" else size
        path = os.path.join(art_dir, f"{ident}-{slot}-candidate{n}-{shape[0]}x{shape[1]}.png")
        _paint(path, shape, f"{ident}/{slot}/{n}", f"{title}\n№ {n + 1}", slot)
        score = (len(providers) - n) * 1000 if provider == "sgdb" else 0
        item = {"provider": provider, "id": n, "url": path, "thumb": path, "score": score, "slot": slot, "width": 0, "height": 0, "narrow": False}
        if slot == "background":
            item.update(width=shape[0], height=shape[1], narrow=shape[0] / shape[1] < 2.4)
        items.append(item)
    return sorted(items, key=lambda c: c["narrow"])


def paint_candidate(art_dir, ident, slot, url):
    size = SLOTS.get(slot) or SLOTS["box_front"]
    path = os.path.join(art_dir, f"{ident}-{slot}-{hashlib.sha1(url.encode()).hexdigest()[:8]}.png")
    _paint(path, size, url, url.rsplit("/", 1)[-1], slot)
    return path


def paint_library(games, art_dir):
    os.makedirs(art_dir, exist_ok=True)
    # The frame the fake's nest and an out-of-game shot hand back.
    _paint(os.path.join(art_dir, "screenshot.png"), SLOTS["screenshot"], "frame", "Universe", "screenshot")
    for game in games:
        ident, title = game["id"], game.get("title", game["id"])
        media = game.setdefault("media", {})
        if game.get("hidden"):
            continue
        for slot, size in SLOTS.items():
            if slot == "screenshot":
                shots = []
                for n in (1, 2):
                    path = os.path.join(art_dir, f"{ident}-screenshot{n}.png")
                    _paint(path, size, f"{ident}{n}", f"{title} — {n}", "screenshot")
                    shots.append(path)
                media["screenshots"] = shots
                continue
            path = os.path.join(art_dir, f"{ident}-{slot}.png")
            _paint(path, size, ident, title, slot)
            media[slot] = path


def paint_store(data, art_dir):
    os.makedirs(art_dir, exist_ok=True)
    for listing in ("source_library", "source_store"):
        for source, entries in (data.get(listing) or {}).items():
            for entry in entries:
                if entry.get("image"):
                    path = os.path.join(art_dir, f"store-{source}-{entry['id']}.png")
                    _paint(path, SLOTS["banner"], f"{source}/{entry['id']}", entry.get("title", entry["id"]), "banner")
                    entry["image"] = path
