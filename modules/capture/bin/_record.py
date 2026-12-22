import contextlib
import os
import subprocess
import time

from _common import (
    active_outputs,
    cli_json,
    first_frame_at,
    flag_value,
    game_frozen,
    gsr_cli,
    log,
    now_rfc3339,
    part_path,
    probe_size,
    show_osd,
    timeline,
    wait_recorder,
    with_flag,
    without_flags,
)

# A monitor that just came up has no CRTC for a few seconds: gsr exits at once until it does.
RESTART_TRIES = 10
RESTART_WAIT_S = 2.0
RESTART_GRACE_S = 15.0
FIRST_FRAME_WAIT_S = 5.0
STOP_WAIT_S = 30
# A portal asked again for the new window may wait on the player.
PICK_WAIT_S = 60.0
# A desktop may end a closed window's stream before the watcher sees the window gone.
LEFT_GRACE_S = 5.0
WINDOW_WAIT_S = 60


def open_pause(state):
    return state["pauses"][-1] if state["pauses"] and state["pauses"][-1][1] is None else None


class Recorder:
    poll_s = 1.0

    def __init__(self, argv, session_id, data_dir, game_unit, drm_dir=None):
        self.argv = list(argv)
        self.session_id = session_id
        self.data_dir = data_dir
        self.game_unit = game_unit
        self.drm_dir = drm_dir
        self.output = flag_value(argv, "-o") or ""
        self.screen = flag_value(argv, "-w") or ""
        self.child: subprocess.Popen[bytes] | None = None
        self.started = 0.0
        self.tries = 0
        self.switched = False
        self.stopping = False
        self.sized_from = 0

    def spawn(self):
        self.child = subprocess.Popen(self.argv, stdin=subprocess.DEVNULL)
        self.started = time.monotonic()

    @property
    def proc(self) -> subprocess.Popen[bytes]:
        assert self.child is not None
        return self.child

    def alive(self):
        return self.proc.poll() is None

    def session_stopping(self):
        if self.stopping:
            return True
        with timeline(self.data_dir, self.session_id) as state:
            return state is None or bool(state.get("stopping"))

    def run(self):
        self.spawn()
        return self.watch_screen()

    def watch_screen(self):
        while True:
            time.sleep(self.poll_s)
            code = self.proc.poll()
            lost = self.screen not in active_outputs(self.drm_dir)
            if code is None and not lost:
                continue
            if self.session_stopping():
                code = self.proc.wait()
                if code:
                    log(f"gpu-screen-recorder exited {code} as the session stopped")
                return code
            if code is None:
                self.save()
                code = self.proc.returncode
            elif not lost:
                if self.retry_due():
                    self.discard_output()
                    self.tries += 1
                    log(f"gpu-screen-recorder exited {code} right after moving to {self.screen}, try {self.tries}/{RESTART_TRIES}")
                    time.sleep(RESTART_WAIT_S)
                    self.attempt()
                    continue
                log(f"gpu-screen-recorder exited {code} on {self.screen}")
                return code
            if not self.park():
                return code
            screen = self.wait_screen()
            if screen is None:
                return 0
            self.restart(screen)

    def follow(self, window):
        """A window recording through the portal, started again on the game's window each time the recorded one is left; where that
        would ask the player to pick it in the middle of the game, on the whole screen."""
        self.spawn()
        while True:
            left = self.until_left(window)
            if not left:
                return self.proc.wait()
            found = self.next_window()
            if not found:
                return self.proc.wait()
            window = found["id"]
            if self.alive():
                self.save()
            if not self.park():
                return self.proc.returncode
            if found.get("asks"):
                log("the game went on in another window, which this desktop would ask to pick again: recording the whole screen")
                screen = self.wait_screen(os.environ.get("SESSION_SCREEN"))
                if screen is None:
                    return 0
                # -s is a limit: a launcher window's size would shrink the screen to it.
                with timeline(self.data_dir, self.session_id) as state:
                    self.sized_from = len((state or {}).get("parts") or [])
                self.argv = without_flags(self.argv, "-restore-portal-session", "-portal-session-token-filepath")
                self.restart(screen)
                return self.watch_screen()
            log(f"recording the game's next window: {window}")
            self.attempt()

    def until_left(self, window):
        """True once `window` is left; False when the session stops, the recorder dies on its own or the window cannot be watched."""
        cmd = [os.environ.get("UNIVERSE_BIN") or "universe", "session-window", "--wait", "86400", "--left", window, "--json"]
        watch = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, text=True)
        died = None
        try:
            while watch.poll() is None:
                if self.session_stopping():
                    return False
                if not self.alive():
                    died = died or time.monotonic()
                    if time.monotonic() - died > LEFT_GRACE_S:
                        log(f"gpu-screen-recorder exited {self.proc.returncode}, its window still there")
                        return False
                time.sleep(self.poll_s)
            out = watch.communicate()[0]
            return watch.returncode == 0 and out.strip() == "true" and not self.session_stopping()
        finally:
            if watch.poll() is None:
                watch.kill()
                watch.wait()

    def next_window(self):
        """The game's window once it is up, the portal's choice moved to it; None once the session stops."""
        token = flag_value(self.argv, "-portal-session-token-filepath")
        while not self.session_stopping():
            found = cli_json(["session-window", "--wait", str(WINDOW_WAIT_S), "--restore", token], timeout=WINDOW_WAIT_S + 30)
            if found and found.get("id"):
                return found
            time.sleep(self.poll_s)
        return None

    def retry_due(self):
        return self.switched and self.tries < RESTART_TRIES and time.monotonic() - self.started < RESTART_GRACE_S and not os.path.exists(self.output + ".ts")

    def discard_output(self):
        for p in (self.output, self.output + ".ts"):
            with contextlib.suppress(OSError):
                os.remove(p)

    def save(self):
        try:
            r = gsr_cli(self.session_id, "stop", timeout=STOP_WAIT_S)
            if r.returncode != 0:
                log(f"gsr-cli stop: {(r.stderr or r.stdout).strip()}")
        except (OSError, subprocess.SubprocessError) as e:
            log(f"gsr-cli stop: {e}")
        try:
            self.proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.proc.terminate()
            self.proc.wait()

    def park(self):
        """The file so far becomes the next part; a pause opens until the next monitor's first frame."""
        with timeline(self.data_dir, self.session_id) as state:
            if state is None:
                log("no timeline, not following")
                return False
            if os.path.exists(self.output):
                parts = state.setdefault("parts", [])
                dest = part_path(self.output, len(parts) + 1)
                os.replace(self.output, dest)
                if os.path.exists(self.output + ".ts"):
                    os.replace(self.output + ".ts", dest + ".ts")
                parts.append(dest)
                log(f"{os.path.basename(dest)} saved")
            if not open_pause(state):
                state["pauses"].append([now_rfc3339(), None])
        return True

    def wait_screen(self, wanted=None):
        """The connector to record next: `wanted`, else the same one back, else the first being drawn on; None once the session stops."""
        wanted = wanted or self.screen
        while True:
            outs = active_outputs(self.drm_dir)
            if outs:
                return wanted if wanted in outs else outs[0]
            time.sleep(self.poll_s)
            if self.session_stopping():
                return None

    def restart(self, screen):
        windowed = self.screen == "portal"
        self.screen = screen
        self.argv = with_flag(self.argv, "-w", screen)
        size = self.first_part_size()
        if size:
            self.argv = with_flag(self.argv, "-s", f"{size[0]}x{size[1]}")
        self.switched = True
        self.tries = 0
        log(f"recording {screen}: {' '.join(self.argv)}")
        self.attempt(windowed)

    def attempt(self, windowed=False):
        """One run on the new monitor or window: the gap closes with its first frame, a frozen game pauses it right away."""
        self.spawn()
        wait_recorder(self.session_id, alive=self.alive)
        if not self.alive():
            return
        portal = self.screen == "portal"
        first = self.wait_first_frame(PICK_WAIT_S if portal else FIRST_FRAME_WAIT_S) or now_rfc3339()
        with timeline(self.data_dir, self.session_id) as state:
            if state is None:
                return
            if not portal:
                state["screen"] = self.screen
            if game_frozen(self.game_unit):
                # set_paused would skip a recorder the timeline already counts as paused; this one is new.
                gsr_cli(self.session_id, "set-paused", "true")
                state["paused"] = True
                if not open_pause(state):
                    state["pauses"].append([first, None])
            else:
                state["paused"] = False
                if pause := open_pause(state):
                    pause[1] = first
        if not portal:
            show_osd("Another window: recording the whole screen" if windowed else f"Recording {self.screen}")

    def first_part_size(self):
        with timeline(self.data_dir, self.session_id) as state:
            parts = (state or {}).get("parts") or []
        return probe_size(parts[self.sized_from]) if len(parts) > self.sized_from else None

    def wait_first_frame(self, timeout_s):
        deadline = time.monotonic() + timeout_s
        while time.monotonic() < deadline and self.alive() and not self.stopping:
            if at := first_frame_at(self.output):
                return at
            time.sleep(0.2)
        return None
