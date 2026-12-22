//! A stand-in cosmic-comp: its window list, activation and screen capture over a real Wayland socket.

use std::collections::HashMap;
use std::os::fd::OwnedFd;
use std::os::unix::fs::FileExt;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use wayland_protocols::ext::foreign_toplevel_list::v1::server::ext_foreign_toplevel_handle_v1::ExtForeignToplevelHandleV1;
use wayland_protocols::ext::foreign_toplevel_list::v1::server::ext_foreign_toplevel_list_v1::ExtForeignToplevelListV1;
use wayland_protocols::ext::image_capture_source::v1::server::ext_foreign_toplevel_image_capture_source_manager_v1::{
    self, ExtForeignToplevelImageCaptureSourceManagerV1,
};
use wayland_protocols::ext::image_capture_source::v1::server::ext_image_capture_source_v1::ExtImageCaptureSourceV1;
use wayland_protocols::ext::image_capture_source::v1::server::ext_output_image_capture_source_manager_v1::{self, ExtOutputImageCaptureSourceManagerV1};
use wayland_protocols::ext::image_copy_capture::v1::server::ext_image_copy_capture_frame_v1::{self, ExtImageCopyCaptureFrameV1};
use wayland_protocols::ext::image_copy_capture::v1::server::ext_image_copy_capture_manager_v1::{self, ExtImageCopyCaptureManagerV1};
use wayland_protocols::ext::image_copy_capture::v1::server::ext_image_copy_capture_session_v1::{self, ExtImageCopyCaptureSessionV1};
use wayland_server::protocol::{wl_buffer, wl_output, wl_seat, wl_shm, wl_shm_pool};
use wayland_server::{Client, DataInit, Dispatch, Display, DisplayHandle, GlobalDispatch, ListeningSocket, New, Resource};

use info::zcosmic_toplevel_handle_v1::{self, ZcosmicToplevelHandleV1};
use info::zcosmic_toplevel_info_v1::{self, ZcosmicToplevelInfoV1};
use management::zcosmic_toplevel_manager_v1::{self, ZcosmicToplevelManagerV1};

#[allow(clippy::all)]
mod info {
    use wayland_protocols::ext::foreign_toplevel_list::v1::server::ext_foreign_toplevel_handle_v1;
    use wayland_server;
    use wayland_server::protocol::*;

    pub mod __interfaces {
        use wayland_protocols::ext::foreign_toplevel_list::v1::server::__interfaces::*;
        use wayland_server::protocol::__interfaces::*;
        wayland_scanner::generate_interfaces!("protocols/cosmic-toplevel-info-unstable-v1.xml");
    }
    use self::__interfaces::*;
    wayland_scanner::generate_server_code!("protocols/cosmic-toplevel-info-unstable-v1.xml");
}

#[allow(clippy::all)]
mod management {
    use super::info::*;
    use wayland_server;
    use wayland_server::protocol::*;

    pub mod __interfaces {
        use super::super::info::__interfaces::*;
        use wayland_server::protocol::__interfaces::*;
        wayland_scanner::generate_interfaces!("protocols/cosmic-toplevel-management-unstable-v1.xml");
    }
    use self::__interfaces::*;
    wayland_scanner::generate_server_code!("protocols/cosmic-toplevel-management-unstable-v1.xml");
}

pub const SCREEN: (i32, i32) = (64, 32);
pub const CONNECTOR: &str = "STUB-1";
/// What a frame of the screen is filled with, red green blue.
pub const SCREEN_COLOUR: [u8; 3] = [200, 40, 10];

type Kept = Arc<Mutex<HashMap<String, (HashMap<String, Vec<String>>, zbus::OwnedVariant)>>>;

/// The portal's permission store, on a test bus.
#[derive(Clone, Default)]
pub struct PermissionStore(pub Kept);

#[zbus::interface(name = "org.freedesktop.impl.portal.PermissionStore")]
impl PermissionStore {
    fn lookup(&self, _table: &str, id: &str) -> zbus::fdo::Result<(HashMap<String, Vec<String>>, zbus::OwnedVariant)> {
        let kept = self.0.lock().unwrap();
        let (apps, data) = kept.get(id).ok_or_else(|| zbus::fdo::Error::Failed("no such entry".into()))?;
        Ok((apps.clone(), data.try_clone().unwrap()))
    }

    fn set(&self, _table: &str, _create: bool, id: &str, apps: HashMap<String, Vec<String>>, data: zbus::Variant<'_>) {
        self.0.lock().unwrap().insert(id.into(), (apps, data.try_to_owned().unwrap()));
    }
}

