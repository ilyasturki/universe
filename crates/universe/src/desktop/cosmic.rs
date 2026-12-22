//! COSMIC's windows and screenshots, over its own Wayland protocols. No protocol there gives a window's pid: the launcher's is
//! known by its app id, the game's by not having been there before the launch.

use std::collections::{HashMap, HashSet};
use std::io::Read as _;
use std::os::fd::AsFd;
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::time::Duration;

use wayland_client::globals::{registry_queue_init, GlobalList, GlobalListContents};
use wayland_client::protocol::{wl_buffer, wl_output, wl_registry, wl_seat, wl_shm, wl_shm_pool};
use wayland_client::{delegate_noop, event_created_child, Connection, Dispatch, EventQueue, Proxy, QueueHandle, WEnum};
use wayland_protocols::ext::foreign_toplevel_list::v1::client::ext_foreign_toplevel_handle_v1::{self, ExtForeignToplevelHandleV1};
use wayland_protocols::ext::foreign_toplevel_list::v1::client::ext_foreign_toplevel_list_v1::{self, ExtForeignToplevelListV1};
use wayland_protocols::ext::image_capture_source::v1::client::ext_foreign_toplevel_image_capture_source_manager_v1::ExtForeignToplevelImageCaptureSourceManagerV1;
use wayland_protocols::ext::image_capture_source::v1::client::ext_image_capture_source_v1::ExtImageCaptureSourceV1;
use wayland_protocols::ext::image_capture_source::v1::client::ext_output_image_capture_source_manager_v1::ExtOutputImageCaptureSourceManagerV1;
use wayland_protocols::ext::image_copy_capture::v1::client::ext_image_copy_capture_frame_v1::{self, ExtImageCopyCaptureFrameV1};
use wayland_protocols::ext::image_copy_capture::v1::client::ext_image_copy_capture_manager_v1::{self, ExtImageCopyCaptureManagerV1};
use wayland_protocols::ext::image_copy_capture::v1::client::ext_image_copy_capture_session_v1::{self, ExtImageCopyCaptureSessionV1};
use zbus::{OwnedVariant, Structure, Variant};

use super::Toplevel;
use info::zcosmic_toplevel_handle_v1::{self, ZcosmicToplevelHandleV1};
use info::zcosmic_toplevel_info_v1::ZcosmicToplevelInfoV1;
use management::zcosmic_toplevel_manager_v1::ZcosmicToplevelManagerV1;

#[allow(clippy::all)]
pub(crate) mod info {
    use wayland_client;
    use wayland_client::protocol::*;
    use wayland_protocols::ext::foreign_toplevel_list::v1::client::ext_foreign_toplevel_handle_v1;

    pub mod __interfaces {
        use wayland_client::protocol::__interfaces::*;
        use wayland_protocols::ext::foreign_toplevel_list::v1::client::__interfaces::*;
        wayland_scanner::generate_interfaces!("protocols/cosmic-toplevel-info-unstable-v1.xml");
    }
    use self::__interfaces::*;
    wayland_scanner::generate_client_code!("protocols/cosmic-toplevel-info-unstable-v1.xml");
}

#[allow(clippy::all)]
pub(crate) mod management {
    use super::info::*;
    use wayland_client;
    use wayland_client::protocol::*;

    pub mod __interfaces {
        use super::super::info::__interfaces::*;
        use wayland_client::protocol::__interfaces::*;
        wayland_scanner::generate_interfaces!("protocols/cosmic-toplevel-management-unstable-v1.xml");
    }
    use self::__interfaces::*;
    wayland_scanner::generate_client_code!("protocols/cosmic-toplevel-management-unstable-v1.xml");
}

/// The app ids Universe's own windows carry: `universe-ui`'s and Universe Desktop's.
pub(crate) const LAUNCHER_APP: &str = "universe-ui";
pub(crate) const DESKTOP_APP: &str = "io.github.ilyasturki.UniverseDesktop";
/// Every gamescope, the launcher's and a game's alike.
const GAMESCOPE_APP: &str = "gamescope";

fn area(w: &Toplevel) -> i64 {
    w.width * w.height
}

