import time

import pytest
from uitest import until


def turns_true_after(ms):
    start = time.monotonic()
    return lambda: time.monotonic() - start > ms / 1000


def test_until_gives_up_at_its_timeout_unscaled(app, monkeypatch):
    monkeypatch.delenv("UNIVERSE_TEST_WAIT_SCALE", raising=False)
    with pytest.raises(AssertionError):
        until(turns_true_after(300), timeout_ms=100)


def test_the_wait_scale_stretches_until_past_its_timeout(app, monkeypatch):
    monkeypatch.setenv("UNIVERSE_TEST_WAIT_SCALE", "10")
    assert until(turns_true_after(300), timeout_ms=100)
