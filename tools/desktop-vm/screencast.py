# A window recording as far as the portal: `screencast.py <token file>` asks as gpu-screen-recorder does, restoring the token the file holds,
# then writes the new one there.
import itertools
import sys
from pathlib import Path

from jeepney import DBusAddress, MatchRule, message_bus, new_method_call
from jeepney.io.blocking import open_dbus_connection

PORTAL = DBusAddress("/org/freedesktop/portal/desktop", "org.freedesktop.portal.Desktop", "org.freedesktop.portal.ScreenCast")
MONITOR_OR_WINDOW, KEPT = 3, 2


def main():
    token_file = Path(sys.argv[1])
    bus = open_dbus_connection(bus="SESSION")
    answered = MatchRule(type="signal", interface="org.freedesktop.portal.Request", member="Response")
    bus.send_and_get_reply(message_bus.AddMatch(answered))
    handles = (f"request{n}" for n in itertools.count())

    with bus.filter(answered) as answers:

        def ask(method, signature, *args, **options):
            options["handle_token"] = ("s", next(handles))
            bus.send_and_get_reply(new_method_call(PORTAL, method, signature, (*args, options)))
            code, results = bus.recv_until_filtered(answers).body
            if code:
                sys.exit(f"{method} answered {code}")
            return {key: value for key, (_, value) in results.items()}

        session = ask("CreateSession", "a{sv}", session_handle_token=("s", "session"))["session_handle"]
        sources = {"types": ("u", MONITOR_OR_WINDOW), "persist_mode": ("u", KEPT)}
        if token_file.exists():
            sources["restore_token"] = ("s", token_file.read_text())
        ask("SelectSources", "oa{sv}", session, **sources)
        started = ask("Start", "osa{sv}", session, "")
    token_file.write_text(started["restore_token"])
    print(f"{len(started['streams'])} stream")


if __name__ == "__main__":
    main()
