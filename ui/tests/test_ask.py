import os
import time
from itertools import pairwise

import pytest
from looks import LOOKS, Look, activate, arrived, invoke, items, read, settle
from PySide6.QtCore import QObject, QPoint, QPointF, QRectF, Qt
from PySide6.QtGui import QFontMetricsF, QTextDocumentFragment
from PySide6.QtTest import QTest
from uitest import pump, record, until

from universe_ui import ask, fake_ask, host
from universe_ui.api import KEYS
from universe_ui.gamepad import post_key
from universe_ui.screens.controller import FakeWatcher

in_each_look = pytest.mark.parametrize("played", LOOKS, indirect=True)
GAME = "mirrors-edge"


class Played:
    """A game running under the look's overlay, a pad with a button to spare, and the assistant and its ear on."""

    def __init__(self, api, fake, name, pad="dualsense-edge"):
        self.api, self.fake, self.name = api, fake, name
        self.pad = FakeWatcher(pad)
        api.screens.controller.start(self.pad)
        self.shown = Look(api, name, activate=False)
        self.window = host.create_overlay(self.shown.engine, self.shown.window.size())
        api.home.attachOverlay(self.window)
        api.keys.watch(self.window)
        self.window.show()
        settle(self.window)
        fake.core.enable_module("assistant", True)
        fake.core.ear.ready = True
        fake.launch(GAME, "")
        until(lambda: api.home.shown == "game")

    @property
    def ask(self):
        return self.api.ask

    @property
    def asked(self):
        return [question for question, _picture in self.fake.core.asking.asked]

    @property
    def card(self):
        return self.window.findChild(QObject, "ask")

    def say(self, words):
        self.fake.core.ear.words = words
        self.pad.ask(True)
        until(lambda: self.ask.phase == "listening" and self.ask.level > 0)
        pump(ask.TAP_MS + 50)
        self.pad.ask(False)

    def tap(self):
        self.pad.ask(True)
        self.pad.ask(False)

    def key(self, action, down=None):
        self.window.requestActivate()
        until(self.window.isActive)
        for pressed in (True, False) if down is None else (down,):
            post_key(KEYS[action][0], pressed, window=self.window)
        pump(20)

    def shows(self, name):
        """The items of that name drawn now, in the order of the screen."""
        found, waiting = [], [self.window.contentItem()]
        while waiting:
            item = waiting.pop(0)
            if item.isVisible() and item.opacity() > 0.01:
                found += [item] * (item.objectName() == name)
                waiting = item.childItems() + waiting
        return found

    def box(self, name):
        item = next(iter(self.shows(name)), None)
        return item.mapRectToScene(QRectF(0, 0, item.width(), item.height())) if item else QRectF()

    def words(self, name):
        """Every text drawn in it, its markup included."""
        waiting, found = self.shows(name), []
        while waiting:
            item = waiting.pop(0)
            if item.isVisible():
                text = item.property("text")
                found += [text] * (bool(text) and any(map(item.inherits, ("QQuickText", "QQuickTextEdit"))))
                waiting = item.childItems() + waiting
        return found

    def reaches(self, phase):
        until(lambda: self.ask.phase == phase, f"never {phase}: {self.ask.phase} {self.ask.error}")

    def shot(self, name):
        if where := os.environ.get("UNIVERSE_TEST_SHOTS"):
            pump(450)
            self.window.grabWindow().save(os.path.join(where, f"{self.name}-{name}.png"))


@pytest.fixture
def played(request, api, fake, monkeypatch):
    monkeypatch.setenv("GAMESCOPE_WAYLAND_DISPLAY", "gamescope-0")
    game = Played(api, fake, request.param)
    yield game
    api.home.stop()
    until(lambda: api.universe.currentSession is None)
    game.window.close()
    game.shown.close()


@in_each_look
def test_a_question_spoken_over_the_game_is_answered_in_the_bubble_and_leaves_by_itself(played, monkeypatch):
    until(lambda: played.fake.core.asking.located == [GAME], "its save is looked for as the game starts")
    phases = []
    played.ask.changed.connect(lambda: phases.append(played.ask.phase) if not phases or phases[-1] != played.ask.phase else None)
    played.pad.ask(True)
    until(lambda: played.ask.phase == "listening" and played.ask.level > 0)
    until(lambda: played.fake.core.asking.prepared)
    pressed = played.fake.core.asking.prepared
    played.shot("listening")
    pump(ask.TAP_MS)
    monkeypatch.setattr(ask, "LIFE_MIN_MS", 60)
    monkeypatch.setattr(ask, "BUBBLE_MAX_MS", 60)
    played.pad.ask(False)
    until(lambda: played.ask.mode == "" and "answered" in phases, "the bubble never left")
    assert phases == ["listening", "reading", "thinking", "answering", "answered", "idle"]
    question, picture = played.fake.core.asking.asked[0]
    assert question == played.fake.core.ear.words and picture == pressed, "asked with the picture taken at the press"
    assert played.api.home.shown == "game" and played.api.home.padCovered, "the game kept its pad"