#[derive(Clone, Default)]
pub struct Window {
    pub id: String,
    pub app_id: String,
    pub title: String,
    pub size: (i32, i32),
    pub focused: bool,
    pub minimized: bool,
    pub fullscreen: bool,
    pub colour: [u8; 3],
}

impl Window {
    pub fn new(id: &str, app_id: &str, size: (i32, i32)) -> Window {
        Window { id: id.into(), app_id: app_id.into(), title: id.into(), size, ..Window::default() }
    }
}

#[derive(Default)]
struct Desk {
    windows: Arc<Mutex<Vec<Window>>>,
    outputs: Vec<wl_output::WlOutput>,
    unsent: Vec<(Instant, ZcosmicToplevelInfoV1, ZcosmicToplevelHandleV1)>,
}

impl Desk {
    /// As cosmic-comp: a window's state is sent at a later refresh, after the request was answered.
    fn refresh(&mut self) {
        let (due, later): (Vec<_>, Vec<_>) = std::mem::take(&mut self.unsent).into_iter().partition(|(asked, ..)| asked.elapsed() > REFRESH);
        self.unsent = later;
        for (_, info, handle) in due {
            let id = handle.data::<String>().cloned().unwrap_or_default();
            if let Some(w) = self.windows.lock().unwrap().iter().find(|w| w.id == id) {
                let states = [
                    w.focused.then_some(zcosmic_toplevel_handle_v1::State::Activated),
                    w.minimized.then_some(zcosmic_toplevel_handle_v1::State::Minimized),
                    w.fullscreen.then_some(zcosmic_toplevel_handle_v1::State::Fullscreen),
                ];
                handle.state(states.into_iter().flatten().flat_map(|s| (s as u32).to_ne_bytes()).collect());
                for output in self.outputs.iter().filter(|o| o.client() == handle.client()) {
                    handle.geometry(output, 0, 0, w.size.0, w.size.1);
                }
            }
            info.done();
        }
    }
}

const REFRESH: Duration = Duration::from_millis(20);

#[derive(Clone)]
enum Source {
    Screen,
    Window(String),
}

pub struct Compositor {
    windows: Arc<Mutex<Vec<Window>>>,
    stop: Arc<AtomicBool>,
    thread: Option<std::thread::JoinHandle<()>>,
}

impl Compositor {
    pub fn serve(socket: &Path) -> Compositor {
        let mut display: Display<Desk> = Display::new().unwrap();
        let dh = display.handle();
        dh.create_global::<Desk, ExtForeignToplevelListV1, ()>(1, ());
        dh.create_global::<Desk, ZcosmicToplevelInfoV1, ()>(3, ());
        dh.create_global::<Desk, ZcosmicToplevelManagerV1, ()>(4, ());
        dh.create_global::<Desk, wl_seat::WlSeat, ()>(7, ());
        dh.create_global::<Desk, wl_output::WlOutput, ()>(4, ());
        dh.create_global::<Desk, wl_shm::WlShm, ()>(1, ());
        dh.create_global::<Desk, ExtOutputImageCaptureSourceManagerV1, ()>(1, ());
        dh.create_global::<Desk, ExtForeignToplevelImageCaptureSourceManagerV1, ()>(1, ());
        dh.create_global::<Desk, ExtImageCopyCaptureManagerV1, ()>(1, ());
        let listener = ListeningSocket::bind_absolute(socket.to_path_buf()).unwrap();
        let mut desk = Desk::default();
        let windows = desk.windows.clone();
        let stop = Arc::new(AtomicBool::new(false));
        let stopped = stop.clone();
        let thread = std::thread::spawn(move || {
            while !stopped.load(Ordering::Relaxed) {
                if let Ok(Some(stream)) = listener.accept() {
                    display.handle().insert_client(stream, Arc::new(())).unwrap();
                }
                display.dispatch_clients(&mut desk).unwrap();
                desk.refresh();
                display.flush_clients().unwrap();
                std::thread::sleep(Duration::from_millis(1));
            }
        });
        Compositor { windows, stop, thread: Some(thread) }
    }

    pub fn open(&self, window: Window) {
        self.windows.lock().unwrap().push(window);
    }

    pub fn close(&self, id: &str) {
        self.windows.lock().unwrap().retain(|w| w.id != id);
    }

    pub fn focus(&self, id: &str) {
        self.windows.lock().unwrap().iter_mut().for_each(|w| w.focused = w.id == id);
    }

    pub fn focused(&self) -> Option<String> {
        self.windows.lock().unwrap().iter().find(|w| w.focused).map(|w| w.id.clone())
    }
}

impl Drop for Compositor {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::Relaxed);
        let _ = self.thread.take().map(std::thread::JoinHandle::join);
    }
}

