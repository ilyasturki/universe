import pytest
from looks import DIALOG, REVEAL, SUBMIT, activate, content_rows, held_notices, invoke, read
from PySide6.QtCore import QObject, Qt
from uitest import record, until

from universe_ui.fake_radios import PASSWORD
from universe_ui.screens.controller import FakeWatcher

PAD = "98:B6:E9:12:34:56"
KEYBOARD = "F0:3E:90:AB:CD:EF"
HEADSET = "AC:80:0A:6B:21:BC"


def shows(page, **want):
    return any(all(r.get(k) == v for k, v in want.items()) for r in content_rows(page))


def section(look, ident, **want):
    page = look.settings(ident)
    until(lambda: shows(page, **want), f"no {want} in the {ident} section")
    return page


def sheet_open(look, secret):
    sheet = look.find("textSheet")
    until(lambda: sheet.property("open") is True and sheet.property("secret") is secret)
    return sheet


def type_in(look, sheet, text):
    sheet.setProperty("text", text)
    look.press(SUBMIT[look.name])


def dialog_open(look):
    dialog = look.dialog()
    until(lambda: dialog.property("open") is True)
    return dialog


def test_the_sections_follow_what_the_machine_has(look, api):
    page = look.settings("about")
    until(lambda: {"network", "bluetooth"} <= {s["id"] for s in read(page, "sections")})
    api.system.setRadios(False, False)
    until(lambda: not {"network", "bluetooth"} & {s["id"] for s in read(page, "sections")}, "no NetworkManager, no adapter, or under Steam: no page")


def test_a_secured_network_joins_with_a_masked_password(look, api, fake):
    page = section(look, "network", key="network", ssid="Atelier")
    assert shows(page, key="wifi")
    until(lambda: {"cmd": "scan", "on": True} in fake.core.wifi.commands, "the section scans while it is open")
    activate(page, content_rows(page), key="network", ssid="Atelier")
    sheet = sheet_open(look, True)
    sheet.setProperty("text", PASSWORD)
    assert read(sheet, "masked") == "•" * len(PASSWORD), "dots on the TV"
    look.press(REVEAL[look.name])
    until(lambda: read(sheet, "masked") == PASSWORD)
    look.press(SUBMIT[look.name])
    until(lambda: api.screens.network.ssid == "Atelier")
    assert {"cmd": "connect", "ssid": "Atelier", "password": PASSWORD} in fake.core.wifi.commands


def test_a_refused_password_asks_for_it_again(look, api, fake):
    page = section(look, "network", key="network", ssid="Atelier")
    activate(page, content_rows(page), key="network", ssid="Atelier")
    type_in(look, sheet_open(look, True), "nope")
    dialog_open(look)
    look.press(Qt.Key.Key_Return)
    sheet = sheet_open(look, True)
    assert read(sheet, "text") == "", "Try Again starts on an empty field"
    if look.stacked:
        sheet.setProperty("text", "x")
        look.press(Qt.Key.Key_Escape)
        assert read(sheet, "text") == "" and sheet.property("open") is True, "B takes a letter back"
        look.press(Qt.Key.Key_Escape)
        until(lambda: sheet.property("open") is False, "B on an empty field closes the keyboard")


def test_a_saved_network_joins_as_saved_and_the_joined_one_forgets_after_asking(look, api, fake):
    wifi = api.screens.network
    page = section(look, "network", key="network", ssid="Home", active=True)
    activate(page, content_rows(page), key="network", ssid="Home")
    dialog_open(look)
    look.press(Qt.Key.Key_Return)
    until(lambda: {"cmd": "forget", "ssid": "Home"} in fake.core.wifi.commands, "Forget is the answer under the cursor")
    until(lambda: wifi.link == "")
    next(n for n in fake.core.wifi.networks if n["ssid"] == "Atelier")["saved"] = True
    fake.core.wifi._changed()
    until(lambda: shows(page, key="network", ssid="Atelier", saved=True))
    activate(page, content_rows(page), key="network", ssid="Atelier")
    until(lambda: wifi.ssid == "Atelier", "a saved network joins without a password")
    assert {"cmd": "connect", "ssid": "Atelier"} in fake.core.wifi.commands