@in_each_look
def test_a_short_answer_stays_in_the_bubble_and_a_long_one_grows_into_the_panel(played):
    played.say("Search the blue enemies")
    played.reaches("answered")
    assert played.ask.mode == "bubble" and [s["domain"] for s in played.ask.sources]
    played.shot("bubble")
    grown = []
    played.card.growChanged.connect(lambda: grown.append(played.card.property("grow")))
    played.ask.dismiss()
    played.say("Long way up")
    played.reaches("answered")
    assert played.ask.mode == "panel" and not played.ask.active, "grown by itself, it leaves the pad to the game"
    assert played.api.home.padCovered
    until(lambda: played.card.property("grow") == 1)
    assert grown == sorted(grown) and any(0 < g < 1 for g in grown), "one motion from the bubble"
    played.shot("grown")


@in_each_look
def test_asked_again_the_bubble_listens_in_place_then_grows_with_the_follow_up(played):
    played.say("Search the blue enemies")
    played.reaches("answered")
    played.fake.core.ear.words = "Long way to the red ones?"
    played.pad.ask(True)
    played.reaches("listening")
    pump(ask.TAP_MS)
    assert played.ask.mode == "bubble", "asked again, it listens where it is"
    played.shot("again")
    page, now = (played.window.findChild(QObject, name) for name in ("askPage", "askNow"))
    strayed = []
    played.window.frameSwapped.connect(lambda: played.ask.phase == "answering" and strayed.append(abs(now.property("y") - page.property("contentY"))))
    played.pad.ask(False)
    until(lambda: len(played.asked) == 2 and played.ask.phase == "answered")
    assert played.ask.mode == "panel" and played.ask.turns[0]["question"] == "Search the blue enemies", "a follow-up joins the first in the panel"
    until(lambda: played.card.property("grow") == 1 and abs(page.property("contentY") - now.property("y")) < 1, "the page opens on the new question")
    assert strayed and max(strayed) < 1, "the question held still as its answer came in"
    played.shot("again-answered")


@pytest.mark.slow
@in_each_look
def test_a_grown_panel_keeps_its_size_and_every_follow_up_comes_in_under_the_last_answer(played, monkeypatch):
    played.say("Long way up")
    played.reaches("answered")
    until(lambda: played.card.property("grow") == 1)
    page, now = (played.window.findChild(QObject, name) for name in ("askPage", "askNow"))
    pump(300)
    tall, at = played.box("askCard").height(), page.property("contentY")
    frames = []
    played.window.frameSwapped.connect(lambda: frames.append((time.monotonic(), played.ask.phase, played.box("askCard").height(), page.property("contentY"))))
    played.pad.ask(True)
    until(lambda: played.ask.phase == "listening" and played.ask.level > 0)
    pump(ask.TAP_MS + 250)
    assert played.shows("askEnds"), "it still ends on a whole row, over less room"
    played.shot("follow-up-listening")
    assert {round(y - at) for _t, phase, _h, y in frames if phase == "listening"} == {0}, "the last answer holds still while the player speaks"
    played.fake.core.ear.words = ""
    played.pad.ask(False)

    def seen_whole():
        until(lambda: 0 <= now.property("y") - page.property("contentY") <= page.property("height") - now.property("height") + 1, "what came in is seen whole")
        pump(300)

    played.reaches("error")
    assert played.ask.error == "silence"
    seen_whole()
    played.shot("follow-up-silence")
    moving = [(t, y) for t, phase, _h, y in frames if phase == "error" and at + 1 < y < page.property("contentY") - 1]
    assert len(moving) > 3 and moving[-1][0] - moving[0][0] > 0.3 and moving == sorted(moving, key=lambda m: m[1]), "one calm way there"

    played.say("offline")
    played.reaches("error")
    assert played.ask.error == "network"
    seen_whole()
    played.shot("follow-up-offline")

    monkeypatch.setattr(fake_ask, "PACE", 1.0)
    played.say("slow one")
    until(lambda: played.asked[-1] == "slow one")
    played.ask.cancel()
    assert played.ask.error == "stopped"
    seen_whole()

    monkeypatch.setattr(fake_ask, "PACE", 0.01)
    played.say("Short, and the monkeys?")
    played.reaches("answered")
    seen_whole()
    played.shot("follow-up-answered")
    assert {round(h) for _t, _p, h, _y in frames} == {round(tall)}, "one size, whatever comes of the question"