macro_rules! global {
    ($($interface:ty),*) => {$(
        impl GlobalDispatch<$interface, ()> for Desk {
            fn bind(_: &mut Desk, _: &DisplayHandle, _: &Client, resource: New<$interface>, _: &(), init: &mut DataInit<'_, Desk>) {
                init.init(resource, ());
            }
        }
    )*};
}
global!(wl_seat::WlSeat, ZcosmicToplevelInfoV1, ZcosmicToplevelManagerV1, ExtOutputImageCaptureSourceManagerV1);
global!(ExtForeignToplevelImageCaptureSourceManagerV1, ExtImageCopyCaptureManagerV1);

impl GlobalDispatch<wl_output::WlOutput, ()> for Desk {
    fn bind(desk: &mut Desk, _: &DisplayHandle, _: &Client, resource: New<wl_output::WlOutput>, _: &(), init: &mut DataInit<'_, Desk>) {
        let output = init.init(resource, ());
        output.name(CONNECTOR.into());
        output.done();
        desk.outputs.push(output);
    }
}

impl GlobalDispatch<wl_shm::WlShm, ()> for Desk {
    fn bind(_: &mut Desk, _: &DisplayHandle, _: &Client, resource: New<wl_shm::WlShm>, _: &(), init: &mut DataInit<'_, Desk>) {
        init.init(resource, ()).format(wl_shm::Format::Xrgb8888);
    }
}

impl GlobalDispatch<ExtForeignToplevelListV1, ()> for Desk {
    fn bind(desk: &mut Desk, dh: &DisplayHandle, client: &Client, resource: New<ExtForeignToplevelListV1>, _: &(), init: &mut DataInit<'_, Desk>) {
        let list = init.init(resource, ());
        for w in desk.windows.lock().unwrap().iter() {
            let handle = client.create_resource::<ExtForeignToplevelHandleV1, String, Desk>(dh, 1, w.id.clone()).unwrap();
            list.toplevel(&handle);
            handle.identifier(w.id.clone());
            handle.app_id(w.app_id.clone());
            handle.title(w.title.clone());
            handle.done();
        }
    }
}

impl Dispatch<ZcosmicToplevelInfoV1, ()> for Desk {
    fn request(
        desk: &mut Desk,
        _: &Client,
        info: &ZcosmicToplevelInfoV1,
        request: zcosmic_toplevel_info_v1::Request,
        _: &(),
        _: &DisplayHandle,
        init: &mut DataInit<'_, Desk>,
    ) {
        let zcosmic_toplevel_info_v1::Request::GetCosmicToplevel { cosmic_toplevel, foreign_toplevel } = request else { return };
        let id = foreign_toplevel.data::<String>().cloned().unwrap_or_default();
        let handle = init.init(cosmic_toplevel, id);
        desk.unsent.push((Instant::now(), info.clone(), handle));
    }
}

impl Dispatch<ZcosmicToplevelManagerV1, ()> for Desk {
    fn request(
        desk: &mut Desk,
        _: &Client,
        _: &ZcosmicToplevelManagerV1,
        request: zcosmic_toplevel_manager_v1::Request,
        _: &(),
        _: &DisplayHandle,
        _: &mut DataInit<'_, Desk>,
    ) {
        if let zcosmic_toplevel_manager_v1::Request::Activate { toplevel, .. } = request {
            let id = toplevel.data::<String>().cloned().unwrap_or_default();
            desk.windows.lock().unwrap().iter_mut().for_each(|w| {
                w.focused = w.id == id;
                w.minimized &= w.id != id;
            });
        }
    }
}

impl Dispatch<ExtOutputImageCaptureSourceManagerV1, ()> for Desk {
    fn request(
        _: &mut Desk,
        _: &Client,
        _: &ExtOutputImageCaptureSourceManagerV1,
        request: ext_output_image_capture_source_manager_v1::Request,
        _: &(),
        _: &DisplayHandle,
        init: &mut DataInit<'_, Desk>,
    ) {
        if let ext_output_image_capture_source_manager_v1::Request::CreateSource { source, .. } = request {
            init.init(source, Source::Screen);
        }
    }
}

impl Dispatch<ExtForeignToplevelImageCaptureSourceManagerV1, ()> for Desk {
    fn request(
        _: &mut Desk,
        _: &Client,
        _: &ExtForeignToplevelImageCaptureSourceManagerV1,
        request: ext_foreign_toplevel_image_capture_source_manager_v1::Request,
        _: &(),
        _: &DisplayHandle,
        init: &mut DataInit<'_, Desk>,
    ) {
        if let ext_foreign_toplevel_image_capture_source_manager_v1::Request::CreateSource { source, toplevel_handle } = request {
            init.init(source, Source::Window(toplevel_handle.data::<String>().cloned().unwrap_or_default()));
        }
    }
}