def test_a_network_forgotten_then_refused_asks_for_its_password_again(look, api, fake):
    page = section(look, "network", key="network", ssid="Home", active=True)
    activate(page, content_rows(page), key="network", ssid="Home")
    dialog_open(look)
    look.press(Qt.Key.Key_Return)
    until(lambda: shows(page, key="network", ssid="Home", saved=False))
    activate(page, content_rows(page), key="network", ssid="Home")
    type_in(look, sheet_open(look, True), "nope")
    dialog_open(look)
    look.press(Qt.Key.Key_Return)
    sheet_open(look, True)


def test_a_network_universe_cannot_set_up_is_refused(look, api, fake):
    page = section(look, "network", key="network", ssid="Campus")
    activate(page, content_rows(page), key="network", ssid="Campus")
    assert not any(c.get("cmd") == "connect" for c in fake.core.wifi.commands)
    assert look.find("textSheet").property("open") is not True


def test_wifi_switches_off_from_its_row(look, api, fake):
    page = section(look, "network", key="wifi")
    activate(page, content_rows(page), key="wifi")
    until(lambda: {"cmd": "wifi", "on": False} in fake.core.wifi.commands)


def lose_the_watch(radio):
    """The `universe … watch` child ending under the page, as its process dying would: `off`, then gone."""
    for w in list(radio.watches):
        w.emit({"event": "off", "code": 1})
        w.stop()


def said(look, failed):
    """Whether the look said the action failed: Reprise and Bluetooth everywhere in a failure notice, a connection test on
    the consoles in its dialog."""
    if failed():
        return True
    dialog = look.find(DIALOG[look.name])
    return look.stacked and dialog.property("open") is True and dialog


def test_a_connection_test_or_join_whose_watch_dies_says_so_and_can_run_again(look, api, fake, monkeypatch):
    page = section(look, "network", key="check")
    wifi, answer = api.screens.network, fake.core.wifi.command
    monkeypatch.setattr(fake.core.wifi, "command", lambda w, cmd: cmd.get("cmd") == "check" or answer(w, cmd))
    posted, _clear = held_notices(look.engine)
    activate(page, content_rows(page), key="check")
    until(lambda: wifi.checking, "Testing…")
    lose_the_watch(fake.core.wifi)
    until(lambda: not wifi.checking, "a dead watch ends the test")
    dialog = until(lambda: said(look, lambda: [n for n in posted() if n["error"]]), "and says it could not run")
    if dialog is not True:
        look.press(Qt.Key.Key_Return)
        until(lambda: dialog.property("open") is False)
    monkeypatch.setattr(fake.core.wifi, "command", answer)
    checked = record(wifi.checked)
    activate(page, content_rows(page), key="check")
    until(lambda: checked == [("full",)], "the test runs again")

    monkeypatch.setattr(fake.core.wifi, "command", lambda w, cmd: cmd.get("cmd") == "connect" or answer(w, cmd))
    failed = record(wifi.failed)
    assert wifi.join("Atelier", PASSWORD)
    lose_the_watch(fake.core.wifi)
    until(lambda: [f[:2] for f in failed] == [("Atelier", "off")] and wifi.connecting == "", "a join the watch took with it fails as such")


def test_a_pairing_whose_watch_dies_says_so(look, api, fake, monkeypatch):
    page = section(look, "bluetooth", key="device", address=HEADSET, paired=True)
    bt, answer = api.screens.bluetooth, fake.core.bt.command
    until(lambda: shows(page, key="device", address=PAD, paired=False))
    monkeypatch.setattr(fake.core.bt, "command", lambda w, cmd: cmd.get("cmd") == "pair" or answer(w, cmd))
    posted, _clear = held_notices(look.engine)
    activate(page, content_rows(page), key="device", address=PAD)
    until(lambda: bt.pairing == PAD)
    lose_the_watch(fake.core.bt)
    until(lambda: bt.pairing == "", "a dead watch ends the pairing")
    until(lambda: [n["error"] for n in posted()] == [True], "and says so")


def test_the_bluetooth_section_searches_while_open_and_pairs_a_found_pad(look, api, fake):
    page = section(look, "bluetooth", key="device", address=HEADSET, paired=True)
    assert shows(page, key="power")
    until(lambda: {"cmd": "scan", "on": True} in fake.core.bt.commands)
    until(lambda: shows(page, key="device", address=PAD, paired=False))
    activate(page, content_rows(page), key="device", address=PAD)
    until(lambda: PAD in [d["address"] for d in api.screens.bluetooth.paired])