@pytest.mark.slow
@in_each_look
def test_a_panel_whose_answer_breaks_off_keeps_the_size_it_had_grown_to(played, monkeypatch):
    monkeypatch.setitem(fake_ask.SCRIPTS, "flowing", lambda: [(0.5, fake_ask.LONG)])
    monkeypatch.setattr(fake_ask, "PACE", 0.12)
    played.say("Flowing way up")
    until(lambda: played.card.property("grow") == 1 and len(played.ask.answer) > 300)
    tall = played.box("askCard").height()
    played.ask.cancel()
    assert played.ask.phase == "error"
    pump(250)
    assert played.box("askCard").height() >= tall
    played.ask.dismiss()
    until(lambda: not played.shows("askCard"))
    monkeypatch.setattr(fake_ask, "PACE", 0.01)
    played.say("Search the blue enemies")
    played.reaches("answered")
    until(lambda: 0 < played.box("askCard").height() < tall / 2, "closed, it starts over")


def overflowing(played):
    """What is drawn past the card's sides: each text's end beyond them, in pixels."""
    card, out = played.box("askCard"), []
    waiting = played.shows("askCard")
    while waiting:
        item = waiting.pop(0)
        if not item.isVisible() or item.opacity() < 0.05:
            continue
        waiting += item.childItems()
        if item.inherits("QQuickText") and item.property("text"):
            ends = item.mapToScene(QPointF(item.property("contentWidth"), 0)).x()
            if ends > card.right() + 1:
                out.append((item.property("text"), round(ends - card.right())))
    return out


@pytest.mark.slow
@in_each_look
def test_no_line_is_cut_by_the_side_of_a_bubble_that_widens(played):
    cut = []
    played.window.frameSwapped.connect(lambda: played.card.property("grow") == 0 and cut.extend(overflowing(played)))
    played.fake.core.ear.ready = False
    played.fake.core.enable_module("assistant", False)
    played.pad.ask(True)
    played.reaches("error")
    played.pad.ask(False)
    pump(ask.TAP_MS + 150)
    played.tap()
    until(lambda: played.ask.error == "no_model")
    pump(300)
    played.tap()
    played.reaches("ready")
    pump(300)
    played.say("offline")
    played.reaches("error")
    pump(300)
    assert not cut


@pytest.mark.slow
@in_each_look
def test_the_panel_is_read_followed_up_and_left_by_the_pad(played):
    played.say("Long way up")
    played.reaches("answered")
    played.tap()
    until(lambda: played.ask.phase == "answered" and played.ask.active)
    until(lambda: played.fake.core.asking.pictures == 2 and played.fake.core.asking.prepared is None, "a tap asks nothing: what it readied goes")
    assert not played.api.home.padCovered
    page = played.window.findChild(QObject, "askPage")
    until(lambda: page.property("contentHeight") > page.property("height") and played.card.property("grow") == 1)
    top = page.property("contentY")
    played.key("Down")
    until(lambda: page.property("contentY") > top, "Down reads on")
    played.shot("panel")
    turns = len(played.asked)
    played.fake.core.ear.words = "Short, and the monkeys?"
    played.key("Filters", True)
    until(lambda: played.ask.phase == "listening" and played.ask.level > 0)
    pump(ask.TAP_MS + 50)
    listening = played.window.findChild(QObject, "askListening")
    assert listening.isVisible(), "scrolled anywhere, the panel says it listens"
    played.shot("panel-listening")
    played.key("Filters", False)
    until(lambda: len(played.asked) == turns + 1 and played.ask.phase == "answered")
    assert played.asked[-1] == "Short, and the monkeys?" and played.ask.turns[0]["question"] == "Long way up"
    until(lambda: page.property("contentY") >= page.property("contentHeight") - page.property("height") - 1, "the page went on to the new question")
    played.shot("followed-up")
    drawn = len(read(played.card, "turns"))
    played.key("Cancel")
    until(lambda: played.ask.mode == "" and played.api.home.padCovered, "B gives the pad back to the game")
    assert len(read(played.card, "turns")) == drawn, "what leaves is not redrawn"


@in_each_look
def test_a_question_is_typed_on_either_keyboard(played):
    played.ask.openPanel()
    until(lambda: played.ask.active)
    played.shot("empty")
    played.key("Details")
    sheet = played.window.findChild(QObject, "askKeyboard")
    until(lambda: sheet.property("item") is not None and sheet.property("item").property("open"))
    pump(300)
    played.shot("keyboard")
    played.key("Cancel")
    until(lambda: not sheet.property("item").property("open"))
    assert played.ask.active, "B closed the keyboard alone"
    for letter in "short way":
        QTest.keyClick(played.window, letter)
    until(lambda: played.fake.core.asking.prepared, "readied while it is typed")
    typed = played.fake.core.asking.prepared
    played.shot("typed")
    QTest.keyClick(played.window, Qt.Key.Key_Return)
    until(lambda: played.fake.core.asking.asked == [("short way", typed)])
    played.reaches("answered")


@in_each_look
def test_a_question_under_way_is_called_off_and_kept(played, monkeypatch):
    monkeypatch.setattr(fake_ask, "PACE", 1.0)
    played.ask.openPanel()
    played.ask.askText("slow one")
    until(lambda: played.asked)
    played.shot("thinking")
    played.key("Details")
    played.reaches("error")
    assert (played.ask.error, played.ask.question, played.ask.offer) == ("stopped", "slow one", "retry")
    monkeypatch.setattr(fake_ask, "PACE", 0.01)
    played.key("Accept")
    played.reaches("answered")
    assert played.asked == ["slow one", "slow one"]