fn picture(desk: &Desk, source: &Source) -> ((i32, i32), [u8; 3]) {
    match source {
        Source::Screen => (SCREEN, SCREEN_COLOUR),
        Source::Window(id) => desk.windows.lock().unwrap().iter().find(|w| &w.id == id).map(|w| (w.size, w.colour)).unwrap_or_default(),
    }
}

impl Dispatch<ExtImageCopyCaptureManagerV1, ()> for Desk {
    fn request(
        desk: &mut Desk,
        _: &Client,
        _: &ExtImageCopyCaptureManagerV1,
        request: ext_image_copy_capture_manager_v1::Request,
        _: &(),
        _: &DisplayHandle,
        init: &mut DataInit<'_, Desk>,
    ) {
        if let ext_image_copy_capture_manager_v1::Request::CreateSession { session, source, .. } = request {
            let source = source.data::<Source>().cloned().unwrap_or(Source::Screen);
            let ((width, height), _) = picture(desk, &source);
            let session = init.init(session, source);
            session.buffer_size(width as u32, height as u32);
            session.shm_format(wl_shm::Format::Xrgb8888);
            session.done();
        }
    }
}

#[derive(Default)]
struct Attached {
    buffer: Mutex<Option<wl_buffer::WlBuffer>>,
    source: Option<Source>,
}

impl Dispatch<ExtImageCopyCaptureSessionV1, Source> for Desk {
    fn request(
        _: &mut Desk,
        _: &Client,
        _: &ExtImageCopyCaptureSessionV1,
        request: ext_image_copy_capture_session_v1::Request,
        source: &Source,
        _: &DisplayHandle,
        init: &mut DataInit<'_, Desk>,
    ) {
        if let ext_image_copy_capture_session_v1::Request::CreateFrame { frame } = request {
            init.init(frame, Attached { source: Some(source.clone()), ..Attached::default() });
        }
    }
}

impl Dispatch<ExtImageCopyCaptureFrameV1, Attached> for Desk {
    fn request(
        desk: &mut Desk,
        _: &Client,
        frame: &ExtImageCopyCaptureFrameV1,
        request: ext_image_copy_capture_frame_v1::Request,
        attached: &Attached,
        _: &DisplayHandle,
        _: &mut DataInit<'_, Desk>,
    ) {
        use ext_image_copy_capture_frame_v1::Request;
        match request {
            Request::AttachBuffer { buffer } => *attached.buffer.lock().unwrap() = Some(buffer),
            Request::Capture => {
                let ((width, height), [r, g, b]) = picture(desk, attached.source.as_ref().unwrap_or(&Source::Screen));
                let buffer = attached.buffer.lock().unwrap().clone().unwrap();
                let pool = buffer.data::<std::fs::File>().unwrap();
                pool.write_all_at(&[b, g, r, 255].repeat((width * height) as usize), 0).unwrap();
                frame.transform(wl_output::Transform::Normal);
                frame.ready();
            }
            _ => {}
        }
    }
}

impl Dispatch<wl_shm::WlShm, ()> for Desk {
    fn request(_: &mut Desk, _: &Client, _: &wl_shm::WlShm, request: wl_shm::Request, _: &(), _: &DisplayHandle, init: &mut DataInit<'_, Desk>) {
        if let wl_shm::Request::CreatePool { id, fd, .. } = request {
            init.init(id, fd);
        }
    }
}

impl Dispatch<wl_shm_pool::WlShmPool, OwnedFd> for Desk {
    fn request(
        _: &mut Desk,
        _: &Client,
        _: &wl_shm_pool::WlShmPool,
        request: wl_shm_pool::Request,
        fd: &OwnedFd,
        _: &DisplayHandle,
        init: &mut DataInit<'_, Desk>,
    ) {
        if let wl_shm_pool::Request::CreateBuffer { id, .. } = request {
            init.init(id, std::fs::File::from(fd.try_clone().unwrap()));
        }
    }
}

macro_rules! quiet {
    ($($interface:ty => $data:ty),*) => {$(
        impl Dispatch<$interface, $data> for Desk {
            fn request(_: &mut Desk, _: &Client, _: &$interface, _: <$interface as Resource>::Request, _: &$data, _: &DisplayHandle, _: &mut DataInit<'_, Desk>) {}
        }
    )*};
}
quiet!(ExtForeignToplevelListV1 => (), ExtForeignToplevelHandleV1 => String, ZcosmicToplevelHandleV1 => String);
quiet!(wl_seat::WlSeat => (), wl_output::WlOutput => (), ExtImageCaptureSourceV1 => Source, wl_buffer::WlBuffer => std::fs::File);
