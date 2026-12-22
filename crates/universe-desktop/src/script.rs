use std::fs::File;
use std::io::Write;
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::time::Duration;

use adw::prelude::*;
use gtk::{gdk, gio, glib, gsk};

// An AdwDialog presented during one frame is drawn from the next.
const SETTLE_FRAMES: u32 = 2;
const FRAME_TIMEOUT: Duration = Duration::from_secs(10);
const LOADING_TIMEOUT: Duration = Duration::from_secs(10);
// Linux's on x86_64 and aarch64: a write open of a FIFO then fails until a reader waits on it.
const O_NONBLOCK: i32 = 0o4000;

/// `LOADING_TIMEOUT`, stretched by `UNIVERSE_TEST_WAIT_SCALE` on a loaded machine.
fn loading_timeout() -> Duration {
    let scale = std::env::var("UNIVERSE_TEST_WAIT_SCALE").ok().and_then(|s| s.parse::<f64>().ok()).filter(|s| *s > 0.0);
    LOADING_TIMEOUT.mul_f64(scale.unwrap_or(1.0))
}

/// `UNIVERSE_DESKTOP_SCRIPT`: steps run once the library is up, animations off so each lands in a frame, then the app
/// quits, with status 1 when a step failed; `~` in an action stands for a space. The app runs apart from a running one
/// then, unless started as a service, adopts no scope and sweeps no journal.
#[derive(Debug, Clone, PartialEq)]
pub enum Step {
    Wait(Duration),
    Churn,
    Shot(PathBuf),
    Action(String),
    Size(i32, i32),
    Button(String),
    Has(String),
    Lacks(String),
    Gone(String),
    Exists(PathBuf),
    Reading(PathBuf),
    Focus(String),
    CloseToast,
    Said(PathBuf),
    Answer(String),
    View(String),
    Dialog(String),
    Copy(PathBuf, PathBuf),
    Feed(PathBuf, PathBuf),
    Move(PathBuf, PathBuf),
    Unreadable(String),
}

pub fn from_env() -> Option<Vec<Step>> {
    let text = std::env::var("UNIVERSE_DESKTOP_SCRIPT").ok()?;
    Some(parse(&text))
}

fn parse(text: &str) -> Vec<Step> {
    text.split_whitespace().map(|word| step(word).unwrap_or_else(|| Step::Unreadable(word.into()))).collect()
}

fn step(word: &str) -> Option<Step> {
    let (kind, arg) = word.split_once(':')?;
    match kind {
        "wait" => arg.parse().ok().map(|ms| Step::Wait(Duration::from_millis(ms))),
        "churn" => (arg == "paint").then_some(Step::Churn),
        "shot" => Some(Step::Shot(arg.into())),
        "action" => Some(Step::Action(arg.replace('~', " "))),
        "size" => arg.split_once('x').and_then(|(w, h)| Some(Step::Size(w.parse().ok()?, h.parse().ok()?))),
        "button" => Some(Step::Button(arg.into())),
        "has" => Some(Step::Has(arg.replace('~', " "))),
        "lacks" => Some(Step::Lacks(arg.replace('~', " "))),
        "gone" => Some(Step::Gone(arg.replace('~', " "))),
        "exists" => Some(Step::Exists(arg.into())),
        "reading" => Some(Step::Reading(arg.into())),
        "focus" => Some(Step::Focus(arg.into())),
        "toast" => (arg == "close").then_some(Step::CloseToast),
        "said" => Some(Step::Said(arg.into())),
        "answer" => Some(Step::Answer(arg.into())),
        "view" => Some(Step::View(arg.into())),
        "dialog" => Some(Step::Dialog(arg.into())),
        "copy" => arg.split_once(':').map(|(from, to)| Step::Copy(from.into(), to.into())),
        "feed" => arg.split_once(':').map(|(from, to)| Step::Feed(from.into(), to.into())),
        "move" => arg.split_once(':').map(|(from, to)| Step::Move(from.into(), to.into())),
        _ => None,
    }
}

