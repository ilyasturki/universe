# The NixOS test driver's script of nix/vm-desktop.nix: DESKTOP is the file of nix/desktops, `machine` the VM.
# ruff: noqa: F821  (the test driver defines `machine`, vm-desktop.nix `DESKTOP`)
# Each check is judged on the picture or the state it leaves; screenshots and verdicts.md land in the output folder.
import itertools
import json
import shlex
import time
import traceback
from contextlib import contextmanager

from PIL import Image, ImageChops

OUT = machine.out_dir
ENV = "/run/user/1000/desktop-vm.env"
GUEST = "/etc/desktop-vm"
MAGENTA, GREEN, CYAN = (255, 0, 255), (0, 255, 0), (0, 255, 255)
verdicts = []


def sh(cmd, timeout=60):
    """`cmd` as the player's desktop session would run it: its status and what it printed."""
    return machine.execute(f"su alice -c {shlex.quote('. ' + ENV + '; ' + cmd)} 2>&1", timeout=timeout)


def run(cmd, timeout=60):
    status, out = sh(cmd, timeout)
    if status:
        raise AssertionError(f"{cmd} ended in {status}: {out.strip()[-2000:]}")
    return out


def spawn(name, cmd):
    """`cmd` left running in the session, its output in /tmp/<name>.log."""
    run(f"setsid -f sh -c {shlex.quote(cmd)} </dev/null >/tmp/{name}.log 2>&1")


def shot(name):
    machine.screenshot(name)
    return Image.open(OUT / f"{name}.png").convert("RGB")


def share(image, colour, box=None):
    """How much of the picture, or of `box`, is `colour`."""
    image = image.crop(box) if box else image
    near = ImageChops.difference(image, Image.new("RGB", image.size, colour)).convert("L").point(lambda v: 255 if v < 8 else 0)
    return near.histogram()[255] / (image.width * image.height)


def changed(a, b, box=None):
    """How much of the picture differs between two screenshots."""
    a, b = (a.crop(box), b.crop(box)) if box else (a, b)
    diff = ImageChops.difference(a, b).convert("L").point(lambda v: 255 if v > 24 else 0)
    return diff.histogram()[255] / (a.width * a.height)


