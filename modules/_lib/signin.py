import json
import shutil

import accounts

# doctor waits on this; module.toml's timeout_s is the hard stop.
PROBE_TIMEOUT_S = 10


def cli_signed_in(cli, probe):
    signed_in, detail = accounts.cli_signed_in(cli, PROBE_TIMEOUT_S, probe=probe)
    if signed_in is None and cli.probe and not probe:
        detail = f'{cli.binary} has no sign-in command, and asking it sends a request: turn on "Test the sign-in with a request" to do that'
    return signed_in, detail


def report(provider, probe):
    """Prints doctor's line for the provider's account; nothing for one that has none, or whose program is missing."""
    cli = accounts.CLIS.get(provider)
    # Without its binary the module is unavailable, and doctor already says so.
    if cli is None and provider != "codex":
        return
    if shutil.which(cli.binary if cli else "codex") is None:
        return
    signed_in, detail = cli_signed_in(cli, probe) if cli else accounts.codex_signed_in(PROBE_TIMEOUT_S)
    login = cli.login if cli else "codex login"
    line = {
        "check": f"{provider}-signin",
        "label": f"{provider.capitalize()} sign-in",
        "ok": signed_in is not False,
        "detail": detail if signed_in is not None else f"not checked: {detail}",
        "fix": f"run {login} in a terminal",
    }
    print(json.dumps(line))
