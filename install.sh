#!/bin/sh
# Universe for one user: PREFIX/lib/universe holds the CLI, the modules and the UI's Python venv; PREFIX/bin gets universe, universe-ui and, where GTK is new enough, universe-desktop. Root is only asked for (sudo) to put the udev rule and the uhid load under /etc, since /usr is read-only on SteamOS and Bazzite, the login session where display managers read it, and the session's install helper with its polkit policy.
set -eu

usage() {
    cat <<'USAGE'
usage: install.sh [--prefix DIR] [--version vX.Y.Z] [--uninstall]

  --prefix DIR   install under DIR (default ~/.local)
  --version TAG  the release to download (default the latest)
  --uninstall    remove what an install put under DIR, and Universe Big Screen
                 from Steam's library; config, library and recordings stay

On a Steam Deck it adds Universe Big Screen to Steam's library, ready in Game
Mode, unless Steam is open: it then says how to finish (universe steam add).

Run from a release tarball it installs that tarball; from a git checkout it
builds the checkout (cargo needed); piped from curl it downloads the release.

The virtual pads and the key macros need /dev/uhid and /dev/uinput opened to
your session: a udev rule and a module load under /etc. The login screen lists
the Universe session from /usr/share/wayland-sessions (/usr/local/share where
/usr is read-only); in it, where nothing can ask for a password, gamescope,
MangoHud and gpu-screen-recorder install through a helper in /usr/local/lib
that a polkit policy lets the session run as root. It installs these as root
through sudo (asking for your password) or prints the commands for them.
USAGE
}

repo_url=https://github.com/ilyasturki/universe
prefix="$HOME/.local"
version=latest
uninstall=0
while [ $# -gt 0 ]; do
    case "$1" in
        --prefix) prefix="$2"; shift 2 ;;
        --version) version="$2"; shift 2 ;;
        --uninstall) uninstall=1; shift ;;
        -h | --help) usage; exit 0 ;;
        *) echo "install.sh: unknown argument $1" >&2; usage >&2; exit 2 ;;
    esac
done
lib="$prefix/lib/universe"
manifest="$lib/installed-files"
rules=/etc/udev/rules.d/70-universe.rules
load=/etc/modules-load.d/universe.conf
session=/usr/share/wayland-sessions/universe.desktop
# SDDM and GDM read it too, LightDM does not: only where /usr is read-only
local_session=/usr/local/share/wayland-sessions/universe.desktop
helper=/usr/local/lib/universe/universe-system-install
policy=/usr/share/polkit-1/actions/io.github.ilyasturki.universe.policy
# polkit 126 and later read it too: only where /usr is read-only
etc_policy=/etc/polkit-1/actions/io.github.ilyasturki.universe.policy

say() { printf '%s\n' "$*"; }
die() { printf 'install.sh: %s\n' "$*" >&2; exit 1; }

remove_installed() {
    [ -f "$manifest" ] || return 0
    while IFS= read -r f; do rm -f "$prefix/$f"; done < "$manifest"
}

# sudo prompts on /dev/tty, so a `curl | sh` still asks; with no terminal only a passwordless sudo goes on
as_root() {
    if [ "$(id -u)" = 0 ]; then
        "$@"
    elif command -v sudo >/dev/null && { sudo -n true 2>/dev/null || (: </dev/tty) 2>/dev/null; }; then
        sudo "$@"
    else
        return 1
    fi
}

install_system_files() {
    if [ ! -f "$lib/system/${rules##*/}" ] || [ -f "/usr/lib/udev/rules.d/${rules##*/}" ] \
        || { cmp -s "$lib/system/${rules##*/}" "$rules" && cmp -s "$lib/system/${load##*/}" "$load"; }; then
        return 0
    fi
    say "root (sudo) puts the pad rules in place: $rules and $load open /dev/uhid and /dev/uinput to your session for the virtual pads and the key macros"
    # shellcheck disable=SC2016
    if as_root sh -c 'install -Dm644 "$1" "$3" && install -Dm644 "$2" "$4" || exit 1
        udevadm control --reload 2>/dev/null
        modprobe uhid 2>/dev/null
        udevadm trigger --action=change --subsystem-match=misc --subsystem-match=hidraw --subsystem-match=leds 2>/dev/null
        exit 0' sh "$lib/system/${rules##*/}" "$lib/system/${load##*/}" "$rules" "$load"; then
        return 0
    fi
    say "note: without them the virtual pads and the key macros do nothing; as root, run"
    say "  install -Dm644 $lib/system/${rules##*/} $rules"
    say "  install -Dm644 $lib/system/${load##*/} $load"
    say "  then reboot"
}