fn app(w: &Toplevel) -> &str {
    w.wm_class.as_deref().unwrap_or_default()
}

/// The game's window among those that were not there `before` its launch, the largest: a launcher the game opens first gives
/// way to the game's own. An app that already had a window before gives way to one that had none, gamescope apart, whose app
/// id the launcher's shares.
pub(crate) fn game_window(windows: &[Toplevel], before: &[String]) -> Option<Toplevel> {
    let had: HashSet<&str> = windows.iter().filter(|w| before.contains(&w.id)).map(app).collect();
    windows
        .iter()
        .filter(|w| !before.contains(&w.id) && ![LAUNCHER_APP, DESKTOP_APP].contains(&app(w)))
        .max_by_key(|w| (!w.minimized, app(w) == GAMESCOPE_APP || !had.contains(app(w)), area(w)))
        .cloned()
}

/// The window the launcher is seen in: its own, or the gamescope it runs nested in, the one older than the running game.
pub(crate) fn launcher_window(windows: &[Toplevel], before: &[String], nested: bool) -> Option<Toplevel> {
    let wanted = if nested { GAMESCOPE_APP } else { LAUNCHER_APP };
    let mut mine = windows.iter().filter(|w| app(w) == wanted);
    mine.clone().find(|w| before.contains(&w.id)).or_else(|| mine.next()).cloned()
}

/// cosmic-comp hides over a full-screen window from 1.10, and calls every release 1.0.0: the running one is searched for the
/// setting's name. True when none can be read.
pub(super) fn hides_over_full_screen() -> bool {
    const SETTING: &[u8] = b"fullscreen_idle_timeout";
    let proc = std::env::var_os("UNIVERSE_PROC_DIR").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("/proc"));
    let comp = std::fs::read_dir(proc).ok().into_iter().flatten().flatten().find_map(|entry| {
        let comm = std::fs::read_to_string(entry.path().join("comm")).ok()?;
        // NixOS wraps it: `.cosmic-comp-wrapped`.
        comm.trim_start_matches('.').starts_with("cosmic-comp").then(|| std::fs::read(entry.path().join("exe")).ok())?
    });
    comp.is_none_or(|binary| binary.windows(SETTING.len()).any(|w| w[0] == SETTING[0] && w == SETTING))
}

/// What `hide_cursor` COSMIC applies over a full-screen window, from its settings: on unless turned off there, and before
/// 1.10 only the timeout it has anywhere, off unless set.
pub(super) fn hides_cursor() -> bool {
    if !hides_over_full_screen() {
        return config_file("cursor_hide_timeout").is_some_and(|v| v.trim() != "None");
    }
    let text = config_file("cursor_hide").unwrap_or_default();
    let field = |name: &str| text.split([',', '(', ')', '\n']).find_map(|part| part.trim().strip_prefix(name)?.trim_start().strip_prefix(':').map(str::trim));
    field("idle_timeout").is_some_and(|v| v != "None") || field("fullscreen_idle_timeout") != Some("None")
}

/// A key of cosmic-comp's configuration as the user set it, else as the distribution ships it.
pub(crate) fn config_file(key: &str) -> Option<String> {
    let dir = |var: &str| std::env::var_os(var).filter(|v| !v.is_empty());
    let user = dir("XDG_CONFIG_HOME").map(PathBuf::from).or_else(|| dir("HOME").map(|h| Path::new(&h).join(".config")));
    let system = dir("XDG_DATA_DIRS").unwrap_or_else(|| "/usr/local/share:/usr/share".into());
    user.into_iter().chain(std::env::split_paths(&system)).find_map(|d| std::fs::read_to_string(d.join("cosmic/com.system76.CosmicComp/v1").join(key)).ok())
}

#[derive(Default)]
struct Window {
    handle: Option<ExtForeignToplevelHandleV1>,
    cosmic: Option<ZcosmicToplevelHandleV1>,
    top: Toplevel,
    stated: bool,
    closed: bool,
}

#[derive(Default)]
struct State {
    windows: Vec<Window>,
    outputs: Vec<(wl_output::WlOutput, String)>,
    frame: Frame,
}