@in_each_look
def test_home_or_a_cancel_while_it_listens_sends_nothing(played):
    played.pad.ask(True)
    until(lambda: played.ask.phase == "listening" and played.ask.level > 0)
    pump(ask.TAP_MS + 50)
    played.api.home.openDock()
    until(lambda: played.api.home.open and played.ask.mode == "")
    played.pad.ask(False)
    played.api.home.closeDock()
    until(lambda: not played.api.home.open)
    played.ask.openPanel()
    until(lambda: played.ask.active)
    played.key("Filters", True)
    until(lambda: played.ask.phase == "listening" and played.ask.level > 0)
    played.ask.cancel()
    played.key("Filters", False)
    until(lambda: played.fake.core.asking.prepared is None)
    pump(200)
    assert played.asked == [] and (played.ask.mode, played.ask.phase) == ("panel", "idle")


@in_each_look
def test_asked_again_while_it_answers_what_was_said_stays_above(played, monkeypatch):
    monkeypatch.setitem(fake_ask.SCRIPTS, "flowing", lambda: [(0.5, fake_ask.LONG)])
    monkeypatch.setattr(fake_ask, "PACE", 0.2)
    played.say("Flowing way up")
    until(lambda: len(played.ask.answer) > 100)
    played.say("Short, and the monkeys?")
    monkeypatch.setattr(fake_ask, "PACE", 0.01)
    until(lambda: len(played.asked) == 2 and played.ask.phase == "answered")
    first = played.ask.turns[0]
    assert first["question"] == "Flowing way up" and fake_ask.LONG.startswith(first["answer"].removesuffix(" …")) and first["answer"].endswith(" …")
    played.shot("interrupted")


@pytest.mark.parametrize(
    ("script", "kind", "offer"),
    [("offline", "network", "retry"), ("signed_out",) * 2 + ("settings",), ("quota", "quota", "retry"), ("error", "failed", "retry")],
)
@in_each_look
def test_a_failure_says_what_happened_and_keeps_the_question(played, script, kind, offer):
    played.say(script)
    played.reaches("error")
    assert (played.ask.error, played.ask.offer, played.ask.question) == (kind, offer, script)
    assert played.ask.message and not any(word in played.ask.message for word in ("codex login", "could not be reached")), "never the program's own text"
    played.shot(f"error-{script}")
    if offer == "retry":
        picture = played.fake.core.asking.asked[0][1]
        played.ask.dismiss()
        played.tap()
        until(lambda: played.ask.active)
        assert (played.ask.question, played.ask.offer) == (script, "retry"), "left, it waits in the panel"
        played.key("Accept")
        until(lambda: len(played.asked) == 2)
        assert played.fake.core.asking.asked[1] == (script, picture) and picture
        played.reaches("error")
        played.ask.askText("short way")
        played.reaches("answered")
        assert all(t["answer"] for t in played.ask.turns), "what got no answer goes with the next question"


@pytest.mark.parametrize("why", ["no_microphone", "silence", "microphone_lost"])
@in_each_look
def test_an_ear_that_fails_says_so(played, why):
    ear = played.fake.core.ear
    ear.words = ""
    ear.lost = why == "microphone_lost"
    if why == "no_microphone":
        ear.inputs = []
    played.pad.ask(True)
    if why == "silence":
        until(lambda: played.ask.level > 0)
    pump(ask.TAP_MS + 50)
    played.pad.ask(False)
    played.reaches("error")
    assert played.ask.error == why and played.asked == []
    played.shot(f"error-{why}")


@in_each_look
def test_a_chosen_microphone_unplugged_is_not_said_to_be_no_microphone(played):
    said = []
    for inputs in ([], played.fake.core.ear.inputs):
        played.fake.core.ear.inputs = inputs
        played.fake.core.set_setting("voice.input", "alsa_input.gone")
        played.pad.ask(True)
        until(lambda: played.ask.error == "no_microphone")
        said.append(played.ask.message)
        played.pad.ask(False)
        played.ask.dismiss()
        pump(ask.TAP_MS + 150)
    assert said[0] != said[1]