ours() { [ -f "$1" ] && grep -qxF "Exec=$prefix/bin/universe-ui --session" "$1"; }

register_session() {
    src="$lib/system/${session##*/}"
    if [ ! -f "$src" ] || cmp -s "$src" "$session" || cmp -s "$src" "$local_session"; then
        return 0
    fi
    # a distro package's
    if [ -f "$session" ] && ! ours "$session"; then
        return 0
    fi
    say "root (sudo) registers the Universe login session in $session (in $local_session where /usr is read-only)"
    # shellcheck disable=SC2016
    if as_root sh -c 'install -Dm644 "$1" "$2" 2>/dev/null || install -Dm644 "$1" "$3"' sh "$src" "$session" "$local_session"; then
        return 0
    fi
    say "note: without it the login screen lists no Universe session; as root, run"
    say "  install -Dm644 $src $session"
}

# a distro package's policy names /usr/lib/universe
ours_policy() { [ -f "$1" ] && ! grep -qF '>/usr/lib/universe/universe-system-install<' "$1"; }

install_helper() {
    src="$lib/system/${helper##*/}"
    if [ ! -f "$src" ] || { [ -f "$policy" ] && ! ours_policy "$policy"; }; then
        return 0
    fi
    if cmp -s "$src" "$helper" && { cmp -s "$lib/system/${policy##*/}" "$policy" || cmp -s "$lib/system/${policy##*/}" "$etc_policy"; }; then
        return 0
    fi
    say "root (sudo) puts the install helper in $helper and its polkit policy in $policy (in $etc_policy where /usr is read-only): in the Universe session, where nothing can ask for a password, Settings › Components installs gamescope, MangoHud and gpu-screen-recorder through it"
    # shellcheck disable=SC2016
    if as_root sh -c 'install -Dm755 "$1" "$2" && { install -Dm644 "$3" "$4" 2>/dev/null || install -Dm644 "$3" "$5"; }' \
        sh "$src" "$helper" "$lib/system/${policy##*/}" "$policy" "$etc_policy"; then
        return 0
    fi
    say "note: without them the Universe session cannot install system tools; as root, run"
    say "  install -Dm755 $src $helper"
    say "  install -Dm644 $lib/system/${policy##*/} $policy  (or $etc_policy where /usr is read-only)"
}

if [ "$uninstall" = 1 ]; then
    [ -d "$lib" ] || die "nothing installed under $prefix"
    if [ -x "$prefix/bin/universe" ]; then
        "$prefix/bin/universe" steam remove >/dev/null 2>&1 \
            || say "note: Universe Big Screen may still be in Steam's library (Steam was open, or a shortcuts file did not read): in Steam, right-click it, then Manage, then Remove non-Steam game from your library"
    fi
    remove_installed
    rm -rf "$lib"
    if [ -f "$rules" ] || [ -f "$load" ]; then
        as_root rm -f "$rules" "$load" || say "note: $rules and $load stay; remove them as root"
    fi
    for f in "$session" "$local_session"; do
        if ours "$f"; then
            as_root rm -f "$f" || say "note: $f stays; remove it as root"
        fi
    done
    for f in "$policy" "$etc_policy"; do
        if ours_policy "$f"; then
            as_root rm -f "$f" || say "note: $f stays; remove it as root"
        fi
    done
    if [ -e "$helper" ]; then
        as_root rm -rf "${helper%/*}" || say "note: $helper stays; remove it as root"
    fi
    say "removed Universe from $prefix; your config, library and recordings stay under ~/.config/universe and ~/.local/share/universe"
    exit 0
fi

python=
for p in python3 python3.15 python3.14 python3.13 python3.12 python3.11; do
    if command -v "$p" >/dev/null && "$p" -c 'import sys; sys.exit(not (3, 11) <= sys.version_info[:2] < (3, 16))' 2>/dev/null; then
        python="$p"
        break
    fi
done
[ -n "$python" ] || die "Python 3.11 to 3.15 is needed for the UI (PySide6) and none is on PATH (Ubuntu 22.04: sudo apt install python3.11 python3.11-venv)"
"$python" -c 'import venv, ensurepip' 2>/dev/null || die "$python cannot make a venv: install python3-venv (Debian, Ubuntu) or python3-pip"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
here="$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)"

