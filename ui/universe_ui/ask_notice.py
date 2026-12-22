import re

from PySide6.QtCore import QObject

from .ask import BUBBLE_CHARS, needs_room

OPEN, ACT, CLOSED = "open", "act", "closed"
OFFER_LABELS = {"turn_on": "Turn on", "download": "Download", "settings": "Open Settings", "choose": "Choose one", "type": "Type instead", "retry": "Try again"}


def plain(text):
    text = re.sub(r"\[([^\]]+)\]\([^)\s]*\)?", r"\1", text)
    text = re.sub(r"(?m)^\s*#{1,6}\s+", "", text)
    text = re.sub(r"(?m)^\s*[-*+]\s+", "• ", text)
    return re.sub(r"\*\*|`", "", text).strip()


class AskNotice(QObject):
    """The bubble where the launcher cannot draw over the game: a desktop's own notification, whose button brings the panel up in the launcher."""

    def __init__(self, client, ask, home, parent=None):
        super().__init__(parent)
        self._client, self._ask, self._home = client, ask, home
        self._up = False
        self._shown = None
        for signal in (ask.changed, ask.textChanged, ask.installChanged, home.changed):
            signal.connect(self._draw)

    def _wanted(self):
        ask = self._ask
        if ask.overGame or not ask.mode or ask.active or self._home.shown != "game":
            return None
        phase, answer, actions = ask.phase, plain(ask.answer), []
        if phase == "error":
            title, body = ask.message, f"Downloading, {round(100 * ask.installShare)}%" if ask.installing else ask.note
            if ask.offer and not ask.installing:
                actions = [[ACT, OFFER_LABELS[ask.offer]]]
        elif phase in ("thinking", "answering", "answered"):
            title, body = ask.question, answer or f"{ask.status}…"
            if needs_room(ask.answer):
                body = answer[:BUBBLE_CHARS].rsplit(" ", 1)[0] + "…"
            if answer:
                actions = [[OPEN, "More"]]
        else:
            title = {"turning": "Turning on", "listening": "Listening", "reading": "Writing it down", "ready": "Ready", "hint": "Hold to ask"}.get(phase, "")
            body = {"listening": "Let go to ask.", "ready": "Hold the button and speak.", "hint": "Hold the button, speak, let go."}.get(phase, "")
        return {"title": title, "body": body, "actions": actions} if title else None

    def _draw(self):
        wanted = self._wanted()
        if wanted == self._shown:
            return
        self._shown = wanted
        self._client.setNotice(wanted)
        if wanted and not self._up:
            self._client.followNotice(self._picked)
        self._up = wanted is not None

    def _picked(self, action):
        if action == OPEN:
            self._ask.openPanel()
        elif action == ACT:
            self._ask.act()
        elif action == CLOSED and self._up:
            self._ask.dismiss()