@in_each_look
def test_what_the_system_lacks_is_named_and_nothing_is_offered_to_download(played):
    ear = played.fake.core.ear
    ear.ready, ear.missing = False, "To ask by voice, install libgomp1."
    played.fake.core.enable_module("assistant", False)
    played.pad.ask(True)
    played.reaches("error")
    played.pad.ask(False)
    pump(ask.TAP_MS)
    played.tap()
    until(lambda: played.ask.error == "missing")
    assert (played.ask.message, played.ask.offer, played.ask.installing) == (ear.missing, "type", False)
    played.ask.dismiss()
    pump(ask.TAP_MS + 150)
    played.pad.ask(True)
    until(lambda: played.ask.error == "missing", "a press says it again, the model there or not")
    played.pad.ask(False)
    assert played.ask.message == ear.missing and played.asked == []

    played.api.home.toLauncher()
    until(lambda: played.api.home.shown == "launcher")
    played.shown.open("pages/FormPage.qml", {"module": "assistant", "key": "voice.input"})
    form = played.api.screens.module
    until(lambda: any(r["detail"] == ear.missing for r in form.rows))
    assert not {"ask_voice", "ask_test"} & {r["key"] for r in form.rows}


@in_each_look
def test_a_pad_with_no_button_that_asks_answers_the_card_with_home(played):
    played.say("offline")
    played.reaches("error")
    played.pad.emit({**played.pad.device(), "ask": None})
    until(lambda: played.ask.key == "guide" and not played.ask.active)
    played.shot("error-home")
    played.api.home.guide(True)
    played.api.home.guide(False)
    until(lambda: played.asked == ["offline", "offline"], "HOME does what the card offers")
    assert not played.api.home.open


@in_each_look
def test_with_no_pad_a_failure_comes_back_in_the_panel_and_the_keyboard_or_a_click_goes_on(played):
    played.pad.emit({"event": "gone", "id": "event30"})
    played.ask.openPanel()
    until(lambda: played.ask.active)
    QTest.keyClick(played.window, "o")
    played.key("Cancel")
    played.ask.askText("offline")
    played.ask.back()
    until(lambda: played.ask.error == "network" and played.ask.active)
    played.shot("error-keyboard")
    played.key("Accept")
    until(lambda: len(played.asked) == 2)
    played.reaches("error")
    QTest.mouseMove(played.window, QPoint(200, 200))
    pump(300)
    settle(played.window)
    retry = next(h for h in played.shows("askHint") if h.property("act") == "Accept")
    at = retry.mapToScene(QPointF(retry.width() - 8, retry.height() / 2)).toPoint()
    QTest.mouseClick(played.window, Qt.MouseButton.LeftButton, pos=at)
    until(lambda: len(played.asked) == 3, "a click does as much")


@in_each_look
@pytest.mark.parametrize(("words", "shape"), [("Search the blue enemies", "bubble"), ("Long way up", "panel")], ids=["bubble", "panel"])
def test_the_volume_and_the_unlocks_leave_the_answer_in_sight(played, words, shape):
    home = played.api.home

    def drawn():
        return not any(played.box(name).isEmpty() for name in ("osdCard", "unlocks"))

    def clear():
        card = played.box("askCard")
        air = 24 * max(0.66, played.window.height() / 1080) - 1
        return not card.intersects(played.box("unlocks")) and not card.intersects(played.box("osdCard").adjusted(-air, -air, air, air))

    played.say(words)
    if shape == "bubble":
        played.reaches("answered")
    else:
        until(lambda: played.card.property("grow") == 1)
    played.api.screens.controller._on_event({"event": "volume", "percent": 60, "muted": False, "output": "Speakers"})
    home._unlocked({"name": "Sixty words a minute", "description": "Type fast", "icon": "", "rarityText": ""})
    until(lambda: home.osd and len(played.shows("askCard")) == 1)
    until(drawn)
    until(clear)
    assert drawn(), "the answer was clear of them while they showed, not once they had left"
    played.shot(f"notices-{shape}")
    assert clear()


@in_each_look
def test_an_answers_marks_are_drawn_never_shown(played):
    lone = []

    def look():
        drawn = played.words("ask")
        lone.extend(t for t, then in pairwise([*drawn, ""]) if t.strip(" .") == "1" and not then.startswith("Open"))

    played.ask.textChanged.connect(look)
    played.say("marks please")
    played.reaches("answered")
    until(lambda: played.card.property("grow") == 1)
    played.shot("marks")
    assert not lone, "a number waits for its words"
    drawn = played.words("askAnswer")
    assert "# console\ngive _item_ 3" in drawn, "code is left as written"
    assert any("the_old_book" in t for t in drawn)
    marks = ("```", "~~", "__", "`", "**", "&gt;")
    assert not [t for t in drawn if any(m in t for m in marks) or t.startswith((">", "|"))]
    page = played.window.findChild(QObject, "askPage")
    pump(300)
    assert played.shows("askEnds") and played.shows("askHint"), "past its end there is a way to the rest"
    ends = played.box("askEnds").top()
    assert not [r for r in played.shows("askRow") if (top := r.mapToScene(QPointF(0, 0)).y()) < ends - 1 < top + r.height() - 2], "it ends on a whole row"
    assert ends <= page.mapToScene(QPointF(0, page.property("height"))).y() + 1
    wide, narrow = played.shows("askTable")
    assert wide.property("told") and not narrow.property("told"), "past what fits, a list"
    for cell in played.shows("askCell"):
        metrics = QFontMetricsF(cell.property("font"))
        said = QTextDocumentFragment.fromHtml(cell.property("text")).toPlainText()
        assert max(metrics.horizontalAdvance(w) for w in said.split()) <= cell.width(), f"broken: {said}"
    played.tap()
    until(lambda: played.ask.active)
    for n in range(3):
        played.key("Down")
        played.shot(f"marks-{n}")