pub async fn run(window: gtk::Window, steps: Vec<Step>) {
    window.settings().set_gtk_enable_animations(false);
    let mut failed = false;
    let mut writers = Vec::new();
    for step in steps {
        if let Err(e) = run_step(&window, step, &mut writers).await {
            eprintln!("script: {e}");
            failed = true;
        }
    }
    if let Some(failure) = window.application().and_downcast::<crate::app::Application>().and_then(|app| app.failure()) {
        eprintln!("script: the core did not open: {failure}");
        failed = true;
    }
    if failed {
        std::process::exit(1);
    }
    window.application().inspect(|app| app.quit());
}

async fn run_step(window: &gtk::Window, step: Step, writers: &mut Vec<File>) -> Result<(), String> {
    match step {
        Step::Wait(d) => glib::timeout_future(d).await,
        Step::Churn => {
            let clock = window.surface().ok_or("the window has no surface")?.frame_clock();
            let window = window.downgrade();
            clock.connect_closure(
                "after-paint",
                true,
                glib::closure_local!(move |_: gdk::FrameClock| {
                    if let Some(window) = window.upgrade() {
                        window.queue_draw();
                    }
                }),
            );
        }
        Step::Size(w, h) => window.set_default_size(w, h),
        Step::Action(detailed) => {
            drawn(window).await?;
            let (name, target) = gio::Action::parse_detailed_name(&detailed).map_err(|e| format!("{detailed}: {e}"))?;
            if !activate(window.upcast_ref(), &name, target.as_ref()) {
                return Err(format!("no action {name}"));
            }
        }
        Step::Button(action) => {
            let started = std::time::Instant::now();
            let button = loop {
                until(|| loading(window.upcast_ref()).is_none().then(|| button(window, &action, None)).flatten())
                    .await
                    .ok_or_else(|| format!("no visible button for {action}"))?;
                drawn(window).await?;
                // A page rebuilt while the frames drew replaced its rows: the button found before sits outside the window, disabled.
                match button(window, &action, None) {
                    Some(found) if found.is_sensitive() => break found,
                    Some(_) if started.elapsed() >= loading_timeout() => return Err(format!("button for {action} is disabled")),
                    _ => {}
                }
            };
            button.emit_clicked();
        }
        Step::Has(detailed) => {
            let (name, target) = gio::Action::parse_detailed_name(&detailed).map_err(|e| format!("{detailed}: {e}"))?;
            until(|| actionable(window, &name, target.as_ref()).filter(|b| b.is_sensitive()))
                .await
                .ok_or_else(|| format!("no visible button that can run {detailed}"))?;
            println!("has: {detailed}");
        }
        Step::Lacks(detailed) => {
            let (name, target) = gio::Action::parse_detailed_name(&detailed).map_err(|e| format!("{detailed}: {e}"))?;
            drawn(window).await?;
            if actionable(window, &name, target.as_ref()).is_some_and(|b| b.is_sensitive()) {
                return Err(format!("a visible button can run {detailed}"));
            }
            println!("lacks: {detailed}");
        }
        Step::Gone(detailed) => {
            let (name, target) = gio::Action::parse_detailed_name(&detailed).map_err(|e| format!("{detailed}: {e}"))?;
            drawn(window).await?;
            until(|| actionable(window, &name, target.as_ref()).filter(|b| b.is_sensitive()).is_none().then_some(()))
                .await
                .ok_or_else(|| format!("a visible button can still run {detailed}"))?;
            println!("gone: {detailed}");
        }
        Step::Exists(path) => {
            until(|| path.exists().then_some(())).await.ok_or_else(|| format!("no file {}", path.display()))?;
        }
        Step::Reading(fifo) => {
            let writer = until(|| std::fs::OpenOptions::new().write(true).custom_flags(O_NONBLOCK).open(&fifo).ok())
                .await
                .ok_or_else(|| format!("nothing reads {}", fifo.display()))?;
            writers.push(writer);
        }
        Step::Focus(kind) => {
            let on = |widget: &gtk::Widget| {
                let card = |w: &gtk::Widget| w.type_().name() == "UniverseGameCard";
                std::iter::successors(Some(widget.clone()), |w| w.parent()).any(|w| card(&w)) || widget.first_child().is_some_and(|c| card(&c))
            };
            if kind != "game" {
                return Err(format!("no focus step reads {kind:?}"));
            }
            until(|| gtk::prelude::GtkWindowExt::focus(window).filter(on))
                .await
                .ok_or_else(|| format!("no game has the focus, it is on {:?}", gtk::prelude::GtkWindowExt::focus(window).map(|w| w.type_().name())))?;
            println!("focus: {kind}");
        }
        Step::CloseToast => {
            let close = until(|| {
                widgets(window.upcast_ref())
                    .into_iter()
                    .filter(|widget| widget.type_().name() == "AdwToastWidget")
                    .find_map(|toast| widgets(&toast).into_iter().rev().find_map(|widget| widget.downcast::<gtk::Button>().ok()))
            })
            .await
            .ok_or("no toast shown")?;
            drawn(window).await?;
            close.emit_clicked();
            println!("toast: close");
        }
        Step::Said(path) => {
            let words = std::fs::read_to_string(&path).map_err(|e| format!("{}: {e}", path.display()))?;
            let words = words.trim();
            let title = until(|| {
                widgets(window.upcast_ref())
                    .into_iter()
                    .filter(|widget| widget.type_().name() == "AdwToastWidget")
                    .flat_map(|toast| widgets(&toast))
                    .filter_map(|widget| widget.downcast::<gtk::Label>().ok())
                    .find(|label| label.text() == words)
            })
            .await
            .ok_or_else(|| format!("no toast says {words:?}"))?;
            drawn(window).await?;
            if title.layout().is_ellipsized() {
                return Err(format!("the toast cuts {words:?}"));
            }
            println!("said: {}", path.display());
        }
        Step::Answer(response) => {
            let dialog = until(|| {
                widgets(window.upcast_ref()).into_iter().find_map(|widget| widget.downcast::<adw::AlertDialog>().ok().filter(|d| d.has_response(&response)))
            })
            .await
            .ok_or_else(|| format!("no visible dialog answers {response}"))?;
            drawn(window).await?;
            dialog.emit_by_name_with_details::<()>("response", glib::Quark::from_str(&response), &[&response]);
            dialog.close();
            println!("answer: {response}");
        }
        Step::View(name) => {
            until(|| {
                (loading(window.upcast_ref()).is_none()
                    && widgets(window.upcast_ref())
                        .iter()
                        .any(|widget| widget.downcast_ref::<adw::ViewStack>().is_some_and(|stack| stack.visible_child_name().as_deref() == Some(&name))))
                .then_some(())
            })
            .await
            .ok_or_else(|| format!("no visible view {name} after {} s", loading_timeout().as_secs()))?;
            println!("view: {name}");
        }
        Step::Dialog(response) => {
            let started = std::time::Instant::now();
            loop {
                if widgets(window.upcast_ref())
                    .iter()
                    .any(|widget| widget.downcast_ref::<adw::AlertDialog>().is_some_and(|dialog| dialog.default_response().as_deref() == Some(&response)))
                {
                    println!("dialog: {response}");
                    break;
                }
                if started.elapsed() >= loading_timeout() {
                    return Err(format!("no visible dialog with response {response}"));
                }
                glib::timeout_future(Duration::from_millis(50)).await;
            }
        }
        Step::Copy(from, to) => {
            // Renamed into place: writing into a FIFO there would feed whoever is stuck reading it.
            let part = to.with_extension("part");
            std::fs::copy(&from, &part).and_then(|_| std::fs::rename(&part, &to)).map_err(|e| format!("copy {} to {}: {e}", from.display(), to.display()))?;
        }
        Step::Feed(from, to) => {
            let inode = |m: std::io::Result<std::fs::Metadata>| m.ok().map(|m| (m.dev(), m.ino()));
            let target = inode(std::fs::metadata(&to));
            if let Some(held) = writers.iter().position(|w| inode(w.metadata()) == target) {
                // Dropped once written: its reader then sees the end.
                let mut writer = writers.swap_remove(held);
                return std::fs::read(&from).and_then(|text| writer.write_all(&text)).map_err(|e| format!("feed {}: {e}", to.display()));
            }
            let (tx, rx) = tokio::sync::oneshot::channel();
            let target = to.clone();
            // Opening a FIFO to write waits for its reader, so off the main loop.
            std::thread::spawn(move || {
                let _ = tx.send(std::fs::read(&from).and_then(|text| std::fs::write(&target, text)));
            });
            match glib::future_with_timeout(loading_timeout(), rx).await {
                Ok(Ok(Ok(()))) => {}
                Ok(Ok(Err(e))) => return Err(format!("feed {}: {e}", to.display())),
                _ => return Err(format!("nothing read {} in {} s", to.display(), loading_timeout().as_secs())),
            }
        }
        Step::Move(from, to) => std::fs::rename(&from, &to).map_err(|e| format!("move {} to {}: {e}", from.display(), to.display()))?,
        Step::Shot(path) => {
            loaded(window).await?;
            drawn(window).await?;
            shot(window, &path).await.map_err(|e| format!("shot {}: {e}", path.display()))?;
            println!("shot: {}", path.display());
        }
        Step::Unreadable(word) => return Err(format!("no step reads {word:?}")),
    }
    Ok(())
}

