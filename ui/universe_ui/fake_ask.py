import os
import threading
from datetime import datetime, timedelta

# 1.0 plays the delays measured on Codex and Claude; the tests play them faster.
PACE = 1.0
PIECE = 14
PIECE_S = 0.06
THINKING = (0.4, {"event": "status", "doing": "thinking", "detail": ""})
SHORT = "You are at **Senpou Temple, Mt. Kongo**, on the overlook facing its buildings. Go down and take the forest path to the first temple, then climb to Shugendo."
LONG = """You are at **Senpou Temple, Mt. Kongo**, on the overlook by its lower entrance. What is left up there is the **Mortal Blade**.

1. Take the forest path to the first temple, straight ahead, and leave it by the back.
2. Climb to the **Shugendo** idol. You rested there before: travel to it from any idol.
3. Cross the covered bridge. The **Armored Warrior** guards it, and no sword cuts through that armour: break the posture by an open edge, then kick.
4. Go on to the **Main Hall**, at the top, and ring the small bell on the altar.
5. Catch the four monkeys of the Halls of Illusion.

| Monkey | Colour | How to catch it |
|---|---|---|
| Sight | Green | Come from behind, from the roofs |
| Hearing | Purple | Hide in the noise of the waterfall |
| Speech | Orange | Wait for it to rest, then drop on it |
| None | White | It follows you: turn around and strike |

## Before you go

- Keep the **Loaded Axe** at hand: it breaks the wooden shields on the way.
- The monks hit hard and die fast: come from the side, one at a time.
- The lightning at the summit can be sent back while you are in the air.

The other way on is the **Guardian Ape**, still standing below the Bodhisattva Valley idol. Both roads are needed and their order is yours: if the ape stops you, this one is a good choice tonight."""
SEARCHED = (
    "Those are **Li'l Brrs**. Spin next to one to put its cold aura out, then run into it while it is down. Do not touch it before: it freezes you."
    " ([Super Mario Wiki](https://www.mariowiki.com/Li%27l_Brr))"
)
MARKS = """1. Open the gate.
> Speak to the ~~smith~~ __hunter__, _before_ the gate opens, says `the_old_book`.

```
# console
give _item_ 3
```

| Weapon | Damage | Weight | Strengthened | Where it is | Who sells it |
|---|---|---|---|---|---|
| Greatsword | 120 | 14 | Extraordinarily | Under the bridge | Nobody |
| Rapier | 60 | 3 | Reasonably | In the chapel | The merchant |

| Item | Price |
|---|---|
| Key | 20 |"""
BLIND = "I cannot see your screen with this model. From your journal, you were at the **Bodhisattva Valley** idol, about to face the Guardian Ape again."
PAGES = [
    {"title": "Li'l Brr - Super Mario Wiki", "url": "https://www.mariowiki.com/Li%27l_Brr"},
    {"title": "Freezy Flake Galaxy", "url": "https://mario.fandom.com/wiki/Freezy_Flake_Galaxy"},
]


def searching(query):
    return {"event": "status", "doing": "searching", "detail": query}


def failure(kind, message, retry_at=""):
    return {"event": "error", "kind": kind, "message": message, "retry_at": retry_at}


# (seconds before it, an event or a text to write), then `done` unless an error ended it.
SCRIPTS = {
    "short": lambda: [THINKING, (2.4, SHORT)],
    "long": lambda: [THINKING, (6.3, LONG)],
    "marks": lambda: [THINKING, (2.4, MARKS)],
    "slow": lambda: [THINKING, (18.0, SHORT)],
    "search": lambda: [
        THINKING,
        (2.9, searching("")),
        (1.2, searching("Freezy Flake Galaxy blue ice enemies")),
        (1.5, {"event": "status", "doing": "reading", "detail": PAGES[0]["url"]}),
        (1.9, SEARCHED),
        (0.0, {"event": "sources", "sources": PAGES}),
    ],
    "blind": lambda: [THINKING, (2.4, BLIND)],
    "error": lambda: [THINKING, (2.4, SHORT[:60]), (0.5, failure("failed", "the model stopped answering"))],
    "offline": lambda: [THINKING, (3.0, failure("network", "Codex could not be reached"))],
    "signed_out": lambda: [(0.6, failure("signed_out", "Codex is signed out: run `codex login` in a terminal"))],
    "off": lambda: [(0.0, failure("off", "no module that answers questions is on"))],
    "no_provider": lambda: [(0.1, failure("no_provider", "no provider: pick one in the assistant's settings"))],
    "setup": lambda: [(0.1, failure("setup", "no API key: set assistant.api_key"))],
    "timeout": lambda: [THINKING, (180.0, failure("timeout", "no answer within 180 s"))],
    "quota": lambda: [
        (0.9, failure("quota", "the limit of the Codex plan is reached", (datetime.now().astimezone() + timedelta(hours=2)).isoformat(timespec="seconds")))
    ],
}


NEVER_STARTED = ("off", "no_provider", "setup")


class FakeAsk:
    def __init__(self):
        self.asked = []
        # The picture of what `ask_prepare` started, `None` with nothing under way.
        self.prepared: str | None = None
        self.pictures = 0
        # What keeps every question from being answered, as `no_provider`.
        self.lacks = ""
        self.located = []
        self._called_off = 0
        self._session, self._turns = "", []
        self._lock = threading.Lock()
        self._running = None

    def cancel(self, number=0):
        with self._lock:
            self._called_off = max(self._called_off, number)
            running, self._running = self._running, None
        if running is None:
            return False
        running.set()
        return True

    def tried(self):
        return failure(self.lacks, "") if self.lacks else {"event": "done", "text": ""}

    def history(self, session):
        return [dict(t) for t in self._turns] if session and session == self._session else []

    def play(self, question, picture, session, on_event, number=0):
        self.cancel()
        if 0 < number <= self._called_off:
            event = failure("cancelled", "called off")
            on_event(event)
            return event
        called_off = threading.Event()
        with self._lock:
            self._running = called_off
        self.asked.append((question, picture))
        first = question.split()[0].strip(":").lower()
        script = self.lacks or (first if first in SCRIPTS else os.environ.get("UNIVERSE_FAKE_ASK", "short"))
        text, sources, last = "", [], {}

        def tell(event):
            nonlocal last
            last = event
            on_event(dict(event))

        sent = ["game", "play", "memory", "journal", "achievements"] + (["history"] if self.history(session) else [])
        sees = script != "blind"
        steps = [(piece[0], piece[1]) for piece in SCRIPTS[script]()]
        if script not in NEVER_STARTED:
            start = {"event": "start", "provider": "codex", "model": "gpt-6.1-terra", "sent": sent + ["picture"] * bool(picture and sees), "sees": sees}
            steps.insert(0, (0.3, start))
        for delay, step in steps:
            pieces = [step] if isinstance(step, dict) else [{"event": "delta", "text": step[i : i + PIECE]} for i in range(0, len(step), PIECE)]
            for n, event in enumerate(pieces):
                if called_off.wait((PIECE_S if n else delay) * PACE):
                    tell(failure("cancelled", "called off"))
                    return last
                text += event.get("text", "")
                sources = event.get("sources", sources)
                tell(event)
        with self._lock:
            if self._running is called_off:
                self._running = None
        if last["event"] != "error":
            if session:
                if session != self._session:
                    self._session, self._turns = session, []
                now = datetime.now().astimezone().isoformat(timespec="seconds")
                self._turns.append({"question": question, "answer": text, "sources": sources, "asked_at": now})
            tell({"event": "done", "text": text})
        return last