def pill_has_icon(image):
    """Dark ink left of the label in the first white pill of the screen's left half."""
    light = image.crop((0, 0, image.width // 2, image.height)).convert("L").point(lambda v: 255 if v > 220 else 0)
    wide = [y for y in range(light.height) if b"\xff" * 150 in light.crop((0, y, light.width, y + 1)).tobytes()]
    if not wide:
        return False
    bottom = next((a for a, b in itertools.pairwise(wide) if b - a > 50), wide[-1])
    left, _, right, _ = light.crop((0, wide[0], light.width, bottom)).getbbox()
    middle = (wide[0] + bottom) // 2
    icon = image.crop((left + (right - left) // 6, middle - 15, left + (right - left) * 2 // 7, middle + 15))
    return icon.convert("L").getextrema()[0] < 100


def until(what, predicate, timeout=30):
    deadline = time.monotonic() + timeout
    while True:
        value = predicate()
        if value:
            return value
        if time.monotonic() > deadline:
            raise AssertionError(f"not within {timeout} s: {what}")
        time.sleep(0.5)


def see(name, what, predicate, timeout=30):
    """The screenshot `name` once `predicate` holds of what is on screen; the last one stays for reading either way."""
    seen = []

    def look():
        seen[:] = [shot(name)]
        return predicate(seen[0])

    until(what, look, timeout)
    return seen[0]


def fail_unless(condition, why):
    if not condition:
        raise AssertionError(why)


def see_settled(name, what, predicate, timeout=30):
    """`see`, then again once the desktop's animations are over."""
    see(name, what, predicate, timeout)
    time.sleep(2)
    settled = shot(name)
    fail_unless(predicate(settled), f"{what}: no longer once settled")
    return settled


@contextmanager
def check(name):
    started = time.monotonic()
    try:
        yield
    except Exception as e:  # noqa: BLE001
        traceback.print_exc()
        verdicts.append({"check": name, "ok": False, "why": str(e)[-600:], "seconds": round(time.monotonic() - started, 1)})
        try:
            shot(f"fail-{name}")
        except Exception:  # noqa: BLE001
            traceback.print_exc()
    else:
        verdicts.append({"check": name, "ok": True, "why": "", "seconds": round(time.monotonic() - started, 1)})


class Hands:
    """tools/desktop-vm/input.py in the guest: a pad and a mouse."""

    def __init__(self):
        machine.succeed("mkfifo /tmp/hands && chmod 666 /tmp/hands")
        machine.succeed(
            f"setsid -f sh -c 'exec 3<>/tmp/hands; {GUEST}/python/bin/python3 {GUEST}/tools/desktop-vm/input.py <&3 >/tmp/hands.log 2>&1' </dev/null >/dev/null 2>&1"
        )
        self.sent = 0
        time.sleep(3)

    def __call__(self, line):
        self.sent += 1
        waited = f"echo {line} >/tmp/hands; until [ $(grep -c ^done /tmp/hands.log) -ge {self.sent} ]; do sleep 0.1; done"
        if machine.execute(f"timeout 10 sh -c {shlex.quote(waited)}")[0]:
            raise AssertionError(f"the pad helper is gone: {machine.execute('cat /tmp/hands.log')[1][-600:]}")
        time.sleep(0.4)


def session():
    """The running session's status, else None."""
    status, out = sh("universe status --json")
    return json.loads(out)["current"] if not status else None


def quit_game():
    sh("universe stop")
    until("the session ends", lambda: not session(), 30)


def play(ident, colour, full=True):
    spawn("play", f"universe play {ident}")
    until(f"{ident}'s session starts", session, 40)
    window = json.loads(run("universe session-window --wait 30 --json", 40))
    fail_unless(window, f"{ident}: no window found")
    if full:
        see(f"game-{ident}", f"{ident} fills the screen", lambda s: share(s, colour) > 0.95)
    return window


def add_stand_in(title, colour, extra="", env=""):
    script = f"#!/bin/sh\n{env}exec desktop-vm-standin --title {title} --colour {bytes(colour).hex()} --log /tmp/{title.lower()}.log {extra}\n"
    run(f"mkdir -p ~/stand-ins && printf %s {shlex.quote(script)} > ~/stand-ins/{title}.sh && chmod +x ~/stand-ins/{title}.sh")
    run(f"universe add ~/stand-ins/{title}.sh --runner linux --title {title}")
    return title.lower()


def covers_desktop(picture):
    return changed(picture, desktop_picture) > 0.7


machine.wait_until_succeeds(f"test -e {ENV}", timeout=400)
time.sleep(20)
desktop_picture = shot("desktop")
hands = Hands()

with check("ui-starts-full-screen"):
    spawn("ui", "universe-ui --no-boot")
    see("first-run", "the UI covers the screen", covers_desktop, 90)

time.sleep(3)
first = shot("first-run")

with check("ui-takes-keys"):
    for key in ["ret", "down"]:
        machine.send_key(key)
        time.sleep(2)
    fail_unless(changed(first, shot("first-run-keys")) > 0.01, "Return and Down changed nothing on screen")

with check("first-run"):
    onboarded = "test -e ~/.local/state/universe/onboarded"
    for step in range(5):
        hands("tap west")
        time.sleep(2)
        shot(f"first-run-{step}")
        if not sh(onboarded)[0]:
            break
    run(onboarded)
    # The setup of the new pad's buttons is offered next: not now.
    hands("tap east")
    time.sleep(2)
    home = shot("first-run-home")
    fail_unless(pill_has_icon(home), "the Add a store button draws no icon")

sh("pkill -f universe-ui; universe config set launch.gamescope false")
time.sleep(3)

with check("games-added"):
    quest = add_stand_in("Quest", MAGENTA, env="export SDL_VIDEO_DRIVER=wayland\n")
    legacy = add_stand_in("Legacy", GREEN, env="export SDL_VIDEO_DRIVER=x11\n")
    window = add_stand_in("Window", CYAN, extra="--size 640x360")
    if DESKTOP == "niri":
        asking = add_stand_in("Asking", GREEN, extra="--ask before-map", env="export SDL_VIDEO_DRIVER=x11\n")

with check("doctor"):
    report = json.loads(sh("universe doctor --json", 120)[1])
    lines = {c["check"]: c for c in report}
    fail_unless(lines["desktop"]["ok"] and "(detected)" in lines["desktop"]["detail"], f"desktop: {lines['desktop']}")
    for ident, line in lines.items():
        if ident.startswith("desktop-") or ident in ("desktop", "screen") or (ident == "cursor" and DESKTOP != "cinnamon"):
            fail_unless(line["ok"], f"{ident}: {line['detail']}")
    offered = not sh("busctl --user list | grep -E '^org\\.freedesktop\\.(ScreenSaver|PowerManagement) '")[0]
    fail_unless(lines["keep-awake"]["ok"] == offered, f"keep-awake says {lines['keep-awake']['ok']}, the bus offers it: {offered}")
    fail_unless(not lines["gamescope"]["ok"] or "off" in lines["gamescope"]["detail"], f"gamescope is not installed: {lines['gamescope']}")

with check("keyboard-layout"):
    said = run(f"{GUEST}/python/bin/python3 -c 'import json, universe_core; print(json.dumps(universe_core.Core().keyboard_layout()))'")
    layout = json.loads(said.strip().splitlines()[-1])
    fail_unless(layout["layout"] == "fr", f"the desktop is set to fr, read {layout}")

for name, ident, colour, driver in [("native", "quest", MAGENTA, "wayland"), ("x11", "legacy", GREEN, "x11")]:
    with check(f"window-found-{name}"):
        # xwayland-satellite maps an X11 window that asked for full screen as a tile.
        found = play(ident, colour, full=(DESKTOP, name) != ("niri", "x11"))
        fail_unless(found["title"] == ident.title(), f"found {found}")
        log = run(f"cat /tmp/{ident}.log")
        fail_unless(f"driver {driver}" in log, log)
    quit_game()

if DESKTOP == "niri":
    with check("x11-full-screen-request-made-good"):
        found = play(asking, GREEN)
        run(f"niri msg action fullscreen-window --id {found['id']}")
        time.sleep(5)
        fail_unless(share(shot("asking-left"), GREEN) < 0.95, "the window the player took out of full screen was put back")
    quit_game()

with check("screen-shot-and-window-shot"):
    play("window", CYAN, full=False)
    time.sleep(3)
    whole = shot("window-game")
    fail_unless(share(whole, CYAN) > 0.05, "the windowed game is not on screen")
    run("universe desktop-shot /tmp/screen.png && universe desktop-shot /tmp/window.png --window")
    for name in ("screen", "window"):
        machine.copy_from_vm(f"/tmp/{name}.png", "")
    screen, only = (Image.open(OUT / f"{n}.png").convert("RGB") for n in ("screen", "window"))
    fail_unless(screen.size == (1920, 1080) and changed(screen, whole) < 0.02, f"the screen's shot is not the screen: {screen.size}")
    if DESKTOP == "niri":
        # niri gives no window's place on the output: the window's shot is the screen's.
        fail_unless(only.size == screen.size and changed(only, screen) < 0.02, f"the window's shot is not the screen: {only.size}")
    else:
        fail_unless(share(only, CYAN) > 0.95, f"the window's shot is {only.size}, {share(only, CYAN):.0%} the game's colour")
quit_game()

if DESKTOP != "cinnamon":
    with check("pointer-hidden-and-back"):
        play("quest", MAGENTA)
        hands("move 40 40")
        see("pointer-moved", "the pointer shows once moved", lambda s: share(s, MAGENTA) < 0.99999, 4)
        time.sleep(8)
        see("pointer-hidden", "the pointer hides at rest", lambda s: share(s, MAGENTA) == 1.0, 5)
        hands("move 40 40")
        see("pointer-back", "the pointer comes back", lambda s: share(s, MAGENTA) < 0.99999, 4)
        quit_game()
        hands("move 40 40")
        time.sleep(8)
        hands("move 3 3")
        time.sleep(1)
        moved = shot("pointer-after")
        time.sleep(8)
        fail_unless(changed(moved, shot("pointer-after-rest"), (0, 0, 1920, 1000)) < 0.001, "the pointer still hides once the game ended")

with check("idle-inhibit-held"):
    play("quest", MAGENTA)
    held = "systemd-inhibit --list --no-pager --no-legend | grep -q Universe"
    until("logind's idle lock is held", lambda: not sh(held)[0], 10)
    if DESKTOP == "kde":
        # PowerDevil counts an inhibitor only once it has stood a few seconds.
        asked = "busctl --user call org.freedesktop.PowerManagement /org/freedesktop/PowerManagement/Inhibit org.freedesktop.PowerManagement.Inhibit HasInhibit"
        until("the power manager holds an inhibitor", lambda: "true" in run(asked), 20)
    quit_game()
    until("the lock is released", lambda: sh(held)[0], 10)
quit_game()

if DESKTOP == "hyprland":
    with check("window-shot-scaled-with-two-outputs"):
        monitor = 'hyprctl eval \'hl.monitor({ output = "", mode = "preferred", position = "auto", scale = %s })\''
        run("hyprctl output create headless && " + monitor % 1.25)
        time.sleep(3)
        play("window", CYAN, full=False)
        time.sleep(3)
        shot("scaled-window-game")
        run("universe desktop-shot /tmp/scaled.png --window")
        machine.copy_from_vm("/tmp/scaled.png", "")
        only = Image.open(OUT / "scaled.png").convert("RGB")
        fail_unless(share(only, CYAN) > 0.95 and only.width >= 640, f"the window's shot is {only.size}, {share(only, CYAN):.0%} the game's colour")
    quit_game()
    sh(monitor % 1 + "; hyprctl -j monitors | grep -o 'HEADLESS-[0-9]*' | xargs -n1 hyprctl output remove")

if DESKTOP == "kde":
    with check("window-found-after-kwin-restart"):
        run("busctl --user call org.kde.KWin /KWin org.kde.KWin replace")
        time.sleep(15)
        play("quest", MAGENTA)
    quit_game()

if DESKTOP == "niri":
    with check("pointer-back-after-a-crash"):
        config = "~/.config/niri/config.kdl"
        users = run(f"cat {config}")
        play("quest", MAGENTA)
        # Universe dies under the game: its unit's ExecStopPost is all that is left to put things back.
        sh("pkill -KILL -f 'universe play'")
        sh("pkill -KILL -f desktop-vm-standin")
        until("the pointer's file is removed", lambda: sh("test ! -e $XDG_RUNTIME_DIR/universe/niri-cursor.kdl")[0] == 0, 30)
        time.sleep(3)
        hands("move 40 40")
        time.sleep(1)
        moved = shot("pointer-after-crash")
        time.sleep(8)
        fail_unless(changed(moved, shot("pointer-after-crash-rest"), (0, 0, 1920, 1000)) < 0.001, "the pointer still hides")
        fail_unless(run(f"cat {config}") == users, "the user's config was written")
    quit_game()

if DESKTOP == "cinnamon":
    # Muffin misses the full screen of one launch in three: six in a row meet it.
    with check("panel-under-a-relaunched-game"):
        for _ in range(6):
            play("quest", MAGENTA)
            see("relaunched", "nothing is over the game", lambda s: share(s, MAGENTA) > 0.999, 10)
            quit_game()
    quit_game()

with check("volume-drawn"):
    play("quest", MAGENTA)
    time.sleep(2)
    before = run("wpctl get-volume @DEFAULT_AUDIO_SINK@")
    hands("tap paddle_p4")
    low = see("volume-down", "the level is drawn over the game", lambda s: share(s, MAGENTA) < 0.997, 8)
    fail_unless(run("wpctl get-volume @DEFAULT_AUDIO_SINK@") != before, "the volume did not move")
    for _ in range(12):
        hands("tap paddle_p4")
    # Looked at straight away: the level leaves the screen 1.5 s after the last press.
    lower = see("volume-lower", "the lower level is drawn over the game", lambda s: share(s, MAGENTA) < 0.997, 8)
    fail_unless(changed(low, lower) > 0.0001, "two levels draw the same picture")
    run("wpctl set-volume @DEFAULT_AUDIO_SINK@ 1.0")
quit_game()

if DESKTOP == "cosmic":
    # Over a full-screen window COSMIC draws no notification unless its own settings say so.
    with check("message-arrives"):
        time.sleep(3)
        before = shot("message-none")
        run("universe osd camera-photo 'TEST message'")
        see("message", "the message is drawn", lambda s: changed(before, s) > 0.004, 8)

    with check("message-over-game-once-cosmic-allows"):
        setting = "~/.config/cosmic/com.system76.CosmicNotifications/v1/show_over_fullscreen"
        play("quest", MAGENTA)
        run(f"mkdir -p $(dirname {setting}) && echo All >{setting}")
        time.sleep(2)
        run("universe osd camera-photo 'TEST message'")
        see("message-over-game", "the message is drawn over the game", lambda s: share(s, MAGENTA) < 0.997, 8)
        run(f"rm {setting}")
    quit_game()

with check("pad-screenshot"):
    run("universe module enable screenshot")
    play("quest", MAGENTA)
    time.sleep(2)
    run("touch /tmp/before-shot")
    hands("tap paddle_p3")

    def landed():
        return sh("find ~/.local/share/universe ~/Pictures -name '*.png' -newer /tmp/before-shot 2>/dev/null")[1].strip()

    path = until("a screenshot lands", landed, 30)
    time.sleep(1)
    machine.copy_from_vm(path.splitlines()[0], "")
    taken = Image.open(OUT / path.splitlines()[0].rsplit("/", 1)[1]).convert("RGB")
    fail_unless(share(taken, MAGENTA) > 0.95, f"{share(taken, MAGENTA):.0%} the game's colour")
quit_game()

if DESKTOP != "cinnamon":
    with check("window-recording-portal"):
        # gpu-screen-recorder refuses llvmpipe, so recording itself needs a real GPU: here, what window capture asks of the portal.
        def portal(name):
            screencast = "org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop org.freedesktop.portal.ScreenCast"
            return int(run(f"busctl --user get-property {screencast} {name}").split()[1])

        assert portal("AvailableSourceTypes") & 2, "the portal offers no window source"
        assert portal("version") >= 4, "the portal restores no session: it would ask at every launch"

if DESKTOP == "cosmic":
    with check("window-recording-choice-kept"):
        cast = f"{GUEST}/python/bin/python3 {GUEST}/tools/desktop-vm/screencast.py /tmp/token"
        play("quest", MAGENTA)
        spawn("cast", cast)
        see_settled("portal-picker", "the portal asks which window", lambda s: share(s, MAGENTA) < 0.99, 20)
        # COSMIC's dialog opens on its Output tab: the Window tab, then the game's picture.
        hands("click 1002 409")
        time.sleep(1)
        shot("portal-windows")
        hands("click 960 563")
        time.sleep(1)
        shot("portal-picked")
        machine.send_key("ret")
        until("the window is shared", lambda: not sh("test -s /tmp/token")[0], 20)
        quit_game()
        play("quest", MAGENTA)
        run("universe session-window --restore /tmp/token")
        # Ends on its own only when the portal asks nothing.
        run(cast, 20)
        shot("portal-restored")
    quit_game()

    with check("window-recording-past-a-launcher"):
        launcher = "desktop-vm-standin --title TEST-Setup --colour 00ff00 --size 400x300 & pid=$!\nsleep 8\nkill $pid\n"
        game = add_stand_in("TEST-Real", MAGENTA, env=f"export SDL_VIDEO_DRIVER=wayland\n{launcher}")
        spawn("play", f"universe play {game}")
        until("its session starts", session, 40)
        first = json.loads(run("universe session-window --wait 30 --json", 40))
        fail_unless(first["title"] == "TEST-Setup", f"the launcher comes first: {first}")
        picked = json.loads(run("universe session-window --wait 60 --restore /tmp/token --json", 70))
        fail_unless(picked and picked["title"] == "TEST-Real" and picked["fullscreen"], f"the recording takes the game: {picked}")
        left = run(f"universe session-window --wait 30 --left {first['id']} --json").strip()
        fail_unless(left == "true", f"the launcher's window closed: {left}")
        # Asks nothing only if the choice moved to the game's window.
        run(cast, 20)
        see("portal-past-launcher", "the game, no dialog", lambda s: share(s, MAGENTA) > 0.95)
    quit_game()

with check("home-launcher-and-game"):
    spawn("ui", "universe-ui --no-boot")
    see_settled("home", "the UI covers the screen", covers_desktop, 90)
    play("quest", MAGENTA)
    time.sleep(3)
    hands("tap guide")
    see_settled("home-to-launcher", "HOME raises the launcher", lambda s: share(s, MAGENTA) < 0.01 and covers_desktop(s), 10)
    hands("tap guide")
    see_settled("home-to-game", "HOME raises the game again, full screen", lambda s: share(s, MAGENTA) > 0.999, 10)
quit_game()
sh("pkill -f universe-ui")

with check("universe-desktop-opens"):
    time.sleep(3)
    before = shot("before-universe-desktop")
    spawn("universe-desktop", "universe-desktop")
    see("universe-desktop", "Universe Desktop draws its window", lambda s: changed(before, s) > 0.2, 90)
    time.sleep(5)
    shot("universe-desktop")
    themed = sh(
        'for d in $(tr "\\0" "\\n" < /proc/$(pgrep -o -x universe-deskto)/environ | grep ^XDG_DATA_DIRS= | cut -d= -f2 | tr : " "); do test -e $d/icons/Adwaita/index.theme && exit 0; done; exit 1'
    )[0]
    fail_unless(not themed, "Universe Desktop finds no Adwaita icon theme: its icons draw as missing")
sh("pkill -f universe-desktop")

sh("cp /tmp/*.log /tmp/shared/ 2>/dev/null")
machine.execute("mkdir -p /tmp/logs && cp /tmp/*.log /tmp/logs/ ; journalctl -b --no-pager > /tmp/logs/journal.log; tar -C /tmp -cf /tmp/logs.tar logs")
machine.copy_from_vm("/tmp/logs.tar", "")

(OUT / "verdicts.json").write_text(json.dumps(verdicts, indent=2))
table = "".join(f"| {v['check']} | {'ok' if v['ok'] else 'FAIL'} | {v['seconds']} | {' '.join(v['why'].split())} |\n" for v in verdicts)
(OUT / "verdicts.md").write_text(f"# {DESKTOP}\n\n| check | verdict | s | why |\n|---|---|---|---|\n{table}")
print((OUT / "verdicts.md").read_text())
failed = [v["check"] for v in verdicts if not v["ok"]]
assert not failed, f"{DESKTOP}: {', '.join(failed)}"