@in_each_look
def test_the_card_never_opens_ahead_of_its_words(played, monkeypatch):
    monkeypatch.setattr(fake_ask, "PACE", 0.12)
    played.fake.core.ear.words = "Search the blue enemies"
    seen, cut, pill, clear = [], [], [], []

    def look():
        card, short, doing = played.box("askCard"), played.shows("askShort"), played.box("askDoingWords")
        if played.ask.phase == "thinking" and not doing.isEmpty() and not card.contains(doing):
            cut.append((card, doing))
        if played.ask.phase in ("reading", "thinking"):
            wave = played.box("askWave")
            pill.append((card.width(), None if wave.isEmpty() else round(card.bottom() - wave.bottom())))
        if short:
            covered, words = played.box("askCover"), played.box("askShort")
            clear.append((covered.isEmpty(), (words.bottom() if covered.isEmpty() else covered.top()) - words.top()))
        seen.append((played.ask.phase, bool(short), card.width() if card else 0))

    played.window.frameSwapped.connect(look)
    played.say("Search the blue enemies")
    played.reaches("answered")
    waited = max(w for phase, words, w in seen if phase in ("thinking", "answering") and not words)
    assert waited < played.box("askCard").width() * 0.9, "wide for the answer only once it is there"
    assert not cut, "what is being done shows once the card holds it"
    widths, waves = zip(*pill, strict=True)
    assert list(widths) == sorted(widths) and None not in waves and max(waves) - min(waves) <= 1, "from listening to thinking, one line on one card"
    assert all(down >= max((read for whole, read in clear[:n] if whole), default=0) - 1 for n, (_whole, down) in enumerate(clear)), (
        "a line once read never dims"
    )


@pytest.mark.parametrize("lacks", ["", "no_provider"])
@in_each_look
def test_turned_on_the_player_can_ask_at_once_or_is_given_the_step_still_missing(played, lacks):
    played.fake.core.enable_module("assistant", False)
    played.fake.core.asking.lacks = lacks
    played.pad.ask(True)
    played.reaches("error")
    played.pad.ask(False)
    pump(ask.TAP_MS)
    played.tap()
    until(lambda: played.ask.phase != "error")
    played.shot("turning")
    if lacks:
        until(lambda: (played.ask.error, played.ask.offer) == (lacks, "choose"))
        return
    played.reaches("hint")
    assert played.ask.mode == "bubble" and played.api.home.padCovered, "the game goes on"
    played.shot("turned-on")
    played.say("short now")
    played.reaches("answered")


@in_each_look
def test_turned_on_from_the_keyboard_the_panel_takes_a_question(played):
    played.pad.emit({"event": "gone", "id": "event30"})
    played.fake.core.enable_module("assistant", False)
    played.fake.core.ear.ready = False
    played.ask.openPanel()
    until(lambda: played.ask.error == "off" and played.ask.active)
    QTest.keyClick(played.window, Qt.Key.Key_Return)
    until(lambda: played.ask.phase == "idle", "no voice model asked of a keyboard")
    assert played.ask.active and played.shows("askField")
    for letter in "short":
        QTest.keyClick(played.window, letter)
    QTest.keyClick(played.window, Qt.Key.Key_Return)
    played.reaches("answered")


@in_each_look
def test_the_voice_model_downloaded_from_the_panel_leaves_it_open(played, monkeypatch):
    monkeypatch.setattr(ask, "HINT_MS", 50)
    played.fake.core.ear.ready = False
    played.ask.openPanel()
    until(lambda: played.ask.active)
    played.key("Filters", True)
    played.reaches("error")
    played.key("Filters", False)
    assert played.ask.error == "no_model"
    played.shot("panel-no-model")
    played.fake.core.ear.cut = True
    played.key("Accept")
    until(lambda: played.ask.error == "no_download", "a download cut short says so")
    assert played.ask.offer == "redownload" and not played.ask.installing
    played.shot("panel-no-download")
    played.fake.core.ear.cut = False
    played.key("Accept")
    played.reaches("ready")
    played.shot("panel-ready")
    pump(200)
    assert played.ask.active and played.ask.phase == "ready", "it says it is there, and stays"
    played.fake.core.ear.words = "short now"
    played.key("Filters", True)
    until(lambda: played.ask.phase == "listening" and played.ask.level > 0)
    pump(ask.TAP_MS + 50)
    played.key("Filters", False)
    played.reaches("answered")