/// `found` polled until it gives something or `loading_timeout()` passes.
async fn until<T>(found: impl Fn() -> Option<T>) -> Option<T> {
    let started = std::time::Instant::now();
    loop {
        if let Some(found) = found() {
            return Some(found);
        }
        if started.elapsed() >= loading_timeout() {
            return None;
        }
        glib::timeout_future(Duration::from_millis(50)).await;
    }
}

fn button(window: &gtk::Window, action: &str, target: Option<&glib::Variant>) -> Option<gtk::Button> {
    widgets(window.upcast_ref())
        .into_iter()
        .filter_map(|widget| widget.downcast::<gtk::Button>().ok())
        .find(|button| button.action_name().as_deref() == Some(action) && (target.is_none() || button.action_target_value().as_ref() == target))
}

/// A shown control that runs the action: a button, or a row that activates it.
fn actionable(window: &gtk::Window, action: &str, target: Option<&glib::Variant>) -> Option<gtk::Widget> {
    widgets(window.upcast_ref()).into_iter().find(|widget| {
        widget.is_mapped()
            && widget
                .dynamic_cast_ref::<gtk::Actionable>()
                .is_some_and(|a| a.action_name().as_deref() == Some(action) && (target.is_none() || a.action_target_value().as_ref() == target))
    })
}