#[derive(Default)]
struct Frame {
    size: (u32, u32),
    formats: Vec<wl_shm::Format>,
    constrained: bool,
    transform: Option<wl_output::Transform>,
    done: Option<Result<(), String>>,
}

struct Session {
    conn: Connection,
    queue: EventQueue<State>,
    globals: GlobalList,
    state: State,
}

fn said(e: impl std::fmt::Display) -> String {
    format!("COSMIC: {e}")
}

fn connect() -> Result<UnixStream, String> {
    let display = super::env("WAYLAND_DISPLAY").ok_or("COSMIC: no WAYLAND_DISPLAY")?;
    let mut path = PathBuf::from(display);
    if path.is_relative() {
        path = Path::new(&super::env("XDG_RUNTIME_DIR").ok_or("COSMIC: no XDG_RUNTIME_DIR")?).join(path);
    }
    UnixStream::connect(path).map_err(said)
}

impl Session {
    fn open(stream: UnixStream) -> Result<Session, String> {
        let conn = Connection::from_socket(stream).map_err(said)?;
        let (globals, queue) = registry_queue_init(&conn).map_err(said)?;
        Ok(Session { conn, queue, globals, state: State::default() })
    }

    fn bind<I>(&self, versions: std::ops::RangeInclusive<u32>) -> Result<I, String>
    where
        I: Proxy + 'static,
        State: Dispatch<I, ()>,
    {
        self.globals.bind(&self.queue.handle(), versions, ()).map_err(|e| format!("COSMIC: {}: {e}", I::interface().name))
    }

    fn roundtrip(&mut self) -> Result<(), String> {
        self.queue.roundtrip(&mut self.state).map(drop).map_err(said)
    }

    fn outputs(&mut self) {
        let qh = self.queue.handle();
        let found: Vec<(u32, u32)> =
            self.globals.contents().with_list(|list| list.iter().filter(|g| g.interface == "wl_output").map(|g| (g.name, g.version)).collect());
        for (name, version) in found {
            let output: wl_output::WlOutput = self.globals.registry().bind(name, version.min(4), &qh, ());
            self.state.outputs.push((output, String::new()));
        }
    }

    /// Every window with its state and place, in the order the compositor lists them: oldest first.
    fn windows(&mut self) -> Result<Vec<Toplevel>, String> {
        self.outputs();
        let _list: ExtForeignToplevelListV1 = self.bind(1..=1)?;
        let info: ZcosmicToplevelInfoV1 = self.bind(2..=3)?;
        self.roundtrip()?;
        let qh = self.queue.handle();
        for (i, w) in self.state.windows.iter_mut().enumerate() {
            w.cosmic = w.handle.as_ref().map(|h| info.get_cosmic_toplevel(h, &qh, i));
        }
        // cosmic-comp sends a window's state at its next refresh, not in answer to the request: a roundtrip can end before it.
        for _ in 0..200 {
            self.roundtrip()?;
            if self.state.windows.iter().all(|w| w.closed || w.stated) {
                break;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        Ok(self.state.windows.iter().filter(|w| !w.closed).map(|w| w.top.clone()).collect())
    }

    fn window(&self, id: &str) -> Option<&Window> {
        self.state.windows.iter().find(|w| !w.closed && w.top.id == id)
    }
}

/// On a thread of its own: each call blocks on the compositor.
async fn on_compositor<T: Send + 'static>(f: impl FnOnce(Session) -> Result<T, String> + Send + 'static) -> Result<T, String> {
    on_compositor_within(Duration::from_secs(10), f).await
}

async fn on_compositor_within<T: Send + 'static>(limit: Duration, f: impl FnOnce(Session) -> Result<T, String> + Send + 'static) -> Result<T, String> {
    let stream = connect()?;
    let line = stream.try_clone().map_err(said)?;
    let Ok(done) = tokio::time::timeout(limit, tokio::task::spawn_blocking(move || f(Session::open(stream)?))).await else {
        // Ends the thread's wait on a compositor that stopped answering.
        let _ = line.shutdown(std::net::Shutdown::Both);
        return Err("COSMIC did not answer".into());
    };
    done.map_err(said)?
}

