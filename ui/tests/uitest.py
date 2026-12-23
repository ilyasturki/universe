import inspect
import os
import re

import shiboken6


def wait_scale():
    """`UNIVERSE_TEST_WAIT_SCALE`: the factor every wall-clock wait of the suite is stretched by, 1 unless set."""
    try:
        return max(float(os.environ.get("UNIVERSE_TEST_WAIT_SCALE", "1")), 1.0)
    except ValueError:
        return 1.0


def scaled(timeout):
    return timeout * wait_scale()


def pump(ms):
    from PySide6.QtCore import QEventLoop, QTimer

    loop = QEventLoop()
    QTimer.singleShot(ms, loop.quit)
    loop.exec()


def until(predicate, message="", timeout_ms=5000):
    """Runs the event loop until `predicate()` is truthy and returns that value, failing once `timeout_ms` passes without it."""
    from PySide6.QtCore import QDeadlineTimer

    deadline = QDeadlineTimer(int(scaled(timeout_ms)))
    while not (value := predicate()):
        if deadline.hasExpired():
            raise AssertionError(message or f"never held within {timeout_ms} ms: {_source(predicate)}")
        pump(5)
    return value


def _source(fn):
    try:
        return inspect.getsource(fn).strip()
    except (OSError, TypeError):
        return repr(fn)


def record(signal):
    """Every emission of `signal` from here on, as its argument tuples."""
    seen = []
    signal.connect(lambda *args: seen.append(args))
    return seen


def descendant(item, name):
    """The first item named `name` under `item`, a Repeater's delegates too: they are no QObject's children, so findChild misses them."""
    for child in item.childItems():
        if child.objectName() == name:
            return child
        if found := descendant(child, name):
            return found
    return None


def descendants(item, name):
    """Every item named `name` under `item`, in the order they stack."""
    out = []
    for child in item.childItems():
        if child.objectName() == name:
            out.append(child)
        out.extend(descendants(child, name))
    return out


def settle(screen, timeout_ms=5000):
    until(lambda: not screen.busy, "still busy", timeout_ms)


def own(fake, key, game="the-technomancer"):
    """The game's own launch value for `key`, None while it follows every game's."""
    value = (fake.game(game).get("launch") or {}).get(key)
    return None if value in ("", None) else value


def index_of(form, key):
    return next(i for i, r in enumerate(form.rows) if r["key"] == key)


def rows_by_key(form, module=None):
    return {r["key"]: r for r in form.rows if module is None or r["module"] == module}


def _release(mo):
    # PySide keeps a QML type's metaobject wrapper registered at its address while the item's wrapper lives, and hands it out for the next object allocated there. An inline component's name carries no _QML.
    if "_QML" in mo.className() or not re.match("Q[A-Z]", mo.className()):
        shiboken6.invalidate(mo)


def type_name(item):
    mo = item.metaObject()
    name = mo.className()
    _release(mo)
    return name


def meta_levels(item):
    out, made = [], []
    mo = item.metaObject()
    while mo is not None:
        made.append(mo)
        name = mo.className()
        props = []
        if "_QML" in name:
            for i in range(mo.propertyOffset(), mo.propertyCount()):
                p = mo.property(i)
                props.append((p.name(), p.typeName(), p.isWritable()))
        out.append((name, props))
        mo = mo.superClass()
    for mo in made:
        _release(mo)
    return out