async fn drawn(window: &gtk::Window) -> Result<(), String> {
    let (tx, rx) = tokio::sync::oneshot::channel();
    let tx = std::cell::Cell::new(Some(tx));
    let ticks = std::cell::Cell::new(0);
    // A tick runs before its frame's layout and paint, which are over by the time the receiver wakes.
    window.add_tick_callback(move |_, _| {
        ticks.set(ticks.get() + 1);
        if ticks.get() < SETTLE_FRAMES {
            return glib::ControlFlow::Continue;
        }
        if let Some(tx) = tx.take() {
            let _ = tx.send(());
        }
        glib::ControlFlow::Break
    });
    glib::future_with_timeout(FRAME_TIMEOUT, rx).await.map(drop).map_err(|_| format!("the window drew no frames in {} s", FRAME_TIMEOUT.as_secs()))
}

async fn loaded(window: &gtk::Window) -> Result<(), String> {
    let started = std::time::Instant::now();
    loop {
        let Some(stack) = loading(window.upcast_ref()) else { return Ok(()) };
        if started.elapsed() >= loading_timeout() {
            let owner = std::iter::successors(stack.parent(), |w| w.parent()).find(|w| w.type_().name().starts_with("Universe"));
            let owner = owner.map_or_else(|| "the window".to_string(), |w| w.type_().name().to_string());
            return Err(format!("{owner} still loading after {} s", loading_timeout().as_secs()));
        }
        glib::timeout_future(Duration::from_millis(50)).await;
    }
}

