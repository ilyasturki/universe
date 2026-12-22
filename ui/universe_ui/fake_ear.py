"""The core's `listen` scripted (docs/api.md, Listening): it hears `words` until stopped."""

import copy
import threading
import time

SIZE = 426025587


class FakeEar:
    def __init__(self):
        self.ready = False
        self.words = "Where do I find Sudowoodo?"
        # The microphone is pulled while it records.
        self.lost = False
        # The voice model's download is cut halfway.
        self.cut = False
        # The sentence naming what the system lacks.
        self.missing = ""
        self.inputs = [
            {"id": "alsa_input.usb-headset", "label": "USB Headset", "current": True},
            {"id": "alsa_input.pci-0000_00_1f.3.analog-stereo", "label": "Built-in Audio", "current": False},
        ]
        self.asked = []
        self._call = None
        self._lock = threading.Lock()

    def listen(self, on_event, input=""):
        stop, cancel = threading.Event(), threading.Event()
        with self._lock:
            if self._call:
                self._call[1].set()
                self._call[0].set()
            self._call = (stop, cancel)
        self.asked.append(input)
        try:
            last = self._hear(on_event, input, stop, cancel)
        finally:
            with self._lock:
                if self._call == (stop, cancel):
                    self._call = None
        on_event(last)
        return last

    def _hear(self, on_event, wanted, stop, cancel):
        def error(kind, message):
            return {"event": "error", "kind": kind, "message": message}

        if self.missing:
            return error("missing", self.missing)
        if not self.ready:
            return error("no_model", "the voice model is not downloaded yet")
        mic = next((i for i in self.inputs if (i["id"] == wanted if wanted else i["current"])), None)
        if mic is None:
            return error("no_microphone", f"the microphone {wanted} is not connected" if wanted else "no microphone")
        on_event({"event": "listening", "input": mic["label"]})
        for step in range(600):
            if stop.wait(0.05):
                break
            on_event({"event": "level", "level": (0.3, 0.7, 0.5)[step % 3]})
            if self.lost:
                return error("microphone_lost", f"{mic['label']} is gone")
        if cancel.is_set():
            return error("cancelled", "called off")
        if not self.words:
            return error("silence", "nothing was heard")
        on_event({"event": "transcribing"})
        return {"event": "done", "text": self.words}

    def stop(self):
        with self._lock:
            if self._call:
                self._call[0].set()
            return self._call is not None

    def cancel(self):
        with self._lock:
            if self._call:
                self._call[1].set()
                self._call[0].set()
            return self._call is not None

    def list_inputs(self, chosen):
        inputs = copy.deepcopy(self.inputs)
        if any(i["id"] == chosen for i in inputs):
            for i in inputs:
                i["current"] = i["id"] == chosen
        return inputs

    def readiness(self):
        return {"ready": self.ready and not self.missing, "size": 0 if self.ready else SIZE, "missing": self.missing}

    def install(self, progress=None):
        if self.missing:
            raise RuntimeError(self.missing)
        if self.ready:
            return
        for step in range(1, 5):
            if progress is not None:
                progress(SIZE * step // 4, SIZE, f"Downloading Voice model · {step * 25}%")
            time.sleep(0.05)
            if self.cut and step == 2:
                raise RuntimeError("the connection was closed")
        self.ready = True