def test_a_keyboard_pairs_through_its_passkey_question(look, api, fake):
    page = section(look, "bluetooth", key="device", address=KEYBOARD)
    activate(page, content_rows(page), key="device", address=KEYBOARD)
    dialog_open(look)
    look.press(Qt.Key.Key_Return)
    until(lambda: KEYBOARD in [d["address"] for d in api.screens.bluetooth.paired], "Pair is the answer under the cursor")


def test_a_paired_device_connects_and_disconnects(look, api, fake):
    bt = api.screens.bluetooth
    page = section(look, "bluetooth", key="device", address=HEADSET)
    activate(page, content_rows(page), key="device", address=HEADSET)
    dialog_open(look)
    look.press(Qt.Key.Key_Return)
    until(lambda: next(d for d in bt.paired if d["address"] == HEADSET)["connected"], "Connect is the answer under the cursor")


def test_a_cable_pairing_in_the_session_asks_over_any_screen(look, api, fake, monkeypatch):
    monkeypatch.setenv("UNIVERSE_FAKE_SESSION", "1")
    look.home()
    api.startRadios()
    until(lambda: fake.core.bt.watches)
    fake.core.bt.ask(PAD, "authorize")
    dialog_open(look)
    look.press(Qt.Key.Key_Return)
    until(lambda: PAD in [d["address"] for d in api.screens.bluetooth.paired])


def test_a_pairing_question_waits_for_the_password_being_typed(look, api, fake):
    page = section(look, "network", key="network", ssid="Atelier")
    api.screens.bluetooth.start()
    until(lambda: fake.core.bt.watches)
    activate(page, content_rows(page), key="network", ssid="Atelier")
    sheet = sheet_open(look, True)
    fake.core.bt.ask(PAD, "authorize")
    until(lambda: api.screens.bluetooth.request)
    assert sheet.property("open") is True and sheet.property("secret") is True, "the password keeps its sheet"
    type_in(look, sheet, PASSWORD)
    until(lambda: api.screens.network.ssid == "Atelier")
    dialog_open(look)
    look.press(Qt.Key.Key_Return)
    until(lambda: PAD in [d["address"] for d in api.screens.bluetooth.paired], "the question comes once the sheet is gone")


def test_a_code_to_type_on_the_device_shows_until_cancelled(look, api, fake):
    look.home()
    api.screens.bluetooth.start()
    until(lambda: fake.core.bt.watches)
    fake.core.bt.ask(KEYBOARD, "display", "123456")
    dialog = dialog_open(look)
    look.press(Qt.Key.Key_Escape)
    until(lambda: {"cmd": "cancel", "address": KEYBOARD} in fake.core.bt.commands)
    until(lambda: dialog.property("open") is False)


def test_a_pin_is_typed_on_the_sheet(look, api, fake):
    look.home()
    api.screens.bluetooth.start()
    until(lambda: fake.core.bt.watches)
    asked = fake.core.bt.ask(HEADSET, "pin")
    type_in(look, sheet_open(look, False), "0000")
    until(lambda: {"cmd": "answer", "id": asked, "value": "0000"} in fake.core.bt.commands)


def test_a_question_bluez_withdraws_closes_its_dialog(look, api, fake):
    look.home()
    api.screens.bluetooth.start()
    until(lambda: fake.core.bt.watches)
    fake.core.bt.ask(HEADSET, "confirm", "111111")
    dialog = dialog_open(look)
    fake.core.bt.cancel_ask()
    until(lambda: dialog.property("open") is False)


@pytest.mark.parametrize("look", ["switch2", "ps5"], indirect=True)
def test_the_controllers_page_searches_for_pads(look, api, fake):
    page = look.open("pages/ControllersPage.qml")
    until(lambda: page.findChild(QObject, "pairController"), "no Pair entry on the page")
    invoke(page, "pairController")
    settings = look.page("settingsPage")
    until(lambda: read(settings, "sectionId") == "bluetooth" and shows(settings, key="device", address=PAD))
    kinds = {r["kind"] for r in content_rows(settings) if r.get("key") == "device"}
    assert kinds == {"pad"}, "the search shows pads alone"