venv="$lib/venv"
if ! "$venv/bin/python" -c '' 2>/dev/null; then
    rm -rf "$venv"
    "$python" -m venv "$venv"
fi
pip() { "$venv/bin/python" -m pip --disable-pip-version-check --quiet "$@"; }

if [ -n "$here" ] && [ -x "$here/bin/universe" ] && [ -d "$here/wheels" ]; then
    dist="$here"
elif [ -n "$here" ] && [ -f "$here/Cargo.toml" ] && [ -x "$here/tools/dist" ]; then
    command -v cargo >/dev/null || die "building from a checkout needs cargo (rustup.rs)"
    say "building the checkout at $here"
    PYTHON="$venv/bin/python" "$here/tools/dist" "$work/dist" >/dev/null
    dist="$work/dist"
else
    [ "$(uname -m)" = x86_64 ] || die "releases are built for x86_64 only; build a checkout instead"
    if [ "$version" = latest ]; then
        url="$repo_url/releases/latest/download/universe-x86_64-linux.tar.gz"
    else
        url="$repo_url/releases/download/$version/universe-x86_64-linux.tar.gz"
    fi
    say "downloading $url"
    if command -v curl >/dev/null; then
        curl -fL --progress-bar -o "$work/universe.tar.gz" "$url"
    elif command -v wget >/dev/null; then
        wget -q -O "$work/universe.tar.gz" "$url"
    else
        die "curl or wget is needed to download the release"
    fi
    mkdir "$work/dist"
    tar -xzf "$work/universe.tar.gz" -C "$work/dist" --strip-components=1
    dist="$work/dist"
fi

say "installing the UI's Python packages into $venv (PySide6 is large the first time)"
pip install "$dist"/wheels/*.whl
pip install --force-reinstall --no-deps "$dist"/wheels/*.whl
"$venv/bin/python" - <<'PY'
import glob, importlib.util, os, subprocess, sys

# the Qt files the UI loads; the wheels' others (WebEngine, SQL drivers, the GTK theme) want libraries it never needs
LOADED = """
    Qt{Core,Gui,Qml,Quick,Multimedia,Test}.abi3.so
    Qt/plugins/platforms/libq{xcb,wayland,offscreen}*.so
    Qt/plugins/{xcbglintegrations,wayland-decoration-client,wayland-graphics-integration-client,wayland-shell-integration,multimedia,imageformats}/*.so
    Qt/qml/{QtQml,QtQuick,QtMultimedia,Qt5Compat}/**/*.so
