from PySide6.QtCore import QObject, QTimer, Signal

from .settings import _add, _row

BUTTON, MICROPHONE, TEST, VOICE, RESTORE = "ask_button", "voice.input", "ask_test", "ask_voice", "ask_restore"
PROMPT = "system_prompt"
TEST_MS = 5000
UNHEARD = {
    "silence": "Nothing was heard",
    "no_microphone": "No microphone found",
    "microphone_lost": "The microphone was unplugged",
    "no_model": "Download the voice model first",
}


class AssistantRows(QObject):
    """What the assistant's page adds to its settings: the button, the microphone and its test, the voice model, the default instructions."""

    changed = Signal()
    levelChanged = Signal()

    def __init__(self, client, controller, parent=None):
        super().__init__(parent)
        self._client = client
        self._controller = controller
        self._inputs = []
        self._hearing = False
        self._said = ""
        self._job = ""
        self._share = 0
        self._broke = False
        self.level = 0.0
        self._ends = QTimer(self, singleShot=True, interval=TEST_MS)
        self._ends.timeout.connect(client.stopListening)
        client.listenEvent.connect(self._on_listen)
        client.progress.connect(self._on_progress)
        client.jobFinished.connect(self._on_job)
        controller.currentChanged.connect(self.changed)
        controller.devicesChanged.connect(self.changed)

    def load(self):
        self._said, self._broke = "", False
        self._client.runAsync(self._client.listenInputs, self._on_inputs)

    def _on_inputs(self, inputs):
        self._inputs = list(inputs)
        self.changed.emit()

    def add(self, name, rows, groups):
        ready = self._client.listenReady()
        button = self._button_row(name)
        if button:
            _add(rows, groups, "Asking", button, caps=True)
        _add(rows, groups, "Asking", self._microphone_row(name), caps=True)
        if ready.get("missing"):
            _add(rows, groups, "Asking", self._missing_row(name, str(ready["missing"])), caps=True)
        elif ready.get("ready"):
            _add(rows, groups, "Asking", self._test_row(name), caps=True)
        else:
            _add(rows, groups, "Asking", self._voice_row(name, int(ready.get("size") or 0)), caps=True)
        prompt = next((i for i, r in enumerate(rows) if r["key"] == PROMPT and r.get("resettable")), None)
        card = next((g["rows"] for g in groups if prompt in g["rows"]), None)
        if prompt is not None and card is not None:
            row = _row(name, RESTORE, "Back to the default instructions", "action", "", module=rows[prompt]["module"])
            row.update(display="", action="Restore", icon="refresh", verb=True)
            card.insert(card.index(prompt) + 1, len(rows))
            rows.append(row)

    def _button_row(self, name):
        pad = self._controller.askButtons()
        if pad is None:
            return None
        labels = [f"Automatic · {pad['automatic']}" if pad["automatic"] else "Automatic", *[b["label"] for b in pad["buttons"]], "None"]
        values = ["", *[b["id"] for b in pad["buttons"]], "none"]
        value = labels[values.index(pad["chosen"])] if pad["chosen"] in values else labels[0]
        row = _row(name, BUTTON, "Button", "enum", value, labels, detail=f"On {pad['name']}: hold it over a game, speak, let go.")
        row.update(choiceValues=values, field=f"controller.ask.{pad['family']}")
        return row

    def _microphone_row(self, name):
        current = next((i for i in self._inputs if i.get("current")), None)
        chosen = str((self._client.config().get("voice") or {}).get("input") or "")
        labels, values = ["System default", *[i["label"] for i in self._inputs]], ["", *[i["id"] for i in self._inputs]]
        shown = labels[values.index(chosen)] if chosen in values else labels[0]
        row = _row(name, MICROPHONE, "Microphone", "enum", shown, labels, detail="Your voice is written out on this machine and never sent.")
        row.update(choiceValues=values, field=MICROPHONE)
        if not chosen and current:
            row["display"] = f"System default · {current['label']}"
        return row

    def _test_row(self, name):
        row = _row(name, TEST, "Test the microphone", "action", "", detail="Say something: what it heard is written here.")
        row.update(display="" if self._hearing else self._said, action="Stop" if self._hearing else "Test", icon="play", meter=self._hearing, verb=True)
        return row

    def _missing_row(self, name, sentence):
        row = _row(name, "", "Voice questions", "info", "", detail=sentence)
        row.update(display="Not available", wraps=True)
        return row

    def _voice_row(self, name, size):
        megabytes = f"{round(size / 1024 / 1024)} MB"
        row = _row(name, VOICE, "Voice model", "action", "", detail="Asking by voice needs it. It runs on this machine.")
        row.update(
            display=f"{self._share}%" if self._job else "It did not download" if self._broke else megabytes,
            action="Try again" if self._broke else "Download",
            icon="download",
            verb=True,
        )
        return row

    def press(self, row):
        key = row.get("key")
        if key == TEST:
            if self._hearing:
                self._client.stopListening()
            else:
                self._hearing, self.level = True, 0.0
                self._ends.start()
                self._client.listen("")
                self.changed.emit()
        elif key == VOICE:
            if not self._job:
                self._share, self._broke = 0, False
                self._job = self._client.listenInstall()
                self.changed.emit()
        elif key == RESTORE:
            if self._client.setField("module", row["module"], PROMPT, ""):
                self.changed.emit()
        else:
            return False
        return True

    def write(self, row, payload):
        if row.get("key") not in (BUTTON, MICROPHONE):
            return None
        ok = self._client.setConfig(row["field"], payload)
        if ok and row["key"] == BUTTON:
            self._controller.load()
        elif ok:
            self.load()
        return ok

    def leave(self):
        self._ends.stop()
        if self._hearing:
            self._hearing = False
            self._client.cancelListening()

    def _on_listen(self, event):
        if not self._hearing:
            return
        kind = event.get("event")
        if kind == "level":
            self.level = float(event.get("level") or 0.0)
            self.levelChanged.emit()
        elif kind in ("done", "error"):
            self._ends.stop()
            self._hearing = False
            why = str(event.get("kind"))
            self._said = str(event.get("text") or "").strip() if kind == "done" else UNHEARD.get(why, "The microphone did not record")
            if why == "missing":
                self._said = str(event.get("message") or "")
            elif why == "no_microphone" and self._inputs:
                self._said = "The chosen microphone is not connected"
            self.changed.emit()

    def _on_progress(self, job, done, total, _message):
        share = round(100 * done / total) if total else 0
        if job == self._job and share != self._share:
            self._share = share
            self.changed.emit()

    def _on_job(self, job, ok, _message):
        if job == self._job:
            self._job, self._broke = "", not ok
            self.changed.emit()