pub async fn list_windows() -> Result<Vec<Toplevel>, String> {
    on_compositor(|mut session| session.windows()).await
}

pub async fn activate_window(id: &str) -> Result<bool, String> {
    let id = id.to_string();
    on_compositor(move |mut session| {
        session.windows()?;
        let manager: ZcosmicToplevelManagerV1 = session.bind(1..=4)?;
        let seat: wl_seat::WlSeat = session.bind(1..=7)?;
        let Some(window) = session.window(&id).and_then(|w| w.cosmic.as_ref()) else { return Ok(false) };
        manager.activate(window, &seat);
        session.roundtrip()?;
        Ok(true)
    })
    .await
}

const STORE: &str = "org.freedesktop.impl.portal.PermissionStore";

/// COSMIC's portal remembers a chosen window by its id, new at each launch: the choice behind the restore token in `token_file`
/// is pointed at `window`. A screen chosen, or anything else kept there, stays.
pub async fn keep_window_choice(token_file: &Path, window: &str) -> Result<(), String> {
    let Ok(token) = std::fs::read_to_string(token_file) else { return Ok(()) };
    let conn = zbus::Connection::session().await.map_err(said)?;
    let store = zbus::Proxy::new(&conn, STORE, "/org/freedesktop/impl/portal/PermissionStore", STORE).await.map_err(said)?;
    let kept: zbus::Result<(HashMap<String, Vec<String>>, OwnedVariant)> = store.call("Lookup", &("screencast", token.trim())).await;
    let Ok((apps, data)) = kept else { return Ok(()) };
    let Ok((vendor, version, choice)) = <(String, u32, OwnedVariant)>::try_from(data) else { return Ok(()) };
    let mut choice = &*choice;
    while let Variant::Variant(inner) = choice {
        choice = inner;
    }
    let Some((screens, windows)) = choice.try_clone().ok().and_then(|c| <(Vec<String>, Vec<String>)>::try_from(c).ok()) else { return Ok(()) };
    if vendor != "COSMIC" || version != 1 || !screens.is_empty() || windows.len() != 1 {
        return Ok(());
    }
    let choice = Variant::from(Structure::from((screens, vec![window.to_string()])));
    let data = Variant::from(Structure::from((vendor, version, choice)));
    store.call("Set", &("screencast", false, token.trim(), apps, data)).await.map_err(said)
}

/// `screen` is the output's connector; `window` takes the focused window alone, the screen where none has the focus.
pub async fn screenshot(path: &Path, screen: &str, window: bool, cursor: bool) -> Result<(), String> {
    let (path, screen) = (path.to_path_buf(), screen.to_string());
    on_compositor(move |session| capture(session, &path, &screen, window, cursor)).await
}