"""
# library: its package on Debian and Ubuntu, Fedora, Arch
PACKAGES = {
    "libEGL.so.1": "libegl1 libglvnd-egl libglvnd",
    "libGL.so.1": "libgl1 libglvnd-glx libglvnd",
    "libX11-xcb.so.1": "libx11-xcb1 libX11-xcb libx11",
    "libX11.so.6": "libx11-6 libX11 libx11",
    "libXext.so.6": "libxext6 libXext libxext",
    "libXrandr.so.2": "libxrandr2 libXrandr libxrandr",
    "libbrotlicommon.so.1": "libbrotli1 libbrotli brotli",
    "libbrotlidec.so.1": "libbrotli1 libbrotli brotli",
    "libdbus-1.so.3": "libdbus-1-3 dbus-libs dbus",
    "libdrm.so.2": "libdrm2 libdrm libdrm",
    "libfontconfig.so.1": "libfontconfig1 fontconfig fontconfig",
    "libfreetype.so.6": "libfreetype6 freetype freetype2",
    "libglib-2.0.so.0": "libglib2.0-0 glib2 glib2",
    "libgssapi_krb5.so.2": "libgssapi-krb5-2 krb5-libs krb5",
    "libgthread-2.0.so.0": "libglib2.0-0 glib2 glib2",
    "libpulse.so.0": "libpulse0 pulseaudio-libs libpulse",
    "libva-drm.so.2": "libva-drm2 libva libva",
    "libva.so.2": "libva2 libva libva",
    "libwayland-client.so.0": "libwayland-client0 libwayland-client wayland",
    "libwayland-cursor.so.0": "libwayland-cursor0 libwayland-cursor wayland",
    "libwayland-egl.so.1": "libwayland-egl1 libwayland-egl wayland",
    "libxcb-cursor.so.0": "libxcb-cursor0 xcb-util-cursor xcb-util-cursor",
    "libxcb-glx.so.0": "libxcb-glx0 libxcb libxcb",
    "libxcb-icccm.so.4": "libxcb-icccm4 xcb-util-wm xcb-util-wm",
    "libxcb-image.so.0": "libxcb-image0 xcb-util-image xcb-util-image",
    "libxcb-keysyms.so.1": "libxcb-keysyms1 xcb-util-keysyms xcb-util-keysyms",
    "libxcb-randr.so.0": "libxcb-randr0 libxcb libxcb",
    "libxcb-render-util.so.0": "libxcb-render-util0 xcb-util-renderutil xcb-util-renderutil",
    "libxcb-render.so.0": "libxcb-render0 libxcb libxcb",
    "libxcb-shape.so.0": "libxcb-shape0 libxcb libxcb",
    "libxcb-shm.so.0": "libxcb-shm0 libxcb libxcb",
    "libxcb-sync.so.1": "libxcb-sync1 libxcb libxcb",
    "libxcb-util.so.1": "libxcb-util1 xcb-util xcb-util",
    "libxcb-xfixes.so.0": "libxcb-xfixes0 libxcb libxcb",
    "libxcb-xkb.so.1": "libxcb-xkb1 libxcb libxcb",
    "libxcb.so.1": "libxcb1 libxcb libxcb",
    "libxkbcommon-x11.so.0": "libxkbcommon-x11-0 libxkbcommon-x11 libxkbcommon-x11",
    "libxkbcommon.so.0": "libxkbcommon0 libxkbcommon libxkbcommon",
}


def expand(pattern):
    head, brace, rest = pattern.partition("{")
    if not brace:
        return [pattern]
    inside, _, tail = rest.partition("}")
    return [p for one in inside.split(",") for p in expand(head + one + tail)]


qt = importlib.util.find_spec("PySide6").submodule_search_locations[0]
files = sorted({f for line in LOADED.split() for p in expand(line) for f in glob.glob(os.path.join(qt, p), recursive=True)})
resolved = subprocess.run(["ldd", *files], capture_output=True, text=True).stdout
missing = sorted({line.split()[0] for line in resolved.splitlines() if "=> not found" in line})
if not missing:
    sys.exit()
said = [f"install.sh: the UI's Qt cannot load without {', '.join(missing)}: install what ships them, then run install.sh again"]
for column, (distro, command) in enumerate((("Debian, Ubuntu", "apt install"), ("Fedora", "dnf install"), ("Arch", "pacman -S"))):
    packages = sorted({PACKAGES[lib].split()[column] for lib in missing if lib in PACKAGES})
    if packages:
        said.append(f"  {distro}: sudo {command} {' '.join(packages)}")
if unknown := [lib for lib in missing if lib not in PACKAGES]:
    said.append(f"  search your distribution's packages for {', '.join(unknown)}")
sys.exit("\n".join(said))
PY
if ! "$venv/bin/python" -c 'import xkbcommon' 2>/dev/null && ! pip install xkbcommon 2>/dev/null; then
    say "note: xkbcommon did not build (it needs libxkbcommon's headers and a C compiler); the on-screen keyboard shows qwerty"
fi
if ! "$venv/bin/python" -c 'import ctypes; ctypes.CDLL("libSDL3.so.0")' 2>/dev/null; then
    say "note: SDL3 is not installed; the UI reads no gamepad until it is (the keyboard still works)"
fi
if ! command -v pw-record >/dev/null || ! command -v pw-dump >/dev/null || ! "$venv/bin/python" -c 'import ctypes; ctypes.CDLL("libgomp.so.1")' 2>/dev/null; then
    say "note: voice questions need pw-record, pw-dump and libgomp (Debian, Ubuntu: pipewire-bin libgomp1; Fedora: pipewire-utils libgomp; Arch: pipewire-audio libgomp)"
fi

systemd=$(systemctl --version 2>/dev/null | awk 'NR == 1 { print $2 + 0 }') || systemd=
if [ -n "$systemd" ] && [ "$systemd" -lt 250 ]; then
    say "note: games need systemd 250 or newer to start, and this one is $systemd (Ubuntu 22.04's is too old)"
fi

remove_installed
rm -rf "${lib:?}/bin" "$lib/modules" "$lib/sources" "$lib/system"
install -Dm755 "$dist/bin/universe" "$lib/bin/universe"
desktop=0
if [ -x "$dist/bin/universe-desktop" ]; then
    install -Dm755 "$dist/bin/universe-desktop" "$lib/bin/universe-desktop"
    if "$lib/bin/universe-desktop" --help >/dev/null 2>&1; then
        desktop=1
    else
        rm -f "$lib/bin/universe-desktop"
        say "note: Universe Desktop needs GTK 4.22 and libadwaita 1.9, older here: it is left out"
    fi
fi
cp -r "$dist/share/universe/modules" "$lib/modules"
cp -r "$dist/share/universe/sources" "$lib/sources"
# releases up to 0.0.9 ship neither
if [ -d "$dist/lib/udev" ]; then
    install -Dm644 "$dist/lib/udev/rules.d/${rules##*/}" "$dist/lib/modules-load.d/${load##*/}" -t "$lib/system"
fi
# releases up to 0.0.10 ship neither
if [ -x "$dist/lib/universe/${helper##*/}" ]; then
    install -Dm755 "$dist/lib/universe/${helper##*/}" -t "$lib/system"
    # pkexec matches the policy against the helper's realpath: /usr/local is /var/usrlocal on Fedora Atomic
    sed "s|>/usr/lib/universe/universe-system-install<|>$(realpath -m "$helper")<|" "$dist/share/polkit-1/actions/${policy##*/}" > "$lib/system/${policy##*/}"
fi
if [ -f "$dist/share/wayland-sessions/${session##*/}" ]; then
    mkdir -p "$lib/system"
    sed "s|^Exec=universe-ui|Exec=$prefix/bin/universe-ui|" "$dist/share/wayland-sessions/${session##*/}" > "$lib/system/${session##*/}"
fi

mkdir -p "$prefix/bin"
cat > "$prefix/bin/universe" <<EOF
#!/bin/sh
export UNIVERSE_BIN="$prefix/bin/universe" UNIVERSE_MODULES_PATH="$lib/modules" UNIVERSE_SOURCES_PATH="$lib/sources"
exec "$lib/bin/universe" "\$@"
EOF
cat > "$prefix/bin/universe-ui" <<EOF
#!/bin/sh
export UNIVERSE_BIN="$prefix/bin/universe" UNIVERSE_MODULES_PATH="$lib/modules" UNIVERSE_SOURCES_PATH="$lib/sources" QT_FORCE_STDERR_LOGGING=1
exec "$venv/bin/universe-ui" "\$@"
EOF
chmod 755 "$prefix/bin/universe" "$prefix/bin/universe-ui"
if [ "$desktop" = 1 ]; then
    cat > "$prefix/bin/universe-desktop" <<EOF
#!/bin/sh
export UNIVERSE_BIN="$prefix/bin/universe" UNIVERSE_MODULES_PATH="$lib/modules" UNIVERSE_SOURCES_PATH="$lib/sources"
exec "$lib/bin/universe-desktop" "\$@"
EOF
    chmod 755 "$prefix/bin/universe-desktop"
fi

: > "$manifest"
(cd "$dist" && find share -type f ! -path 'share/universe/*' ! -path 'share/wayland-sessions/*' ! -path 'share/polkit-1/*') | while IFS= read -r f; do
    case "$f" in
        *io.github.ilyasturki.UniverseDesktop* | */universe-desktop.1) [ "$desktop" = 1 ] || continue ;;
    esac
    install -Dm644 "$dist/$f" "$prefix/$f"
    printf '%s\n' "$f" >> "$manifest"
done
printf '%s\n%s\n' bin/universe bin/universe-ui >> "$manifest"
sed -i "s|^Exec=universe-ui|Exec=$prefix/bin/universe-ui|" "$prefix/share/applications/universe-ui.desktop"
if [ "$desktop" = 1 ]; then
    printf '%s\n' bin/universe-desktop >> "$manifest"
    sed -i "s|^Exec=universe-desktop|Exec=$prefix/bin/universe-desktop|" \
        "$prefix/share/applications/io.github.ilyasturki.UniverseDesktop.desktop" \
        "$prefix/share/dbus-1/services/io.github.ilyasturki.UniverseDesktop.service"
fi

say "installed Universe under $prefix"
install_system_files
register_session
install_helper
if [ "$desktop" = 1 ]; then
    say "note: GNOME Shell reads search providers from XDG_DATA_DIRS only, which $prefix/share is not on by default: its search does not list Universe Desktop's games"
fi
case ":$PATH:" in
    *":$prefix/bin:"*) ;;
    *) say "note: $prefix/bin is not on PATH; add it to run universe from a terminal" ;;
esac
say ""
"$prefix/bin/universe" setup || true