@in_each_look
def test_switched_off_one_press_turns_it_on_then_brings_the_voice_model(played):
    played.fake.core.enable_module("assistant", False)
    played.fake.core.ear.ready = False
    played.pad.ask(True)
    played.reaches("error")
    played.pad.ask(False)
    assert (played.ask.error, played.ask.offer) == ("off", "turn_on")
    pump(ask.TAP_MS)
    played.shot("off")
    played.tap()
    until(lambda: played.ask.error == "no_model")
    assert played.fake.askReady()["on"] and played.ask.offer == "download"
    played.fake.core.ear.cut = True
    played.tap()
    until(lambda: played.ask.installing)
    played.ask.dismiss()
    until(lambda: played.ask.error == "no_download" and played.ask.mode == "bubble", "left to download by itself, it still says it failed")
    played.fake.core.ear.cut = False
    played.shot("no-model")
    played.tap()
    until(lambda: played.ask.phase == "ready", "the voice model never came")
    played.say("short now")
    played.reaches("answered")


@in_each_look
def test_the_first_use_goes_by_touch_alone(played):
    played.fake.core.enable_module("assistant", False)
    played.fake.core.ear.ready = False
    touch = QTest.createTouchDevice()

    def finger(name, held=None):
        def drawn():
            return next((h for h in played.shows("askHint") if h.property("held") == (held is not None) and h.property("act") == name), None)

        def spot():
            hint = drawn()
            return hint and arrived(hint) and hint.mapToScene(QPointF(hint.width() - 8, hint.height() / 2))

        def still():
            before = spot()
            settle(played.window)
            pump(20)
            settle(played.window)
            return before and spot() == before and before

        at = until(still, "the hint never came to rest").toPoint()
        QTest.touchEvent(played.window, touch).press(0, at).commit()
        if held:
            held()
        QTest.touchEvent(played.window, touch).release(0, at).commit()

    played.ask.openPanel()
    until(lambda: played.ask.error == "off" and played.ask.active)
    finger("Accept")
    until(lambda: played.ask.error == "no_model")
    finger("Accept")
    played.reaches("ready")
    played.shot("touch-ready")
    played.fake.core.ear.words = "short now"

    def speak():
        until(lambda: played.ask.phase == "listening" and played.ask.level > 0)
        pump(ask.TAP_MS + 50)

    finger("", held=speak)
    played.reaches("answered")


@in_each_look
def test_a_model_without_images_says_so(played):
    played.say("blind")
    played.reaches("answered")
    assert played.ask.note
    played.shot("blind")


@in_each_look
def test_the_dock_offers_it_over_the_game(played):
    opened = record(played.api.home.changed)
    played.api.home.openDock()
    until(lambda: played.api.home.open and opened)
    panel = next(p for name in ("dock", "quickSettings", "controlCenter", "inGameXmb") if (p := played.window.findChild(QObject, name)))
    until(lambda: panel.property("open") is True)
    pump(300)
    # Steam offers it in the menu over the game, which only keys walk; PS3 in its cross.
    if panel.objectName() == "inGameXmb":
        invoke(panel, "goTo", "game")
        invoke(panel, "focusColumn")
        panel.setProperty("cursor", [e["key"] for e in read(panel, "entries")["game"]].index("ask"))
    elif played.name == "steam":
        for _ in range([r["id"] for r in read(panel, "entries")].index("ask")):
            played.key("Down")
    else:
        bar = panel.objectName() == "controlCenter"
        ids = [r["id"] for r in read(panel, {"dock": "buttons", "quickSettings": "rows", "controlCenter": "icons"}[panel.objectName()])]
        if bar:
            panel.setProperty("zone", "bar")
        panel.setProperty("icon" if bar else "index", ids.index("ask"))
    played.shot("menu")
    played.key("Accept")
    until(lambda: played.ask.active and not played.api.home.open)
    assert not played.api.home.padCovered and played.api.home.shown == "game"


@in_each_look
def test_a_signed_out_provider_opens_the_assistants_settings_in_the_launcher(played):
    played.say("signed_out")
    played.reaches("error")
    played.tap()
    until(lambda: played.api.home.shown == "launcher")
    page = until(lambda: played.shown.page("formPage"))
    assert read(page, "info")["id"] == "assistant"