fn capture(mut session: Session, path: &Path, screen: &str, window: bool, cursor: bool) -> Result<(), String> {
    session.windows()?;
    let qh = session.queue.handle();
    let focused = window.then(|| session.state.windows.iter().find(|w| !w.closed && w.top.focused)).flatten();
    let source: ExtImageCaptureSourceV1 = match focused.and_then(|w| w.handle.as_ref()) {
        Some(handle) => session.bind::<ExtForeignToplevelImageCaptureSourceManagerV1>(1..=1)?.create_source(handle, &qh, ()),
        None => {
            let outputs = &session.state.outputs;
            let (output, _) = outputs.iter().find(|(_, name)| name == screen).or_else(|| outputs.first()).ok_or("COSMIC: no screen")?;
            session.bind::<ExtOutputImageCaptureSourceManagerV1>(1..=1)?.create_source(output, &qh, ())
        }
    };
    let options = if cursor { ext_image_copy_capture_manager_v1::Options::PaintCursors } else { ext_image_copy_capture_manager_v1::Options::empty() };
    let capture = session.bind::<ExtImageCopyCaptureManagerV1>(1..=1)?.create_session(&source, options, &qh, ());
    let shm: wl_shm::WlShm = session.bind(1..=1)?;
    while !session.state.frame.constrained {
        session.queue.blocking_dispatch(&mut session.state).map_err(said)?;
    }
    let (width, height) = session.state.frame.size;
    // Little-endian words: the first two hold blue first, the other two red first.
    let format = session.state.frame.formats.iter().copied().find(|f| {
        use wl_shm::Format::*;
        matches!(f, Xrgb8888 | Argb8888 | Xbgr8888 | Abgr8888 | Xrgb2101010 | Argb2101010 | Xbgr2101010 | Abgr2101010)
    });
    let format = format.ok_or_else(|| format!("COSMIC: no pixel format Universe reads in {:?}", session.state.frame.formats))?;
    let bytes = width as usize * height as usize * 4;
    let file = std::fs::File::from(rustix::fs::memfd_create("universe-shot", rustix::fs::MemfdFlags::CLOEXEC).map_err(said)?);
    file.set_len(bytes as u64).map_err(said)?;
    let pool = shm.create_pool(file.as_fd(), bytes as i32, &qh, ());
    let buffer = pool.create_buffer(0, width as i32, height as i32, width as i32 * 4, format, &qh, ());
    let frame = capture.create_frame(&qh, ());
    frame.attach_buffer(&buffer);
    frame.damage_buffer(0, 0, width as i32, height as i32);
    frame.capture();
    session.conn.flush().map_err(said)?;
    while session.state.frame.done.is_none() {
        session.queue.blocking_dispatch(&mut session.state).map_err(said)?;
    }
    session.state.frame.done.take().unwrap_or_else(|| Err("COSMIC: no frame".into()))?;
    let mut pixels = Vec::with_capacity(bytes);
    (&file).read_to_end(&mut pixels).map_err(said)?;
    let image = image::RgbImage::from_raw(width, height, rgb(&pixels, format)).ok_or("COSMIC: a short frame")?;
    upright(image, session.state.frame.transform).save(path).map_err(said)
}

fn rgb(pixels: &[u8], format: wl_shm::Format) -> Vec<u8> {
    use wl_shm::Format::*;
    let mut out = Vec::with_capacity(pixels.len() / 4 * 3);
    for p in pixels.as_chunks::<4>().0 {
        let word = u32::from_le_bytes(*p);
        let ten = |shift: u32| (word >> (shift + 2)) as u8;
        out.extend(match format {
            Xrgb8888 | Argb8888 => [p[2], p[1], p[0]],
            Xrgb2101010 | Argb2101010 => [ten(20), ten(10), ten(0)],
            Xbgr2101010 | Abgr2101010 => [ten(0), ten(10), ten(20)],
            _ => [p[0], p[1], p[2]],
        });
    }
    out
}

/// A frame comes as the output scans it out: a turned screen's is turned back.
fn upright(image: image::RgbImage, transform: Option<wl_output::Transform>) -> image::RgbImage {
    use image::imageops::{flip_horizontal, rotate180, rotate270, rotate90};
    use wl_output::Transform;
    match transform {
        Some(Transform::_90) => rotate90(&image),
        Some(Transform::_180) => rotate180(&image),
        Some(Transform::_270) => rotate270(&image),
        Some(Transform::Flipped) => flip_horizontal(&image),
        Some(Transform::Flipped90) => flip_horizontal(&rotate90(&image)),
        Some(Transform::Flipped180) => flip_horizontal(&rotate180(&image)),
        Some(Transform::Flipped270) => flip_horizontal(&rotate270(&image)),
        _ => image,
    }
}

impl Dispatch<wl_registry::WlRegistry, GlobalListContents> for State {
    fn event(_: &mut State, _: &wl_registry::WlRegistry, _: wl_registry::Event, _: &GlobalListContents, _: &Connection, _: &QueueHandle<State>) {}
}

impl Dispatch<wl_output::WlOutput, ()> for State {
    fn event(state: &mut State, output: &wl_output::WlOutput, event: wl_output::Event, _: &(), _: &Connection, _: &QueueHandle<State>) {
        if let wl_output::Event::Name { name } = event {
            if let Some(known) = state.outputs.iter_mut().find(|(o, _)| o == output) {
                known.1 = name;
            }
        }
    }
}