fn loading(root: &gtk::Widget) -> Option<adw::ViewStack> {
    let mut widgets = vec![root.clone()];
    while let Some(widget) = widgets.pop() {
        if let Some(stack) = widget.downcast_ref::<adw::ViewStack>().filter(|s| s.visible_child_name().as_deref() == Some("loading")) {
            return Some(stack.clone());
        }
        let mut child = widget.first_child();
        while let Some(c) = child {
            child = c.next_sibling();
            if c.is_mapped() {
                widgets.push(c);
            }
        }
    }
    None
}

fn widgets(root: &gtk::Widget) -> Vec<gtk::Widget> {
    let mut widgets = vec![root.clone()];
    let mut index = 0;
    while index < widgets.len() {
        let mut child = widgets[index].first_child();
        while let Some(widget) = child {
            child = widget.next_sibling();
            if widget.is_mapped() {
                widgets.push(widget);
            }
        }
        index += 1;
    }
    widgets
}

/// Runs the action from the first widget on screen that reaches it: a page's own group (`store.`, a grid's `list.`) sits
/// below the window.
fn activate(root: &gtk::Widget, name: &str, target: Option<&glib::Variant>) -> bool {
    let mut widgets = vec![root.clone()];
    while let Some(widget) = widgets.pop() {
        if widget.activate_action(name, target).is_ok() {
            return true;
        }
        let mut child = widget.last_child();
        while let Some(c) = child {
            child = c.prev_sibling();
            if c.is_mapped() {
                widgets.push(c);
            }
        }
    }
    false
}

/// The window's render node as its frame clock has just painted it: a draw queued after a paint drops the node GTK keeps
/// for the widget, and a paintable made then holds nothing.
async fn painted(widget: &gtk::Widget) -> Result<gsk::RenderNode, String> {
    let clock = widget.native().and_then(|n| n.surface()).map(|s| s.frame_clock()).ok_or("the window has no frame clock")?;
    let (tx, rx) = tokio::sync::oneshot::channel();
    let tx = std::cell::Cell::new(Some(tx));
    let window = widget.clone();
    let handler = clock.connect_after_paint(move |_| {
        let paintable = gtk::WidgetPaintable::new(Some(&window));
        let snapshot = gtk::Snapshot::new();
        paintable.snapshot(&snapshot, f64::from(window.width()), f64::from(window.height()));
        match snapshot.to_node() {
            Some(node) => {
                if let Some(tx) = tx.take() {
                    let _ = tx.send(node);
                }
            }
            None => window.queue_draw(),
        }
    });
    widget.queue_draw();
    let node = glib::future_with_timeout(FRAME_TIMEOUT, rx).await;
    clock.disconnect(handler);
    node.map_err(|_| format!("nothing was drawn in {} s", FRAME_TIMEOUT.as_secs()))?.map_err(|_| "the window drew nothing".to_string())
}

async fn shot(widget: &impl IsA<gtk::Widget>, path: &Path) -> Result<(), String> {
    let widget = widget.as_ref();
    let node = painted(widget).await?;
    let renderer = widget.native().and_then(|n| n.renderer()).ok_or("the window has no renderer")?;
    let texture: gdk::Texture = renderer.render_texture(node, None);
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    }
    texture.save_to_png(path).map_err(|e| e.to_string())?;
    let stride = texture.width() as usize * 4;
    let mut pixels = vec![0; stride * texture.height() as usize];
    texture.download(&mut pixels, stride);
    if one_colour(&pixels) {
        return Err("blank: every pixel is the same".into());
    }
    Ok(())
}

fn one_colour(pixels: &[u8]) -> bool {
    let (pixels, _) = pixels.as_chunks::<4>();
    pixels.first().is_none_or(|first| pixels.iter().all(|p| p == first))
}