@in_each_look
def test_the_settings_page_picks_the_button_and_tests_the_microphone(played):
    played.api.home.toLauncher()
    until(lambda: played.api.home.shown == "launcher")
    page = played.shown.open("pages/FormPage.qml", {"module": "assistant", "key": "ask_test"})
    form = played.api.screens.module
    until(lambda: form.reveal("voice.input", "") >= 0)

    def at(key):
        return next(i for i, r in enumerate(form.rows) if r["key"] == key)

    button = form.rows[at("ask_button")]
    assert button["choiceValues"][0] == "" and {"fn_left", "guide", "none"} <= set(button["choiceValues"])
    assert form.setValue(at("ask_button"), button["choices"][button["choiceValues"].index("guide")])
    assert played.fake.controllerState()["ask"] == {"dualsense-edge": "guide"}

    activate(page, form.rows, key="ask_test")
    until(lambda: form.level > 0)
    if where := os.environ.get("UNIVERSE_TEST_SHOTS"):
        pump(400)
        played.shown.window.grabWindow().save(os.path.join(where, f"{played.name}-settings.png"))
    activate(page, form.rows, key="ask_test")
    until(lambda: form.rows[at("ask_test")]["display"] == played.fake.core.ear.words)
    assert played.asked == [], "a test asks nobody"

    default = form.rows[at("system_prompt")]["value"]
    assert default.startswith(form.rows[at("system_prompt")]["display"].removesuffix(" …")), "its first words name it in the row"
    editor = played.shown.window
    activate(page, form.rows, key="system_prompt")
    pump(500)
    if where:
        editor.grabWindow().save(os.path.join(where, f"{played.name}-prompt.png"))
    tail = default[-24:]
    shown = [i for i in items(editor.contentItem()) if i.isVisible() and tail in str(i.property("text") or "") and i.property("lineCount")]
    assert any(i.property("lineCount") > 1 for i in shown), "a prompt past one line is wrapped"
    editor.requestActivate()
    until(editor.isActive)
    for action in ("Accept", "Filters" if played.name == "reprise" else "Menu"):
        post_key(KEYS[action][0], True, window=editor)
        post_key(KEYS[action][0], False, window=editor)
        pump(100)
    edited = until(lambda: (now := form.rows[at("system_prompt")]["value"]) != default and now)
    assert edited.startswith(default) and len(edited) == len(default) + 1, "the whole prompt goes on being written"

    assert form.setValue(at("system_prompt"), "Answer in rhymes.")
    activate(page, form.rows, key="ask_restore")
    until(lambda: "ask_restore" not in [r["key"] for r in form.rows])
    assert not form.rows[at("system_prompt")]["resettable"]


@in_each_look
def test_without_the_voice_model_the_settings_page_downloads_it(played):
    played.fake.core.ear.ready = False
    played.api.home.toLauncher("assistant")
    page = until(lambda: played.shown.page("formPage"))
    form = played.api.screens.module

    def voice():
        return next(r for r in form.rows if r["key"] == "ask_voice")

    before = voice()
    played.fake.core.ear.cut = True
    activate(page, form.rows, key="ask_voice")
    until(lambda: voice()["display"].endswith("%"))
    until(lambda: not voice()["display"].endswith("%"), "the download was cut")
    assert voice()["display"] != before["display"] and voice()["action"] != before["action"], "it says so and offers to try again"
    played.fake.core.ear.cut = False
    activate(page, form.rows, key="ask_voice")
    until(lambda: "ask_test" in [r["key"] for r in form.rows], "once there, the microphone can be tested")


def test_on_a_desktop_without_gamescope_the_answer_is_a_notification_whose_button_opens_the_panel(api, fake):
    api.screens.controller.start(pad := FakeWatcher("dualsense-edge"))
    fake.core.enable_module("assistant", True)
    fake.core.ear.ready = True
    fake.core.ear.words = "Long way up"
    fake.launch(GAME, "")
    until(lambda: api.home.shown == "game")
    notices = fake.core.notices
    pad.ask(True)
    until(lambda: notices and api.ask.level > 0)
    assert notices[0]["title"] and not notices[0]["actions"]
    pump(ask.TAP_MS + 50)
    pad.ask(False)
    until(lambda: api.ask.phase == "answered")
    assert notices[-1]["title"] == "Long way up" and 0 < len(notices[-1]["body"]) <= ask.BUBBLE_CHARS + 1
    assert fake.core.summons == 0, "nothing takes the game's focus by itself"
    fake.core.on_notice(notices[-1]["actions"][0][0])
    until(lambda: api.ask.active and api.home.shown == "launcher")
    assert notices[-1] is None, "the panel took over"
    api.ask.back()
    until(lambda: api.home.shown == "game")
    pad.ask(True)
    until(lambda: notices[-1] is not None)
    fake.core.on_notice("closed")
    until(lambda: api.ask.mode == "" and notices[-1] is None)
    api.home.stop()
    until(lambda: api.universe.currentSession is None)


@pytest.mark.parametrize(
    ("written", "shown"),
    [
        ("It freezes you. ([Wiki](https://a.b/c%27))", "It freezes you."),
        ("At the top. [Source](https://a.b) [Other](https://c.d)\n\nThen go down.", "At the top.\n\nThen go down."),
        ("At the top. [Sour", "At the top."),
        ("At the top ([Wiki](https://a", "At the top"),
        ("Read [the page](https://a.b) first (or not).", "Read [the page](https://a.b) first (or not)."),
        ("1. [One](https://a.b) thing", "1. [One](https://a.b) thing"),
    ],
)
def test_a_cited_page_is_drawn_among_the_sources_alone(written, shown):
    assert ask.uncited(written) == shown