impl Dispatch<ExtForeignToplevelListV1, ()> for State {
    fn event(state: &mut State, _: &ExtForeignToplevelListV1, event: ext_foreign_toplevel_list_v1::Event, _: &(), _: &Connection, _: &QueueHandle<State>) {
        if let ext_foreign_toplevel_list_v1::Event::Toplevel { toplevel } = event {
            state.windows.push(Window { handle: Some(toplevel), ..Window::default() });
        }
    }

    event_created_child!(State, ExtForeignToplevelListV1, [
        ext_foreign_toplevel_list_v1::EVT_TOPLEVEL_OPCODE => (ExtForeignToplevelHandleV1, ()),
    ]);
}

impl Dispatch<ExtForeignToplevelHandleV1, ()> for State {
    fn event(
        state: &mut State,
        handle: &ExtForeignToplevelHandleV1,
        event: ext_foreign_toplevel_handle_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<State>,
    ) {
        use ext_foreign_toplevel_handle_v1::Event;
        let Some(w) = state.windows.iter_mut().find(|w| w.handle.as_ref() == Some(handle)) else { return };
        match event {
            Event::Identifier { identifier } => w.top.id = identifier,
            Event::Title { title } => w.top.title = Some(title),
            Event::AppId { app_id } => w.top.wm_class = Some(app_id),
            Event::Closed => w.closed = true,
            _ => {}
        }
    }
}

impl Dispatch<ZcosmicToplevelHandleV1, usize> for State {
    fn event(state: &mut State, _: &ZcosmicToplevelHandleV1, event: zcosmic_toplevel_handle_v1::Event, window: &usize, _: &Connection, _: &QueueHandle<State>) {
        use zcosmic_toplevel_handle_v1::{Event, State as Is};
        let Some(w) = state.windows.get_mut(*window) else { return };
        match event {
            Event::State { state } => {
                let states: Vec<u32> = state.as_chunks::<4>().0.iter().map(|c| u32::from_ne_bytes(*c)).collect();
                w.stated = true;
                w.top.focused = states.contains(&(Is::Activated as u32));
                w.top.minimized = states.contains(&(Is::Minimized as u32));
                w.top.fullscreen = states.contains(&(Is::Fullscreen as u32));
            }
            Event::Geometry { x, y, width, height, .. } => (w.top.x, w.top.y, w.top.width, w.top.height) = (x.into(), y.into(), width.into(), height.into()),
            _ => {}
        }
    }
}

impl Dispatch<ExtImageCopyCaptureSessionV1, ()> for State {
    fn event(
        state: &mut State,
        _: &ExtImageCopyCaptureSessionV1,
        event: ext_image_copy_capture_session_v1::Event,
        _: &(),
        _: &Connection,
        _: &QueueHandle<State>,
    ) {
        use ext_image_copy_capture_session_v1::Event;
        match event {
            Event::BufferSize { width, height } => state.frame.size = (width, height),
            Event::ShmFormat { format: WEnum::Value(format) } => state.frame.formats.push(format),
            Event::Done => state.frame.constrained = true,
            Event::Stopped => {
                state.frame.constrained = true;
                state.frame.done = Some(Err("COSMIC: the capture stopped".into()));
            }
            _ => {}
        }
    }
}

impl Dispatch<ExtImageCopyCaptureFrameV1, ()> for State {
    fn event(state: &mut State, _: &ExtImageCopyCaptureFrameV1, event: ext_image_copy_capture_frame_v1::Event, _: &(), _: &Connection, _: &QueueHandle<State>) {
        use ext_image_copy_capture_frame_v1::Event;
        match event {
            Event::Transform { transform: WEnum::Value(transform) } => state.frame.transform = Some(transform),
            Event::Ready => state.frame.done = Some(Ok(())),
            Event::Failed { reason } => state.frame.done = Some(Err(format!("COSMIC refused the capture: {reason:?}"))),
            _ => {}
        }
    }
}