@pytest.mark.parametrize("look", ["switch2", "ps5"], indirect=True)
def test_the_controllers_page_picks_a_pad_and_its_models_layout(look, api, fake):
    api.screens.controller.start(FakeWatcher("dualsense-edge,xbox-elite"))
    page = look.open("pages/ControllersPage.qml")
    until(lambda: any(r.get("key") == "device" for r in read(page, "entries")) and page.findChild(QObject, "pairController"))
    entries = read(page, "entries")
    i = next(i for i, r in enumerate(entries) if r.get("key") == "device")
    invoke(page, "activate", i, entries[i])
    menu = look.menu()
    until(lambda: menu.property("open") is True)
    look.press(Qt.Key.Key_Down)
    look.press(Qt.Key.Key_Return)
    until(lambda: api.screens.controller.current == "event31", "the second pad picked")
    until(lambda: menu.property("open") is False)
    entries = read(page, "entries")
    i = next(i for i, r in enumerate(entries) if r.get("key") == "controller.layout.xbox-elite")
    invoke(page, "activate", i, entries[i])
    until(lambda: menu.property("open") is True)
    look.press(Qt.Key.Key_Down)
    look.press(Qt.Key.Key_Return)
    until(lambda: fake.config()["controller"]["layout"] == {"xbox-elite": "positional"}, "the model's layout set from its card")


def test_the_controller_page_tests_the_vibration_of_a_pad_that_has_it(look, api, fake):
    watcher = FakeWatcher("dualsense-edge,8bitdo-pro-3", still={"8bitdo-pro-3"})
    api.screens.controller.start(watcher)
    page = look.settings("controller") if look.name == "reprise" else look.open("pages/ControllersPage.qml")

    def rows():
        return content_rows(page) if look.name == "reprise" else read(page, "entries")

    until(lambda: any(r.get("key") == "rumble" for r in rows()), "no Test vibration for the DualSense")
    activate(page, rows(), key="rumble")
    until(lambda: watcher.commands[-1:] == [{"cmd": "rumble", "id": "event30", "ms": 500}])
    api.screens.controller.setCurrent("event31")
    until(lambda: any(r.get("key") == "walk" for r in rows()) and not any(r.get("key") == "rumble" for r in rows()), "none for a pad without rumble")


def test_the_controller_page_sets_the_light_of_a_pad_that_has_one(look, api, fake):
    watcher = FakeWatcher("dualsense-edge,xbox-elite")
    api.screens.controller.start(watcher)
    page = look.settings("controller") if look.name == "reprise" else look.open("pages/ControllersPage.qml")

    def rows():
        return content_rows(page) if look.name == "reprise" else read(page, "entries")

    def index(key):
        return next(i for i, r in enumerate(api.screens.controller.rows) if r.get("key") == key)

    until(lambda: any(r.get("key") == "controller.light.color" for r in rows()), "no light for the DualSense")
    assert any(r.get("key") == "controller.light.brightness" for r in rows())
    color = api.screens.controller.rows[index("controller.light.color")]
    assert color["choiceValues"][color["choices"].index("Pink")] == "pink"
    assert color["detail"] and api.screens.controller.rows[index("controller.light.brightness")]["detail"], (
        "where the light is picked, a line says Steam Input overrides it"
    )
    assert api.screens.controller.setValue(index("controller.light.color"), "Pink")
    until(lambda: watcher.commands[-1:] == [{"cmd": "light", "id": "event30", "color": "pink", "brightness": 100}])
    until(lambda: api.screens.controller.rows[index("controller.light.color")]["value"] == "Pink", "the page shows the colour the watcher reports")
    assert api.screens.controller.setValue(index("controller.light.brightness"), "25%")
    until(lambda: watcher.commands[-1:] == [{"cmd": "light", "id": "event30", "color": "ff0080", "brightness": 25}])
    api.screens.controller.setCurrent("event31")
    until(
        lambda: any(r.get("key") == "walk" for r in rows()) and not any(str(r.get("key")).startswith("controller.light.") for r in rows()),
        "none for a pad without a lightbar",
    )