delegate_noop!(State: ignore ZcosmicToplevelInfoV1);
delegate_noop!(State: ignore ZcosmicToplevelManagerV1);
delegate_noop!(State: ignore wl_seat::WlSeat);
delegate_noop!(State: ignore wl_shm::WlShm);
delegate_noop!(State: ignore wl_shm_pool::WlShmPool);
delegate_noop!(State: ignore wl_buffer::WlBuffer);
delegate_noop!(State: ignore ExtImageCaptureSourceV1);
delegate_noop!(State: ExtOutputImageCaptureSourceManagerV1);
delegate_noop!(State: ExtForeignToplevelImageCaptureSourceManagerV1);
delegate_noop!(State: ExtImageCopyCaptureManagerV1);

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cosmics_cursor_hiding_is_on_unless_its_settings_turn_it_off() {
        let _env = crate::paths::test_env();
        let home = tempfile::tempdir().unwrap();
        std::env::set_var("XDG_CONFIG_HOME", home.path());
        std::env::set_var("XDG_DATA_DIRS", home.path().join("none"));
        assert!(hides_cursor(), "nothing set: COSMIC hides over a full-screen window");
        let file = home.path().join("cosmic/com.system76.CosmicComp/v1/cursor_hide");
        std::fs::create_dir_all(file.parent().unwrap()).unwrap();
        let set = |fields: &str| std::fs::write(&file, format!("(\n    {fields}\n)")).unwrap();
        set("idle_timeout: None,\n    fullscreen_idle_timeout: None,\n    while_typing: false");
        assert!(!hides_cursor());
        set("idle_timeout: Some(10), fullscreen_idle_timeout: None");
        assert!(hides_cursor(), "hidden at rest anywhere");
        set("while_typing: true");
        assert!(hides_cursor(), "a field left out keeps its default");

        let comp = home.path().join("proc/7");
        std::fs::create_dir_all(&comp).unwrap();
        std::env::set_var("UNIVERSE_PROC_DIR", home.path().join("proc"));
        std::fs::write(comp.join("comm"), ".cosmic-comp-wr\n").unwrap();
        std::fs::write(comp.join("exe"), b"\x7fELF cursor_hide_timeout").unwrap();
        assert!(crate::desktop::cursor_route(crate::desktop::Profile::Cosmic).is_err(), "before 1.10 it stays shown");
        std::fs::write(file.with_file_name("cursor_hide_timeout"), "Some(5)").unwrap();
        assert!(hides_cursor(), "its timeout anywhere, set");
        std::fs::write(file.with_file_name("cursor_hide_timeout"), "None").unwrap();
        std::fs::write(comp.join("exe"), b"\x7fELF fullscreen_idle_timeout").unwrap();
        assert!(hides_cursor(), "1.10 and later");
    }

    #[tokio::test]
    async fn a_compositor_that_never_answers_holds_no_thread() {
        let env = crate::paths::test_env();
        std::env::set_var("WAYLAND_DISPLAY", env.path().join("mute"));
        let _listener = std::os::unix::net::UnixListener::bind(env.path().join("mute")).unwrap();
        let held = std::sync::Arc::new(());
        let token = held.clone();
        let listed = on_compositor_within(Duration::from_millis(100), move |mut session| {
            let _held = token;
            session.windows()
        });
        assert!(listed.await.is_err());
        for _ in 0..100 {
            if std::sync::Arc::strong_count(&held) == 1 {
                return;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        panic!("the thread still waits on the compositor");
    }

    #[tokio::test]
    async fn cosmic_captures_the_screen_and_the_focused_window_itself() {
        use crate::testbus::cosmic::{Compositor, Window, CONNECTOR, SCREEN, SCREEN_COLOUR};
        let env = crate::paths::test_env();
        std::env::set_var("WAYLAND_DISPLAY", env.path().join("cosmic-0"));
        let compositor = Compositor::serve(&env.path().join("cosmic-0"));
        let shot = async |name: &str, window: bool| {
            let path = env.path().join(name);
            crate::desktop::screenshot(crate::desktop::Profile::Cosmic, &path, CONNECTOR, window, false, || {}).await.unwrap();
            let image = image::open(path).unwrap().into_rgb8();
            ((image.width() as i32, image.height() as i32), image.get_pixel(1, 1).0)
        };
        assert_eq!(shot("screen.png", false).await, (SCREEN, SCREEN_COLOUR));
        assert_eq!(shot("none.png", true).await, (SCREEN, SCREEN_COLOUR), "nothing focused: the screen");
        compositor.open(Window { colour: [1, 2, 3], focused: true, ..Window::new("game", "sample.exe", (16, 8)) });
        assert_eq!(shot("window.png", true).await, ((16, 8), [1, 2, 3]));
        assert_eq!(shot("over.png", false).await, (SCREEN, SCREEN_COLOUR), "the screen stays the screen");
    }

    #[tokio::test]
    async fn a_window_chosen_in_cosmics_portal_is_moved_to_the_games_new_window() {
        use crate::testbus::cosmic::PermissionStore;
        let Some(bus) = crate::testbus::Bus::start() else { return };
        let env = crate::paths::test_env();
        std::env::set_var("DBUS_SESSION_BUS_ADDRESS", &bus.address);
        let store = PermissionStore::default();
        let portal = bus.connect().await;
        portal.object_server().at("/org/freedesktop/impl/portal/PermissionStore", store.clone()).await.unwrap();
        portal.request_name(STORE).await.unwrap();
        // Written and read back over the bus as xdg-desktop-portal-cosmic types its restore data: (suv), the v holding (asas).
        type Kept = (String, u32, OwnedVariant);
        let client = bus.connect().await;
        let permissions = zbus::Proxy::new(&client, STORE, "/org/freedesktop/impl/portal/PermissionStore", STORE).await.unwrap();
        let chosen = |screens: &[&str], windows: &[&str]| {
            let owned = |v: &[&str]| v.iter().map(|s| s.to_string()).collect::<Vec<_>>();
            (owned(screens), owned(windows))
        };
        for (id, (screens, windows)) in [("window", chosen(&[], &["last-launch"])), ("screen", chosen(&["DP-1"], &[]))] {
            let apps = HashMap::from([("".to_string(), vec!["yes".to_string()])]);
            let choice = Variant::from(Structure::from((screens, windows))).try_to_owned().unwrap();
            let data: Kept = ("COSMIC".into(), 1, choice);
            permissions.call::<_, _, ()>("Set", &("screencast", true, id, apps, Variant::from(Structure::from(data)))).await.unwrap();
        }
        for id in ["window", "screen", "gone"] {
            let file = env.path().join(id);
            std::fs::write(&file, id).unwrap();
            keep_window_choice(&file, "this-launch").await.unwrap();
        }
        keep_window_choice(&env.path().join("never-asked"), "this-launch").await.unwrap();
        let kept = async |id: &str| {
            let (_, data): (HashMap<String, Vec<String>>, OwnedVariant) = permissions.call("Lookup", &("screencast", id)).await.ok()?;
            let data = Structure::try_from(&*data).expect("(suv)");
            let Variant::Variant(choice) = &data.fields()[2] else { panic!("(suv)") };
            let choice = Structure::try_from(&**choice).expect("the v holds (asas) itself, not another v");
            Some(<(Vec<String>, Vec<String>)>::try_from(Variant::from(choice)).unwrap())
        };
        assert_eq!(kept("window").await, Some(chosen(&[], &["this-launch"])));
        assert_eq!(kept("screen").await, Some(chosen(&["DP-1"], &[])), "a screen chosen stays chosen");
        assert_eq!(kept("gone").await, None);
    }

    #[test]
    fn each_frame_format_reads_as_red_green_blue() {
        use wl_shm::Format;
        assert_eq!(rgb(&[1, 2, 3, 255], Format::Xrgb8888), [3, 2, 1]);
        assert_eq!(rgb(&[1, 2, 3, 255], Format::Abgr8888), [1, 2, 3]);
        let ten = |r: u32, g: u32, b: u32| (r << 20 | g << 10 | b).to_le_bytes();
        assert_eq!(rgb(&ten(1023, 512, 0), Format::Xrgb2101010), [255, 128, 0]);
        assert_eq!(rgb(&ten(1023, 512, 0), Format::Xbgr2101010), [0, 128, 255]);
    }
}
