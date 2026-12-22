use std::collections::{BTreeMap, BTreeSet};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::Arc;
use std::time::{Duration, Instant};

use evdev::{Device, EventSummary, EventType, InputEvent, KeyCode};
use futures_util::{Stream, StreamExt};
use tokio::io::unix::AsyncFd;
use tokio::io::AsyncBufReadExt;
use tokio::sync::{mpsc, Mutex};

use super::engine::{Binding, Engine, Fire};
use super::keys::{self, Source};
use super::light::{self, Light, Lightbar};
use super::volume::{self, Change, Level};
use super::{axis_roles, detect_family, detect_family_on, resolve_slots, sdl_axis, sdl_element, shown_pads, steam_copy, ControllerConfig, Family};
use crate::core::Core;
use crate::paths;

const BTN_GAMEPAD: u16 = 0x130;
const SCAN_EVERY: Duration = Duration::from_secs(2);
const COMBO_HOLD: Duration = Duration::from_millis(40);
const LEARN_TIMEOUT: Duration = Duration::from_secs(30);

#[derive(Debug, Clone, Copy, Default)]
pub struct WatchOptions {
    pub json: bool,
    pub wait: bool,
}

#[derive(Clone, Copy)]
struct Out {
    json: bool,
}

impl Out {
    /// A closed stdout means the launcher is gone; the watcher goes with it.
    fn emit(&self, v: serde_json::Value) -> bool {
        if self.json {
            let mut o = std::io::stdout().lock();
            writeln!(o, "{v}").and_then(|_| o.flush()).is_ok()
        } else {
            tracing::info!("{v}");
            true
        }
    }
}

/// Where the pads' event nodes are: `/dev/input`, or `UNIVERSE_INPUT_DIR` for a test handing the watcher nodes of its own.
fn input_dir() -> PathBuf {
    std::env::var_os("UNIVERSE_INPUT_DIR").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("/dev/input"))
}

/// `/sys`, or `UNIVERSE_SYSFS_DIR` for a test handing the watcher a tree of its own.
pub fn sysfs_dir() -> PathBuf {
    std::env::var_os("UNIVERSE_SYSFS_DIR").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("/sys"))
}

pub fn lock_path() -> PathBuf {
    paths::runtime_dir().join("controller.lock")
}

/// The sysfs device of the pad a button was last pressed on, the one its evdev and SDL's hidraw nodes hang off: the controls module's player 1.
pub fn active_pad_path() -> PathBuf {
    paths::runtime_dir().join("active-pad")
}

fn device_of(sysfs: &Path, event: &Path) -> Option<PathBuf> {
    std::fs::canonicalize(sysfs.join("class/input").join(event.file_name()?).join("device/device")).ok()
}

fn record_active(path: &Path, device: &Path) -> std::io::Result<()> {
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, format!("{}\n", device.display()))?;
    std::fs::rename(tmp, path)
}

/// Another watcher has the pads: a launcher's own, which answers HOME itself.
pub fn lock_held() -> bool {
    let file = std::fs::OpenOptions::new().create(true).truncate(false).write(true).open(lock_path());
    file.is_ok_and(|f| matches!(f.try_lock(), Err(std::fs::TryLockError::WouldBlock)))
}

async fn take_lock(wait: bool, out: &Out) -> crate::Result<Option<std::fs::File>> {
    let path = lock_path();
    if let Some(p) = path.parent() {
        std::fs::create_dir_all(p)?;
    }
    let file = std::fs::OpenOptions::new().create(true).truncate(false).write(true).open(&path)?;
    match file.try_lock() {
        Ok(()) => return Ok(Some(file)),
        Err(std::fs::TryLockError::WouldBlock) => {}
        Err(std::fs::TryLockError::Error(e)) => return Err(e.into()),
    }
    if !wait {
        return Ok(None);
    }
    out.emit(serde_json::json!({"event": "waiting"}));
    let file = tokio::task::spawn_blocking(move || file.lock().map(|()| file)).await.map_err(|e| crate::Error::Io(e.to_string()))??;
    Ok(Some(file))
}

/// The stop macro's cue; a frontend's test asks for longer.
const RUMBLE_MS: u16 = 180;
const RUMBLE_MAX_MS: u16 = 2000;

enum PadCmd {
    Rumble(u16),
    Close,
}

#[derive(Clone)]
enum Learn {
    Slot(String),
    Axis(AxisLearn),
}

/// A stick or trigger held past `LEARN_THROW` this long is meant; the swing back of a stick just let go is over well before.
const AXIS_HOLD: Duration = Duration::from_millis(150);

/// An axis role being learned: the axes thrown right now with when each left rest, the most thrown of those held long enough
/// answering. `except` names the axes the caller has already placed (the walk's other stick), which do not answer.
#[derive(Clone, Debug)]
struct AxisLearn {
    role: String,
    except: BTreeSet<u16>,
    held: BTreeMap<u16, (Instant, String, f64)>,
}

impl AxisLearn {
    fn observe(&mut self, code: u16, thrown: Option<(String, f64)>, now: Instant) {
        if self.except.contains(&code) {
            return;
        }
        match thrown {
            Some((name, v)) => {
                let since = self.held.get(&code).map(|h| h.0).unwrap_or(now);
                self.held.insert(code, (since, name, v));
            }
            None => {
                self.held.remove(&code);
            }
        }
    }

    /// When the earliest held axis has been held long enough.
    fn due(&self) -> Option<Instant> {
        self.held.values().map(|(since, _, _)| *since + AXIS_HOLD).min()
    }

    /// The axis to take at `now`: the furthest thrown of those held long enough.
    fn settled(&self, now: Instant) -> Option<String> {
        self.held
            .values()
            .filter(|(since, _, _)| now.duration_since(*since) >= AXIS_HOLD)
            .max_by(|a, b| a.2.abs().total_cmp(&b.2.abs()))
            .map(|(_, name, _)| name.clone())
    }
}

enum DevEvent {
    Input(String, InputEvent),
    Battery(String, u8, bool),
    Gone(String),
}

struct Pad {
    id: String,
    path: PathBuf,
    name: String,
    family: &'static Family,
    bus: String,
    vendor: u16,
    product: u16,
    keys: Vec<u16>,
    axes: Vec<u16>,
    ranges: BTreeMap<u16, (i32, i32)>,
    roles: BTreeMap<u16, (&'static str, bool)>,
    slots: BTreeMap<String, Option<Source>>,
    by_source: BTreeMap<Source, String>,
    bindings: BTreeMap<String, Binding>,
    /// `[controller.layout]` for its family, empty when its print decides
    layout: String,
    ask: Option<super::AskButton>,
    axis_down: BTreeSet<(u16, bool)>,
    thrown: BTreeSet<u16>,
    axis_last: BTreeMap<&'static str, i32>,
    battery: Option<(u8, bool)>,
    rumble: bool,
    lightbar: Option<Lightbar>,
    /// the pad's key in `[controller.light]`
    light_key: Option<String>,
    saved_light: Option<Light>,
    /// BlueZ's address for the pad on Bluetooth, empty on a cable
    address: String,
    cmd: mpsc::Sender<PadCmd>,
}

const EIGHTBITDO: u16 = 0x2dc8;

/// An 8BitDo's charge, from its own HID report (the kernel keeps no power supply for it): byte 14 is the percent under a charging bit.
fn battery_of(vendor: u16, report: &[u8]) -> Option<(u8, bool)> {
    if vendor != EIGHTBITDO || report.len() < 15 || !matches!(report[0], 1 | 3 | 4) {
        return None;
    }
    let level = (report[14] & 0x7f).min(100);
    Some((level, report[14] & 0x80 != 0 || level == 100))
}

/// The lightbar of the pad whose event node is `event`; None for a pad hid-playstation does not drive.
pub fn lightbar_of(sysfs: &Path, event: &Path) -> Option<Lightbar> {
    light::find(&device_of(sysfs, event)?)
}

/// The kernel's uniq of the pad whose event node is `event`: a Bluetooth pad's address, a DualSense's over its cable too.
pub fn uniq_of(sysfs: &Path, event: &Path) -> String {
    let Some(name) = event.file_name() else { return String::new() };
    std::fs::read_to_string(sysfs.join("class/input").join(name).join("device/uniq")).map(|u| u.trim().to_string()).unwrap_or_default()
}

/// The hidraw nodes of the HID device an evdev node hangs off; none for a pad no HID driver reads (xpad's).
pub fn hidraw_nodes(sysfs: &Path, event: &Path) -> Vec<PathBuf> {
    let Some(dir) = device_of(sysfs, event) else { return vec![] };
    let mut nodes: Vec<PathBuf> =
        std::fs::read_dir(dir.join("hidraw")).into_iter().flatten().flatten().map(|e| Path::new("/dev").join(e.file_name())).collect();
    nodes.sort();
    nodes
}

/// The hidraw node of the HID device an evdev node hangs off, opened for reading without blocking; none for a pad without one or one out of reach.
fn hidraw_of(path: &Path, vendor: u16) -> Option<AsyncFd<std::fs::File>> {
    if vendor != EIGHTBITDO {
        return None;
    }
    let node = hidraw_nodes(&sysfs_dir(), path).into_iter().next()?;
    let fd = rustix::fs::open(node, rustix::fs::OFlags::RDONLY | rustix::fs::OFlags::NONBLOCK, rustix::fs::Mode::empty()).ok()?;
    // SAFETY: the File moves into the AsyncFd, so it stays open for its whole life.
    unsafe { AsyncFd::register(std::fs::File::from(fd)) }.ok()
}

const BLUEZ_BATTERY: &str = "org.bluez.Battery1";

fn percent_of(v: Option<&zbus::Variant<'_>>) -> Option<u8> {
    v.and_then(|v| u8::try_from(v).ok()).map(|p| p.min(100))
}

/// A Bluetooth pad's charge as BlueZ reads it off the pad's GATT Battery Service, which a pad in BLE mode (an Xbox's) carries
/// instead of the HID battery report the kernel would keep a supply for: the percent now, then each change, the service
/// turning up after the pad included. None for a pad BlueZ does not list.
async fn bluez_battery(address: &str) -> Option<Pin<Box<dyn Stream<Item = u8> + Send>>> {
    let conn = zbus::Connection::system().await.ok()?;
    let manager = zbus::fdo::ObjectManagerProxy::builder(&conn).destination("org.bluez").path("/").build().await.ok()?;
    let (path, ifaces) = manager.get_managed_objects().await.ok()?.into_iter().find(|(_, ifaces)| {
        ifaces
            .get("org.bluez.Device1")
            .and_then(|d| d.get("Address"))
            .and_then(|v| <&str>::try_from(&**v).ok())
            .is_some_and(|a| a.eq_ignore_ascii_case(address))
    })?;
    let now = ifaces.get(BLUEZ_BATTERY).and_then(|b| percent_of(b.get("Percentage").map(|v| &**v)));
    let props = zbus::fdo::PropertiesProxy::builder(&conn).destination("org.bluez").path(path.clone()).build().await.ok()?;
    let changed = props.receive_properties_changed().await.ok()?.filter_map(|s| async move {
        let args = s.args().ok()?;
        (args.interface_name == BLUEZ_BATTERY).then(|| percent_of(args.changed_properties.get("Percentage"))).flatten()
    });
    let added = manager.receive_interfaces_added().await.ok()?.filter_map(move |s| {
        let path = path.clone();
        async move {
            let args = s.args().ok()?;
            (args.object_path == *path).then(|| percent_of(args.interfaces_and_properties.get(BLUEZ_BATTERY)?.get("Percentage"))).flatten()
        }
    });
    Some(Box::pin(futures_util::stream::iter(now).chain(futures_util::stream::select(changed, added))))
}

async fn next_report(hid: &mut Option<AsyncFd<std::fs::File>>) -> Vec<u8> {
    loop {
        let Some(fd) = hid.as_mut() else {
            std::future::pending::<()>().await;
            unreachable!()
        };
        let Ok(mut guard) = fd.readable_mut().await else {
            *hid = None;
            continue;
        };
        let mut buf = [0u8; 64];
        match guard.try_io(|inner| rustix::io::read(inner.get_ref(), &mut buf).map_err(std::io::Error::from)) {
            Ok(Ok(n)) => return buf[..n].to_vec(),
            Ok(Err(_)) => *hid = None,
            Err(_) => {}
        }
    }
}

fn axis_value(name: &str, value: i32, (min, max): (i32, i32)) -> f64 {
    let span = f64::from(max) - f64::from(min);
    if span <= 0.0 {
        return 0.0;
    }
    let v = if name == "lt" || name == "rt" {
        (f64::from(value) - f64::from(min)) / span
    } else {
        (f64::from(value) - (f64::from(min) + f64::from(max)) / 2.0) / (span / 2.0)
    };
    v.clamp(-1.0, 1.0)
}

/// A stick past 40% of its throw from rest, a trigger past 40% of its pull: what a learn takes as meant.
const LEARN_THROW: f64 = 0.4;

impl Pad {
    fn resolve(&mut self, cfg: &ControllerConfig) {
        self.slots = resolve_slots(cfg, self.family, &self.keys, &self.axes);
        self.roles = axis_roles(cfg, self.family, &self.axes);
        self.by_source = self.slots.iter().filter_map(|(s, src)| src.map(|src| (src, s.clone()))).collect();
        self.bindings = self.slots.keys().map(|s| (s.clone(), Binding::of(&cfg.macros_for(self.family.id, s)))).collect();
        self.ask = cfg.ask_button(self.family, |s| self.slots.get(s).is_some_and(|src| src.is_some()));
        self.saved_light = self.light_key.as_ref().and_then(|k| cfg.light.get(k)).and_then(|t| Light::parse_stored(t));
        self.layout = cfg.layout.get(self.family.id).filter(|l| super::LAYOUTS.contains(&l.as_str())).cloned().unwrap_or_default();
    }

    /// The axis as the page reads it: -1..1 for a stick, 0..1 for a trigger, a backwards axis turned round.
    fn axis_read(&self, code: u16, value: i32) -> Option<(&'static str, f64)> {
        let (name, backwards) = *self.roles.get(&code)?;
        let range = self.ranges.get(&code).copied().unwrap_or((-1, 1));
        let v = axis_value(name, value, range);
        Some((name, if backwards && !matches!(name, "lt" | "rt") { -v } else { v }))
    }

    fn axis_sample(&mut self, code: u16, value: i32) -> Option<serde_json::Value> {
        let (name, v) = self.axis_read(code, value)?;
        let q = (v * 100.0).round() as i32;
        (self.axis_last.insert(name, q) != Some(q)).then(|| serde_json::json!({"event": "axis", "id": self.id, "axis": name, "value": f64::from(q) / 100.0}))
    }

    /// An axis thrown past `LEARN_THROW` off its rest, as a learn names it (`ABS_Z` thrown the way asked, `ABS_Z-` the other way)
    /// and how far.
    fn axis_thrown(&self, code: u16, value: i32) -> Option<(String, f64)> {
        if (16..=23).contains(&code) {
            return None;
        }
        let (min, max) = self.ranges.get(&code).copied().unwrap_or((-1, 1));
        let trigger_like = min >= 0 && self.roles.get(&code).is_some_and(|(r, _)| matches!(*r, "lt" | "rt"));
        let v = axis_value(if trigger_like { "lt" } else { "lx" }, value, (min, max));
        (v.abs() > LEARN_THROW).then(|| (format!("{:?}{}", evdev::AbsoluteAxisCode(code), if v < 0.0 { "-" } else { "" }), v))
    }

    /// The throw a trigger learn takes: the moment it leaves rest, not every report of a pull still on from the last step.
    fn axis_newly_thrown(&mut self, code: u16, value: i32) -> Option<String> {
        let Some((name, _)) = self.axis_thrown(code, value) else {
            self.thrown.remove(&code);
            return None;
        };
        self.thrown.insert(code).then_some(name)
    }

    /// Whether a press of `source` is what a learn of `slot` asked for: any button, any axis but a trigger's, which answers its own
    /// slot only. A DualSense clicks L2 as the pull starts and crosses the threshold reports later; bound to R2 by an earlier mistake,
    /// the pull would take R2 again.
    fn answers(&self, source: Source, slot: &str) -> bool {
        match source {
            Source::Key(_) => true,
            Source::Axis { code, .. } => match self.roles.get(&code) {
                Some((role, _)) if matches!(*role, "lt" | "rt") => *role == slot,
                _ => true,
            },
        }
    }

    /// An axis nobody owns is read only while a trigger is learned, so its press state may be stale; a bound one's is live and stays.
    fn forget_stale_axes(&mut self) {
        let owned: BTreeSet<u16> = self.by_source.keys().filter_map(|s| if let Source::Axis { code, .. } = s { Some(*code) } else { None }).collect();
        self.axis_down.retain(|(code, _)| (16..=17).contains(code) || owned.contains(code));
    }

    fn json(&self) -> serde_json::Value {
        let axes: serde_json::Map<String, serde_json::Value> = self
            .roles
            .iter()
            .map(|(code, (role, backwards))| {
                ((*role).to_string(), serde_json::json!(format!("{:?}{}", evdev::AbsoluteAxisCode(*code), if *backwards { "-" } else { "" })))
            })
            .collect();
        let sdl: serde_json::Map<String, serde_json::Value> =
            self.slots.iter().filter_map(|(s, src)| src.map(|src| (s.clone(), serde_json::json!(sdl_element(&src, &self.keys, &self.axes))))).collect();
        let sdl_axes: serde_json::Map<String, serde_json::Value> = self
            .roles
            .iter()
            .filter_map(|(code, (role, backwards))| {
                sdl_axis(*code, &self.axes).map(|a| ((*role).to_string(), serde_json::json!(format!("{a}{}", if *backwards { "~" } else { "" }))))
            })
            .collect();
        serde_json::json!({
            "event": "device", "id": self.id, "name": self.name, "family": self.family.id, "family_name": self.family.name, "bus": self.bus,
            "vendor": self.vendor, "product": self.product, "slots": slots_json(&self.slots), "axes": axes, "sdl": sdl, "sdl_axes": sdl_axes,
            "layout": self.layout, "printed_layout": self.family.printed_layout(), "address": self.address,
            "battery": self.battery.map(|(percent, charging)| serde_json::json!({"percent": percent, "charging": charging})),
            "rumble": self.rumble,
            "light": self.light_json(),
            "ask": self.ask.as_ref().map(|a| serde_json::json!({"slot": a.slot, "trigger": a.trigger, "chosen": a.chosen})),
        })
    }

    /// null for a pad without a lightbar; else the colour and brightness it shows (the saved ones, else what it reports now)
    fn light_json(&self) -> serde_json::Value {
        let Some(bar) = &self.lightbar else { return serde_json::Value::Null };
        let shown = self.saved_light.or_else(|| bar.read());
        serde_json::json!({
            "writable": bar.writable(),
            "saved": self.saved_light.is_some(),
            "can_save": self.light_key.is_some(),
            "color": shown.map(|l| l.hex()),
            "brightness": shown.map(|l| l.percent),
        })
    }

    /// The saved light put on the pad again: a pad starts at its own colour on every connect.
    fn apply_light(&self) {
        let (Some(bar), Some(light)) = (&self.lightbar, self.saved_light) else { return };
        if bar.read() == Some(light) {
            return;
        }
        if let Err(e) = bar.set(light) {
            tracing::warn!("light {}: {e}", self.id);
        }
    }

    fn axis(&mut self, code: u16, value: i32) -> Vec<(Source, bool)> {
        let (min, max) = self.ranges.get(&code).copied().unwrap_or((-1, 1));
        let positive = if min < 0 { value > 0 } else { value > (min + max) / 2 };
        let negative = min < 0 && value < 0;
        let mut out = vec![];
        for (dir, down) in [(true, positive), (false, negative)] {
            let key = (code, dir);
            if down != self.axis_down.contains(&key) {
                if down {
                    self.axis_down.insert(key);
                } else {
                    self.axis_down.remove(&key);
                }
                out.push((Source::Axis { code, positive: dir }, down));
            }
        }
        out
    }
}

const BTN_JOYSTICK: u16 = 0x120;

/// A joystick-mapped device counts only from a known pad maker (a D-input 8BitDo): dongles claiming ID_INPUT_JOYSTICK stay out.
fn is_pad(dev: &Device) -> bool {
    let Some(keys) = dev.supported_keys() else { return false };
    if keys.contains(KeyCode::new(BTN_GAMEPAD)) {
        return true;
    }
    if !keys.contains(KeyCode::new(BTN_JOYSTICK)) {
        return false;
    }
    let id = dev.input_id();
    detect_family(id.vendor(), id.product(), dev.name().unwrap_or(""), &[]).id != "generic"
}

fn bus_name(dev: &Device) -> String {
    format!("{}", dev.input_id().bus_type()).to_lowercase()
}

struct Caps {
    name: String,
    family: &'static Family,
    vendor: u16,
    product: u16,
    keys: Vec<u16>,
    axes: Vec<u16>,
    ranges: BTreeMap<u16, (i32, i32)>,
    /// the kernel's uniq: a Bluetooth pad's address
    uniq: String,
    rumble: bool,
}

fn rumbles(dev: &Device) -> bool {
    dev.supported_ff().is_some_and(|ff| ff.contains(evdev::FFEffectCode::FF_RUMBLE))
}

fn describe(dev: &Device) -> Caps {
    let name = dev.name().unwrap_or("").to_string();
    let id = dev.input_id();
    let keys: Vec<u16> = dev.supported_keys().map(|k| k.iter().map(|c| c.code()).collect()).unwrap_or_default();
    let family = detect_family_on(crate::deck::model().is_some(), id.vendor(), id.product(), &name, &keys);
    let axes: Vec<u16> = dev.supported_absolute_axes().map(|a| a.iter().map(|c| c.0).collect()).unwrap_or_default();
    let ranges = dev.get_absinfo().map(|it| it.map(|(c, i)| (c.0, (i.minimum(), i.maximum()))).collect()).unwrap_or_default();
    let uniq = dev.unique_name().unwrap_or("").to_string();
    Caps { name, family, vendor: id.vendor(), product: id.product(), keys, axes, ranges, uniq, rumble: rumbles(dev) }
}

fn pad_of(id: String, path: PathBuf, bus: String, c: Caps, cfg: &ControllerConfig, cmd: mpsc::Sender<PadCmd>) -> Pad {
    let light_key = light::key_of(&c.uniq);
    let lightbar = device_of(&sysfs_dir(), &path).and_then(|d| light::find(&d));
    let mut pad = Pad {
        id,
        path,
        name: c.name,
        family: c.family,
        address: if bus == "bluetooth" { c.uniq } else { String::new() },
        bus,
        vendor: c.vendor,
        product: c.product,
        keys: c.keys,
        axes: c.axes,
        ranges: c.ranges,
        roles: BTreeMap::new(),
        slots: BTreeMap::new(),
        by_source: BTreeMap::new(),
        bindings: BTreeMap::new(),
        layout: String::new(),
        ask: None,
        axis_down: BTreeSet::new(),
        thrown: BTreeSet::new(),
        axis_last: BTreeMap::new(),
        battery: None,
        rumble: c.rumble,
        lightbar,
        light_key,
        saved_light: None,
        cmd,
    };
    pad.resolve(cfg);
    pad
}

fn slots_json(slots: &BTreeMap<String, Option<Source>>) -> serde_json::Map<String, serde_json::Value> {
    slots.iter().map(|(s, src)| (s.clone(), serde_json::json!({"code": src.map(|x| x.to_string()), "bound": src.is_some()}))).collect()
}

pub fn readable(path: &Path) -> bool {
    rustix::fs::access(path, rustix::fs::Access::READ_OK).is_ok()
}

pub fn enumerate_json(cfg: &ControllerConfig) -> Vec<serde_json::Value> {
    let pads: Vec<(PathBuf, Device)> = evdev::enumerate().filter(|(_, dev)| is_pad(dev)).collect();
    let ids: Vec<(u16, u16)> = pads.iter().map(|(_, d)| (d.input_id().vendor(), d.input_id().product())).collect();
    let shown = shown_pads(crate::deck::model().is_some(), &ids);
    let mut out = vec![];
    for ((path, dev), shown) in pads.into_iter().zip(shown) {
        if !shown {
            continue;
        }
        let bus = bus_name(&dev);
        let id = path.file_name().map(|f| f.to_string_lossy().to_string()).unwrap_or_default();
        let (ctx, _) = mpsc::channel(1);
        let mut v = pad_of(id, path.clone(), bus, describe(&dev), cfg, ctx).json();
        v["path"] = serde_json::json!(path);
        out.push(v);
    }
    out.sort_by(|a, b| a["id"].as_str().cmp(&b["id"].as_str()));
    out
}

/// A pad as tests/pads keeps it, read off its node: ids, name, keys, axis ranges and rumble, its family's print, the driver bound to the
/// device the node hangs off and the HID report descriptor beneath it. `device` (the sysfs device) is for a module's view to find it by.
fn record_of(id: &str, path: &Path, dev: &Device) -> serde_json::Value {
    let c = describe(dev);
    let input = dev.input_id();
    let abs: serde_json::Map<String, serde_json::Value> = dev
        .get_absinfo()
        .map(|it| it.map(|(code, i)| (format!("{code:?}"), serde_json::json!([i.minimum(), i.maximum(), i.fuzz(), i.flat()]))).collect())
        .unwrap_or_default();
    let device = device_of(&sysfs_dir(), path);
    let driver = device.as_ref().and_then(|d| std::fs::read_link(d.join("driver")).ok()).and_then(|l| l.file_name().map(|f| f.to_string_lossy().into_owned()));
    let descriptor = device.as_ref().and_then(|d| std::fs::read(d.join("report_descriptor")).ok()).filter(|d| !d.is_empty());
    let today = format!("captured on {}", chrono::Local::now().format("%Y-%m-%d"));
    let mut source = serde_json::json!({"evdev": today});
    let mut out = serde_json::json!({
        "id": id,
        "pad": c.family.name,
        "family": c.family.id,
        "bus": bus_name(dev),
        "driver": driver.unwrap_or_default(),
        "print": c.family.slots().take(4).map(|s| (s.id.to_string(), serde_json::json!(s.label))).collect::<serde_json::Map<_, _>>(),
        "evdev": {
            "name": c.name,
            "vendor": format!("{:04x}", input.vendor()),
            "product": format!("{:04x}", input.product()),
            "version": format!("{:04x}", input.version()),
            "keys": c.keys.iter().map(|k| keys::key_name(*k)).collect::<Vec<_>>(),
            "abs": abs,
            "ff": c.rumble,
        },
        "device": device.map(|d| d.to_string_lossy().into_owned()).unwrap_or_default(),
    });
    if let Some(descriptor) = descriptor {
        source["hid"] = serde_json::json!(today);
        out["hid"] = serde_json::json!({"descriptor": descriptor.iter().map(|b| format!("{b:02x}")).collect::<String>()});
    }
    out["source"] = source;
    out
}

/// Every pad `controller ls` shows, recorded as tests/pads keeps one (`record_of`); `id` keeps that one.
pub fn record_json(id: &str) -> Vec<serde_json::Value> {
    let pads: Vec<(PathBuf, Device)> = evdev::enumerate().filter(|(_, dev)| is_pad(dev)).collect();
    let ids: Vec<(u16, u16)> = pads.iter().map(|(_, d)| (d.input_id().vendor(), d.input_id().product())).collect();
    let shown = shown_pads(crate::deck::model().is_some(), &ids);
    let mut out: Vec<serde_json::Value> = pads
        .into_iter()
        .zip(shown)
        .filter(|(_, shown)| *shown)
        .map(|((path, dev), _)| (path.file_name().map(|f| f.to_string_lossy().into_owned()).unwrap_or_default(), path, dev))
        .filter(|(name, _, _)| id.is_empty() || name == id)
        .map(|(name, path, dev)| record_of(&name, &path, &dev))
        .collect();
    out.sort_by(|a, b| a["id"].as_str().cmp(&b["id"].as_str()));
    out
}

/// How long a step of the walk waits for its button before it is skipped.
const WALK_STEP: Duration = Duration::from_secs(10);
/// A stick or trigger past 60% of the travel it has from where it rested: the step's answer.
const WALK_THROW: f64 = 0.6;
const WALK_AXES: [(&str, &str); 6] = [
    ("lx", "push the left stick right"),
    ("ly", "push the left stick down"),
    ("rx", "push the right stick right"),
    ("ry", "push the right stick down"),
    ("lt", "pull the left trigger"),
    ("rt", "pull the right trigger"),
];

/// Each slot of the pad's family pressed in turn, then each stick pushed and trigger pulled: what the pad reports for each, as
/// tests/pads keeps them under `buttons` (slot → `BTN_…` or `ABS_…±`) and `axes` (role → `ABS_…`, `-` when it runs backwards).
/// `ask` names each step (its id, what to do); one left alone for `WALK_STEP` is skipped.
pub async fn walk(path: &Path, ask: impl Fn(&str, &str)) -> crate::Result<(serde_json::Value, serde_json::Value)> {
    let dev = Device::open(path)?;
    let family = describe(&dev).family;
    let ranges: BTreeMap<u16, (i32, i32, i32)> =
        dev.get_absinfo().map(|it| it.map(|(c, i)| (c.0, (i.minimum(), i.maximum(), i.value()))).collect()).unwrap_or_default();
    let mut stream = dev.into_event_stream()?;
    let mut rest: BTreeMap<u16, i32> = ranges.iter().map(|(c, (_, _, v))| (*c, *v)).collect();
    // How far an axis is from where it rested, as a share of the travel it has from there, signed: a centred stick and a trigger at
    // rest both reach 1 at the end of their throw.
    let thrown = |code: u16, value: i32, rest: &BTreeMap<u16, i32>| {
        let (min, max, _) = ranges.get(&code).copied().unwrap_or((-1, 1, 0));
        let at = rest.get(&code).copied().unwrap_or((min + max) / 2);
        f64::from(value - at) / f64::from((at - min).max(max - at).max(1))
    };
    let mut buttons = serde_json::Map::new();
    for slot in family.slots() {
        ask(slot.id, slot.label);
        let mut axis: Option<Source> = None;
        let answer = tokio::time::timeout(WALK_STEP, async {
            loop {
                // A trigger crossing its throw waits a moment for the click at the end of its pull, which a slot is read by first.
                let next = match axis {
                    Some(_) => tokio::time::timeout(Duration::from_millis(300), stream.next_event()).await,
                    None => Ok(stream.next_event().await),
                };
                let Ok(event) = next else { return axis };
                match event.ok()?.destructure() {
                    EventSummary::Key(_, key, 1) => return Some(Source::Key(key.code())),
                    EventSummary::AbsoluteAxis(_, a, v) if (16..=23).contains(&a.0) && v != 0 && axis.is_none() => {
                        return Some(Source::Axis { code: a.0, positive: v > 0 })
                    }
                    EventSummary::AbsoluteAxis(_, a, v) if !(16..=23).contains(&a.0) && axis.is_none() && thrown(a.0, v, &rest).abs() > WALK_THROW / 2.0 => {
                        axis = Some(Source::Axis { code: a.0, positive: thrown(a.0, v, &rest) > 0.0 });
                    }
                    _ => {}
                }
            }
        })
        .await
        .ok()
        .flatten();
        if let Some(source) = answer {
            buttons.insert(slot.id.into(), serde_json::json!(source.to_string()));
        }
        settle(&mut stream, &mut rest).await;
    }
    let mut axes = serde_json::Map::new();
    for (role, what) in WALK_AXES {
        ask(role, what);
        let answer = tokio::time::timeout(WALK_STEP, async {
            loop {
                if let EventSummary::AbsoluteAxis(_, a, v) = stream.next_event().await.ok()?.destructure() {
                    if !(16..=23).contains(&a.0) && thrown(a.0, v, &rest).abs() > WALK_THROW {
                        return Some(format!("{a:?}{}", if thrown(a.0, v, &rest) < 0.0 && !matches!(role, "lt" | "rt") { "-" } else { "" }));
                    }
                }
            }
        })
        .await
        .ok()
        .flatten();
        if let Some(name) = answer {
            axes.insert(role.into(), serde_json::json!(name));
        }
        settle(&mut stream, &mut rest).await;
    }
    Ok((serde_json::Value::Object(buttons), serde_json::Value::Object(axes)))
}

/// Until no key or axis has moved for half a second (two at most): what the last step pressed is let go, and where each axis sits
/// now is its rest.
async fn settle(stream: &mut evdev::EventStream, rest: &mut BTreeMap<u16, i32>) {
    let until = Instant::now() + Duration::from_secs(2);
    let mut moved = Instant::now();
    loop {
        let wait = (moved + Duration::from_millis(500)).min(until).saturating_duration_since(Instant::now());
        let Ok(Ok(event)) = tokio::time::timeout(wait, stream.next_event()).await else { return };
        match event.destructure() {
            EventSummary::AbsoluteAxis(_, a, v) => {
                rest.insert(a.0, v);
                moved = Instant::now();
            }
            EventSummary::Key(..) => moved = Instant::now(),
            _ => {}
        }
    }
}

fn pad_task(
    id: String,
    dev: Device,
    mut hid: Option<AsyncFd<std::fs::File>>,
    address: Option<String>,
    tx: mpsc::Sender<DevEvent>,
    mut cmds: mpsc::Receiver<PadCmd>,
) {
    tokio::spawn(async move {
        let vendor = dev.input_id().vendor();
        let mut stream = match dev.into_event_stream() {
            Ok(s) => s,
            Err(_) => {
                let _ = tx.send(DevEvent::Gone(id)).await;
                return;
            }
        };
        let mut bluez = match address {
            Some(a) => bluez_battery(&a).await,
            None => None,
        }
        .unwrap_or_else(|| Box::pin(futures_util::stream::pending()));
        let mut battery = None;
        // Held while it plays: dropping it erases the effect.
        let mut rumble: Option<evdev::FFEffect> = None;
        let mut rumble_end = tokio::time::Instant::now();
        loop {
            let read = tokio::select! {
                ev = stream.next_event() => match ev {
                    Ok(ev) => { if tx.send(DevEvent::Input(id.clone(), ev)).await.is_err() { return; } continue; }
                    Err(_) => { let _ = tx.send(DevEvent::Gone(id)).await; return; }
                },
                report = next_report(&mut hid) => battery_of(vendor, &report),
                // BlueZ tells no charging state: a pad on the cable reads as draining.
                percent = bluez.next() => match percent { Some(p) => Some((p, false)), None => { bluez = Box::pin(futures_util::stream::pending()); None } },
                cmd = cmds.recv() => match cmd {
                    Some(PadCmd::Rumble(ms)) => {
                        rumble = None;
                        let data = evdev::FFEffectData {
                            direction: 0,
                            trigger: evdev::FFTrigger { button: 0, interval: 0 },
                            replay: evdev::FFReplay { length: ms, delay: 0 },
                            kind: evdev::FFEffectKind::Rumble { strong_magnitude: 0x9000, weak_magnitude: 0x5000 },
                        };
                        if let Ok(mut effect) = stream.device_mut().upload_ff_effect(data) {
                            let _ = effect.play(1);
                            rumble = Some(effect);
                            rumble_end = tokio::time::Instant::now() + Duration::from_millis(u64::from(ms) + 70);
                        }
                        continue;
                    }
                    Some(PadCmd::Close) | None => return,
                },
                () = tokio::time::sleep_until(rumble_end), if rumble.is_some() => { rumble = None; continue; }
            };
            if let Some((percent, charging)) = read.filter(|read| Some(*read) != battery) {
                battery = Some((percent, charging));
                if tx.send(DevEvent::Battery(id.clone(), percent, charging)).await.is_err() {
                    return;
                }
            }
        }
    });
}

struct Typist {
    dev: Option<evdev::uinput::VirtualDevice>,
}

impl Typist {
    /// Opened at start: a compositor takes a moment to pick up a new keyboard, which would swallow the first combo.
    fn device(&mut self) -> Option<&mut evdev::uinput::VirtualDevice> {
        if self.dev.is_none() {
            let mut keys = evdev::AttributeSet::<KeyCode>::new();
            for c in 1..=0xf7u16 {
                keys.insert(KeyCode::new(c));
            }
            match evdev::uinput::VirtualDevice::builder().and_then(|b| b.name(b"Universe controller macros").with_keys(&keys)).and_then(|b| b.build()) {
                Ok(d) => self.dev = Some(d),
                Err(e) => {
                    tracing::warn!("uinput: {e} (is /dev/uinput writable by your user?)");
                    return None;
                }
            }
        }
        self.dev.as_mut()
    }

    fn set(&mut self, codes: &[u16], down: bool) {
        let Some(dev) = self.device() else { return };
        let mut events: Vec<InputEvent> = codes.iter().map(|c| InputEvent::new(EventType::KEY.0, *c, if down { 1 } else { 0 })).collect();
        events.push(InputEvent::new(EventType::SYNCHRONIZATION.0, 0, 0));
        if let Err(e) = dev.emit(&events) {
            tracing::warn!("uinput emit: {e}");
        }
    }
}

struct Watcher {
    core: Arc<Core>,
    cfg: ControllerConfig,
    out: Out,
    engine: Engine,
    pads: BTreeMap<String, Pad>,
    ignored: BTreeSet<PathBuf>,
    /// Steam's copies of a real pad, left closed while one is here
    copies: BTreeSet<PathBuf>,
    tx: mpsc::Sender<DevEvent>,
    typist: Arc<Mutex<Typist>>,
    volume: mpsc::UnboundedSender<(Change, u8)>,
    suspended: bool,
    // Under the dock: the docked presets still fire.
    docked: bool,
    /// The assistant is on: its button asks. One the player picked asks either way.
    ask_on: bool,
    /// An answer is on screen: a tap of the button is the launcher's too.
    ask_shown: bool,
    axes: bool,
    learning: Option<(String, Learn, Instant)>,
    started: Instant,
    config_mtime: Option<std::time::SystemTime>,
    /// The pad `active_pad_path` names.
    active: Option<String>,
}

fn config_mtime() -> Option<std::time::SystemTime> {
    std::fs::metadata(paths::config_file()).and_then(|m| m.modified()).ok()
}

impl Watcher {
    fn now(&self) -> u64 {
        self.started.elapsed().as_millis() as u64
    }

    /// The event nodes passed over in this scan go into `ignored`, named in the return: a node that would not open or is no pad.
    fn scan(&mut self) -> Vec<String> {
        let mut skipped = vec![];
        let Ok(rd) = std::fs::read_dir(input_dir()) else { return skipped };
        let present: BTreeSet<PathBuf> =
            rd.flatten().map(|e| e.path()).filter(|p| p.file_name().map(|f| f.to_string_lossy().starts_with("event")).unwrap_or(false)).collect();
        self.ignored.retain(|p| present.contains(p));
        let gone: Vec<String> = self.pads.values().filter(|p| !present.contains(&p.path) || !readable(&p.path)).map(|p| p.id.clone()).collect();
        for id in gone {
            self.drop_pad(&id);
        }
        let deck = crate::deck::model().is_some();
        if !self.pads.values().any(|p| !steam_copy(deck, (p.vendor, p.product))) {
            self.copies.clear();
        }
        self.copies.retain(|p| present.contains(p));
        let mut fresh = vec![];
        for path in present {
            if self.ignored.contains(&path) || self.copies.contains(&path) || self.pads.values().any(|p| p.path == path) {
                continue;
            }
            let dev = match Device::open(&path) {
                Ok(d) => d,
                Err(e) if e.kind() == std::io::ErrorKind::PermissionDenied => continue,
                Err(_) => {
                    skipped.push(path.file_name().map(|f| f.to_string_lossy().into_owned()).unwrap_or_default());
                    self.ignored.insert(path);
                    continue;
                }
            };
            if !is_pad(&dev) {
                skipped.push(path.file_name().map(|f| f.to_string_lossy().into_owned()).unwrap_or_default());
                self.ignored.insert(path);
                continue;
            }
            fresh.push((path, dev));
        }
        // Steam's copy may come first, even in the same scan as its pad: the pads held and the new ones are weighed together.
        let held: Vec<String> = self.pads.keys().cloned().collect();
        let ids: Vec<(u16, u16)> =
            self.pads.values().map(|p| (p.vendor, p.product)).chain(fresh.iter().map(|(_, d)| (d.input_id().vendor(), d.input_id().product()))).collect();
        let shown = shown_pads(deck, &ids);
        for (id, _) in held.iter().zip(&shown).filter(|(_, s)| !**s) {
            if let Some(path) = self.pads.get(id).map(|p| p.path.clone()) {
                self.drop_pad(id);
                self.copies.insert(path);
            }
        }
        for ((path, dev), shown) in fresh.into_iter().zip(&shown[held.len()..]) {
            if !shown {
                self.copies.insert(path);
                continue;
            }
            let id = path.file_name().map(|f| f.to_string_lossy().to_string()).unwrap_or_default();
            let bus = bus_name(&dev);
            let (ctx, crx) = mpsc::channel(4);
            let hid = hidraw_of(&path, dev.input_id().vendor());
            // A pad read off hidraw (an 8BitDo's) tells its charging state, which BlueZ cannot: it is not asked twice.
            let address = (bus == "bluetooth" && hid.is_none()).then(|| dev.unique_name().map(str::to_string)).flatten();
            let pad = pad_of(id.clone(), path, bus, describe(&dev), &self.cfg, ctx);
            pad.apply_light();
            pad_task(id.clone(), dev, hid, address, self.tx.clone(), crx);
            self.out.emit(pad.json());
            self.pads.insert(id, pad);
        }
        skipped
    }

    /// Every pad (or the one named) closed and opened again, and every node once passed over tried again: a pad left unread
    /// until it is unplugged comes back. Answered with `rescanned`: the pads held now, the nodes passed over again.
    fn rescan(&mut self, id: &str) -> bool {
        if id.is_empty() {
            for held in self.pads.keys().cloned().collect::<Vec<_>>() {
                self.drop_pad(&held);
            }
            self.ignored.clear();
            self.copies.clear();
        } else {
            let path = self.pads.get(id).map(|p| p.path.clone()).unwrap_or_else(|| input_dir().join(id));
            self.drop_pad(id);
            self.ignored.remove(&path);
            self.copies.remove(&path);
        }
        let skipped = self.scan();
        self.out.emit(serde_json::json!({"event": "rescanned", "devices": self.pads.len(), "skipped": skipped}))
    }

    fn note_active(&mut self, id: &str) {
        if self.active.as_deref() == Some(id) {
            return;
        }
        let Some(device) = self.pads.get(id).and_then(|p| device_of(&sysfs_dir(), &p.path)) else { return };
        match record_active(&active_pad_path(), &device) {
            Ok(()) => self.active = Some(id.to_string()),
            Err(e) => tracing::warn!("active pad: {e}"),
        }
    }

    fn battery(&mut self, id: &str, percent: u8, charging: bool) -> bool {
        let Some(pad) = self.pads.get_mut(id) else { return true };
        pad.battery = Some((percent, charging));
        self.out.emit(serde_json::json!({"event": "battery", "id": id, "percent": percent, "charging": charging}))
    }

    fn drop_pad(&mut self, id: &str) {
        if self.active.as_deref() == Some(id) {
            self.active = None;
        }
        if let Some(p) = self.pads.remove(id) {
            let _ = p.cmd.try_send(PadCmd::Close);
            self.engine.forget_device(id);
            self.out.emit(serde_json::json!({"event": "gone", "id": id}));
        }
    }

    async fn reload(&mut self) {
        if let Err(e) = self.core.reload_settings().await {
            tracing::warn!("reload: {e}");
        }
        self.cfg = self.core.config.read().await.controller.clone();
        self.ask_on = self.core.ask_ready().await.on;
        self.config_mtime = config_mtime();
        self.engine.hold_ms = self.cfg.hold_ms;
        for pad in self.pads.values_mut() {
            pad.resolve(&self.cfg);
            pad.apply_light();
            self.out.emit(pad.json());
        }
    }

    async fn input(&mut self, id: String, ev: InputEvent) -> bool {
        let Some(pad) = self.pads.get_mut(&id) else { return true };
        let (transitions, sample): (Vec<(Source, bool)>, Option<serde_json::Value>) = match ev.destructure() {
            EventSummary::Key(_, key, value) => {
                if value == 2 {
                    return true;
                }
                (vec![(Source::Key(key.code()), value != 0)], None)
            }
            EventSummary::AbsoluteAxis(_, axis, value) => {
                let code = axis.0;
                let level = pad.axis_thrown(code, value);
                let thrown = pad.axis_newly_thrown(code, value);
                if let Some((lid, Learn::Axis(learn), _)) = &mut self.learning {
                    if *lid == id {
                        learn.observe(code, level, Instant::now());
                        if !self.settle_axis_learn().await {
                            return false;
                        }
                    }
                }
                let Some(pad) = self.pads.get_mut(&id) else { return true };
                // A trigger being learned takes its axis leaving rest: a pull answers before the click at the end of it.
                if let (Some((lid, Learn::Slot(slot), _)), Some(thrown)) = (self.learning.clone(), thrown) {
                    let positive = !thrown.ends_with('-');
                    let source = Source::Axis { code, positive };
                    let trigger = pad.roles.get(&code).is_some_and(|(r, _)| matches!(*r, "lt" | "rt"));
                    if lid == id && trigger && pad.answers(source, &slot) {
                        let family = pad.family;
                        self.learning = None;
                        pad.axis_down.insert((code, positive));
                        return self.learnt(family, Learn::Slot(slot), &source.to_string()).await;
                    }
                }
                let sample = if self.axes { pad.axis_sample(code, value) } else { None };
                let owned = (16..=17).contains(&code) || pad.by_source.keys().any(|s| matches!(s, Source::Axis { code: c, .. } if *c == code));
                (if owned { pad.axis(code, value) } else { vec![] }, sample)
            }
            _ => return true,
        };
        if let Some(sample) = sample {
            if !self.out.emit(sample) {
                return false;
            }
        }
        if transitions.iter().any(|(_, down)| *down) {
            self.note_active(&id);
        }
        for (source, down) in transitions {
            if let Some((lid, Learn::Slot(slot), _)) = self.learning.clone() {
                if lid == id && down && self.pads[&id].answers(source, &slot) {
                    self.learning = None;
                    let family = self.pads[&id].family;
                    return self.learnt(family, Learn::Slot(slot), &source.to_string()).await;
                }
            }
            let pad = self.pads.get(&id).unwrap();
            let Some(slot) = pad.by_source.get(&source).cloned() else {
                if down && matches!(source, Source::Key(_)) && !self.out.emit(serde_json::json!({"event": "unknown", "id": id, "code": source.to_string()})) {
                    return false;
                }
                continue;
            };
            if !self.out.emit(serde_json::json!({"event": "button", "id": id, "slot": slot, "code": source.to_string(), "pressed": down})) {
                return false;
            }
            let mut binding = pad.bindings.get(&slot).cloned().unwrap_or_default();
            if let Some(ask) = pad.ask.as_ref().filter(|a| a.slot == slot && (self.ask_on || a.chosen) && (self.docked || !self.suspended)) {
                binding = binding.asking(if self.ask_shown { "press" } else { ask.trigger });
            }
            // Suspended, a slot keeps its docked macros under the dock and nothing elsewhere; a release always reaches the engine, so nothing stays held.
            if self.suspended {
                let keep = |m: &super::Macro| self.docked && (m.action == super::ASK || super::preset(&m.action).is_some_and(|p| p.docked));
                binding.press = binding.press.filter(keep);
                binding.hold = binding.hold.filter(keep);
            }
            let now = self.now();
            let fires = if down { self.engine.press(&id, &slot, binding, now) } else { self.engine.release(&id, &slot, now) };
            for f in fires {
                self.fire(f);
            }
        }
        true
    }

    fn axis_learn_due(&self) -> Option<Instant> {
        match &self.learning {
            Some((_, Learn::Axis(learn), _)) => learn.due(),
            _ => None,
        }
    }

    /// An axis learn whose answer has been held long enough is taken.
    async fn settle_axis_learn(&mut self) -> bool {
        let Some((id, Learn::Axis(learn), _)) = &self.learning else { return true };
        let Some(code) = learn.settled(Instant::now()) else { return true };
        let Some(family) = self.pads.get(id).map(|p| p.family) else { return true };
        let Some((_, learn, _)) = self.learning.take() else { return true };
        self.learnt(family, learn, &code).await
    }

    /// What a learn found, written for the family, told, and taken up by every pad of it.
    async fn learnt(&mut self, family: &'static Family, target: Learn, code: &str) -> bool {
        let written = match &target {
            Learn::Slot(slot) => super::learn_code(&self.cfg, family, slot, code)
                .map(|from| serde_json::json!({"event": "learned", "family": family.id, "slot": slot, "code": code, "from": from})),
            Learn::Axis(AxisLearn { role, .. }) => {
                super::learn_axis(family, role, code).map(|()| serde_json::json!({"event": "learned", "family": family.id, "axis": role, "code": code}))
            }
        };
        match written {
            Ok(line) => {
                if !self.out.emit(line) {
                    return false;
                }
                self.reload().await;
            }
            Err(e) => {
                self.out.emit(serde_json::json!({"event": "error", "message": e.to_string()}));
            }
        }
        true
    }

    fn fire(&mut self, f: Fire) {
        let (id, slot, m) = (f.device, f.slot, f.action);
        if matches!(m.action.as_str(), "volume_up" | "volume_down" | "mute" | "mangohud" | "screenshot") && self.core.under_steam() {
            return;
        }
        if m.action == super::ASK {
            self.out.emit(serde_json::json!({"event": "ask", "id": id, "slot": slot, "down": f.trigger != "release"}));
            return;
        }
        self.out.emit(
            serde_json::json!({"event": "macro", "id": id, "slot": slot, "trigger": f.trigger, "action": m.action, "keys": m.keys, "command": m.command}),
        );
        let core = self.core.clone();
        match m.action.as_str() {
            "volume_up" | "volume_down" | "mute" => {
                let change = match m.action.as_str() {
                    "volume_up" => Change::Up,
                    "volume_down" => Change::Down,
                    _ => Change::ToggleMute,
                };
                let _ = self.volume.send((change, self.cfg.volume_step));
            }
            "mangohud" => {
                let out = self.out;
                tokio::spawn(async move {
                    let (shown, error) = match core.set_mangohud(None).await {
                        Ok(shown) => (Some(shown), String::new()),
                        Err(crate::Error::NotFound(_)) => (None, String::new()),
                        Err(crate::Error::Unavailable(why)) => (None, why),
                        Err(e) => (None, format!("MangoHud: {e}")),
                    };
                    if !error.is_empty() {
                        tracing::warn!("mangohud: {error}");
                    }
                    let title = if shown.is_some() { core.current().await.map(|c| c.title).unwrap_or_default() } else { String::new() };
                    out.emit(serde_json::json!({"event": "hud", "shown": shown, "title": title, "error": error}));
                });
            }
            "keys" => {
                let Ok(codes) = keys::parse_combo(&m.keys) else { return };
                let typist = self.typist.clone();
                tokio::spawn(async move {
                    let mut t = typist.lock().await;
                    t.set(&codes, true);
                    tokio::time::sleep(COMBO_HOLD).await;
                    let up: Vec<u16> = codes.iter().rev().copied().collect();
                    t.set(&up, false);
                });
            }
            // The launcher's cue (the flash, the shutter) follows the grab; the path comes once the file is written.
            "screenshot" => {
                let out = self.out;
                tokio::spawn(async move {
                    let grabbed = || {
                        out.emit(serde_json::json!({"event": "screenshot", "phase": "grabbed"}));
                    };
                    let path = core.screenshot_with(grabbed).await.inspect_err(|e| tracing::warn!("screenshot: {e}")).unwrap_or_default();
                    out.emit(serde_json::json!({"event": "screenshot", "path": path}));
                });
            }
            "stop" => {
                if let Some(p) = self.pads.get(&id) {
                    let _ = p.cmd.try_send(PadCmd::Rumble(RUMBLE_MS));
                }
                tokio::spawn(async move {
                    if let Err(e) = core.stop("").await {
                        tracing::warn!("stop: {e}");
                    }
                });
            }
            "command" => {
                let command = m.command.clone();
                tokio::spawn(async move {
                    let mut cmd = tokio::process::Command::new("sh");
                    cmd.arg("-c").arg(&command).stdin(std::process::Stdio::null());
                    if let Some(c) = core.current().await {
                        cmd.env("GAME_ID", &c.id)
                            .env("GAME_TITLE", &c.title)
                            .env("SESSION_ID", &c.session_id)
                            .env("SESSION_UNIT", &c.unit)
                            .env("SESSION_SCREEN", &c.screen);
                    }
                    match cmd.status().await {
                        Ok(s) if !s.success() => tracing::warn!("command exited {s}: {command}"),
                        Err(e) => tracing::warn!("command: {e}"),
                        _ => {}
                    }
                });
            }
            other => tracing::warn!("no such action {other}"),
        }
    }

    async fn command(&mut self, line: &str) -> bool {
        let Ok(v) = serde_json::from_str::<serde_json::Value>(line) else {
            return self.out.emit(serde_json::json!({"event": "error", "message": format!("bad command: {line}")}));
        };
        match v["cmd"].as_str().unwrap_or("") {
            "suspend" => {
                self.suspended = true;
                self.docked = v["dock"].as_bool().unwrap_or(false);
                self.engine.clear();
            }
            "resume" => self.suspended = false,
            "ask" => self.ask_shown = v["shown"].as_bool().unwrap_or(false),
            "axes" => {
                self.axes = v["on"].as_bool().unwrap_or(false);
                for p in self.pads.values_mut() {
                    p.axis_last.clear();
                }
            }
            "reload" => self.reload().await,
            "rescan" => return self.rescan(v["id"].as_str().unwrap_or("")),
            "learn" => {
                let id = v["id"].as_str().unwrap_or("").to_string();
                let slot = v["slot"].as_str().unwrap_or("").to_string();
                let axis = v["axis"].as_str().unwrap_or("").to_string();
                let known = self.pads.get(&id).is_some_and(|p| {
                    if axis.is_empty() {
                        p.family.slots().any(|s| s.id == slot)
                    } else {
                        super::AXIS_ROLES.contains(&axis.as_str())
                    }
                });
                if !known {
                    return self.out.emit(
                        serde_json::json!({"event": "error", "message": format!("cannot learn {} on {id}", if axis.is_empty() { &slot } else { &axis })}),
                    );
                }
                for p in self.pads.values_mut() {
                    p.forget_stale_axes();
                }
                let except = v["except"]
                    .as_array()
                    .map(|a| {
                        a.iter()
                            .filter_map(|c| keys::parse_source(c.as_str()?))
                            .filter_map(|s| if let Source::Axis { code, .. } = s { Some(code) } else { None })
                            .collect()
                    })
                    .unwrap_or_default();
                let learn = if axis.is_empty() { Learn::Slot(slot) } else { Learn::Axis(AxisLearn { role: axis, except, held: BTreeMap::new() }) };
                self.learning = Some((id, learn, Instant::now()));
            }
            "cancel" => self.learning = None,
            "light" => {
                let id = v["id"].as_str().unwrap_or("").to_string();
                let light = match v["color"].as_str() {
                    None | Some("") => None,
                    Some(c) => {
                        let Some(color) = light::parse_color(c) else {
                            return self.out.emit(serde_json::json!({"event": "error", "message": format!("light: no colour {c}")}));
                        };
                        let percent = v["brightness"].as_u64().map_or(100, |p| p.min(100) as u8);
                        Some(Light { color, percent })
                    }
                };
                match self.core.set_controller_light(&id, light).await {
                    Ok(()) => {
                        self.cfg = self.core.config.read().await.controller.clone();
                        if let Some(pad) = self.pads.get_mut(&id) {
                            pad.resolve(&self.cfg);
                            return self.out.emit(pad.json());
                        }
                    }
                    Err(e) => return self.out.emit(serde_json::json!({"event": "error", "message": e.to_string()})),
                }
            }
            "rumble" => {
                if let Some(p) = self.pads.get(v["id"].as_str().unwrap_or("")) {
                    let ms = v["ms"].as_u64().map_or(RUMBLE_MS, |ms| ms.min(u64::from(RUMBLE_MAX_MS)) as u16);
                    let _ = p.cmd.try_send(PadCmd::Rumble(ms));
                }
            }
            "run" => {
                let action = super::Macro {
                    action: v["action"].as_str().unwrap_or("").into(),
                    keys: v["keys"].as_str().unwrap_or("").into(),
                    command: v["command"].as_str().unwrap_or("").into(),
                    ..Default::default()
                };
                self.fire(Fire { device: String::new(), slot: String::new(), trigger: "run", action });
            }
            "quit" => return false,
            other => return self.out.emit(serde_json::json!({"event": "error", "message": format!("unknown command {other}")})),
        }
        true
    }
}

/// Presses applied in order, a queued run of one macro as one step; the desktop's OSD, seconds to answer, shows the latest level alone.
fn spawn_volume(core: Arc<Core>, out: Out) -> mpsc::UnboundedSender<(Change, u8)> {
    let (tx, mut rx) = mpsc::unbounded_channel::<(Change, u8)>();
    let (shown, mut showing) = tokio::sync::watch::channel(None::<Level>);
    let desktop = core.clone();
    tokio::spawn(async move {
        while showing.changed().await.is_ok() {
            let level = showing.borrow_and_update().clone();
            if let Some(level) = level {
                volume::osd(&level, desktop.desktop().await).await;
            }
        }
    });
    tokio::spawn(async move {
        while let Some(first) = rx.recv().await {
            let mut pressed = vec![first];
            while let Ok(next) = rx.try_recv() {
                pressed.push(next);
            }
            for batch in volume::coalesce(pressed) {
                match tokio::task::spawn_blocking(move || volume::apply(batch)).await.map_err(|e| e.to_string()).and_then(|r| r) {
                    Ok(level) => {
                        out.emit(serde_json::json!({"event": "volume", "percent": level.percent, "muted": level.muted, "output": level.output}));
                        if volume::shows_osd(batch.change) {
                            shown.send_replace(Some(level));
                        }
                    }
                    Err(e) => tracing::warn!("{:?}: {e}", batch.change),
                }
            }
        }
    });
    tx
}

pub async fn watch(core: Arc<Core>, opts: WatchOptions) -> crate::Result<()> {
    let out = Out { json: opts.json };
    let Some(_lock) = take_lock(opts.wait, &out).await? else {
        out.emit(serde_json::json!({"event": "busy"}));
        return Ok(());
    };
    let cfg = core.config.read().await.controller.clone();
    let ask_on = core.ask_ready().await.on;
    let (tx, mut rx) = mpsc::channel::<DevEvent>(256);
    let mut w = Watcher {
        volume: spawn_volume(core.clone(), out),
        core,
        engine: Engine::new(cfg.hold_ms),
        cfg,
        out,
        pads: BTreeMap::new(),
        ignored: BTreeSet::new(),
        copies: BTreeSet::new(),
        tx,
        typist: Arc::new(Mutex::new(Typist { dev: None })),
        suspended: false,
        docked: false,
        ask_on,
        ask_shown: false,
        axes: false,
        learning: None,
        started: Instant::now(),
        config_mtime: config_mtime(),
        active: None,
    };
    if !w.out.emit(serde_json::json!({"event": "ready", "enabled": w.cfg.enabled})) {
        return Ok(());
    }
    w.typist.lock().await.device();
    w.scan();
    let mut stdin = tokio::io::BufReader::new(tokio::io::stdin()).lines();
    let mut stdin_open = true;
    let mut scan = tokio::time::interval(SCAN_EVERY);
    loop {
        let engine_due = w.engine.deadline().map(|d| Duration::from_millis(d.saturating_sub(w.now())));
        let axis_due = w.axis_learn_due().map(|at| at.saturating_duration_since(Instant::now()));
        let deadline = [engine_due, axis_due].into_iter().flatten().min();
        let tick = async {
            match deadline {
                Some(d) => tokio::time::sleep(d).await,
                None => std::future::pending::<()>().await,
            }
        };
        let line = async {
            if stdin_open {
                stdin.next_line().await
            } else {
                std::future::pending().await
            }
        };
        let alive = tokio::select! {
            ev = rx.recv() => match ev {
                Some(DevEvent::Input(id, ev)) => w.input(id, ev).await,
                Some(DevEvent::Battery(id, percent, charging)) => w.battery(&id, percent, charging),
                Some(DevEvent::Gone(id)) => { w.drop_pad(&id); true }
                None => false,
            },
            line = line => match line {
                Ok(Some(l)) if !l.trim().is_empty() => w.command(l.trim()).await,
                Ok(Some(_)) => true,
                // The launcher closed its end: stop with it. A unit's /dev/null is read once, then left alone.
                Ok(None) | Err(_) => { stdin_open = false; !opts.json }
            },
            _ = scan.tick() => {
                w.scan();
                // A bind from the launcher or a terminal reaches a watcher it has no pipe to.
                if config_mtime() != w.config_mtime {
                    w.reload().await;
                }
                if w.learning.as_ref().map(|(_, _, since)| since.elapsed() > LEARN_TIMEOUT).unwrap_or(false) {
                    w.learning = None;
                    w.out.emit(serde_json::json!({"event": "learn_timeout"}));
                }
                true
            }
            _ = tick => {
                let now = w.now();
                for f in w.engine.tick(now) {
                    w.fire(f);
                }
                w.settle_axis_learn().await
            }
        };
        if !alive {
            break;
        }
    }
    for id in w.pads.keys().cloned().collect::<Vec<_>>() {
        w.drop_pad(&id);
    }
    Ok(())
}

pub async fn learn_once(cfg: &ControllerConfig, family: &Family, slot: &str) -> crate::Result<(String, Option<String>)> {
    let (tx, mut rx) = mpsc::channel::<DevEvent>(64);
    let mut senders = vec![];
    for (path, dev) in evdev::enumerate() {
        if !is_pad(&dev) {
            continue;
        }
        if describe(&dev).family.id != family.id {
            continue;
        }
        let (ctx, crx) = mpsc::channel(1);
        pad_task(path.file_name().map(|f| f.to_string_lossy().to_string()).unwrap_or_default(), dev, None, None, tx.clone(), crx);
        senders.push(ctx);
    }
    if senders.is_empty() {
        return Err(crate::Error::NotFound(format!("no {} connected", family.name)));
    }
    let deadline = tokio::time::sleep(LEARN_TIMEOUT);
    tokio::pin!(deadline);
    loop {
        tokio::select! {
            ev = rx.recv() => match ev {
                Some(DevEvent::Input(_, ev)) => {
                    let source = match ev.destructure() {
                        EventSummary::Key(_, key, 1) => Source::Key(key.code()),
                        EventSummary::AbsoluteAxis(_, axis, v) if (16..=17).contains(&axis.0) && v != 0 => Source::Axis { code: axis.0, positive: v > 0 },
                        _ => continue,
                    };
                    let code = source.to_string();
                    let from = super::learn_code(cfg, family, slot, &code)?;
                    return Ok((code, from));
                }
                Some(DevEvent::Battery(..) | DevEvent::Gone(_)) | None => continue,
            },
            _ = &mut deadline => return Err(crate::Error::Io("no button pressed within 30 s".into())),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_pad_last_pressed_is_named_by_the_device_its_nodes_hang_off() {
        let sys = tempfile::tempdir().unwrap();
        let hid = sys.path().join("devices/virtual/misc/uhid/0005:2DC8:6009.000E");
        let input = hid.join("input/input37");
        std::fs::create_dir_all(input.join("event257")).unwrap();
        std::fs::create_dir_all(sys.path().join("class/input")).unwrap();
        std::os::unix::fs::symlink(input.join("event257"), sys.path().join("class/input/event257")).unwrap();
        std::os::unix::fs::symlink(&input, input.join("event257/device")).unwrap();
        std::os::unix::fs::symlink(&hid, input.join("device")).unwrap();
        let device = device_of(sys.path(), Path::new("/dev/input/event257")).unwrap();
        assert_eq!(device, hid.canonicalize().unwrap());
        assert_eq!(device_of(sys.path(), Path::new("/dev/input/event9")), None, "a node gone from sysfs names nothing");
        assert!(hidraw_nodes(sys.path(), Path::new("/dev/input/event257")).is_empty(), "no hidraw: a pad xpad reads");
        std::fs::create_dir_all(hid.join("hidraw/hidraw7")).unwrap();
        assert_eq!(hidraw_nodes(sys.path(), Path::new("/dev/input/event257")), [PathBuf::from("/dev/hidraw7")]);
        let file = sys.path().join("active-pad");
        record_active(&file, &device).unwrap();
        assert_eq!(std::fs::read_to_string(&file).unwrap(), format!("{}\n", device.display()));
    }

    #[test]
    fn axes_normalize_by_their_range() {
        assert_eq!(axis_value("lx", 255, (0, 255)), 1.0);
        assert!((axis_value("ly", 128, (0, 255)) - 0.0039).abs() < 0.001, "a DualSense stick rests a hair off centre");
        assert_eq!(axis_value("rx", -32768, (-32768, 32767)), -1.0);
        assert_eq!(axis_value("lt", 0, (0, 1023)), 0.0);
        assert_eq!(axis_value("rt", 1023, (0, 1023)), 1.0);
        assert_eq!(axis_value("lt", 5, (0, 0)), 0.0, "an empty range is at rest");
    }

    fn xbox_pad() -> Pad {
        let (cmd, _rx) = mpsc::channel(1);
        let caps = Caps {
            name: "Xbox Wireless Controller".into(),
            family: detect_family(0x045e, 0x0b12, "Xbox Wireless Controller", &[0x130]),
            vendor: 0x045e,
            product: 0x0b12,
            keys: vec![0x130, 0x131],
            axes: vec![0, 1, 2, 3, 4, 5, 16, 17],
            ranges: [(0, (-32768, 32767)), (1, (-32768, 32767)), (2, (0, 1023)), (3, (-32768, 32767)), (4, (-32768, 32767)), (5, (0, 1023))].into(),
            uniq: String::new(),
            rumble: true,
        };
        pad_of("pad".into(), PathBuf::new(), "usb".into(), caps, &ControllerConfig::default(), cmd)
    }

    #[test]
    fn a_pad_with_a_lightbar_gets_its_saved_light_back_on_connect() {
        let leds = tempfile::tempdir().unwrap();
        for (file, value) in [("multi_intensity", "0 0 255"), ("brightness", "255")] {
            std::fs::write(leds.path().join(file), value).unwrap();
        }
        let cfg: ControllerConfig = toml::from_str("[light]\naa-bb-cc-00-11-22 = \"ff0080/60\"\n").unwrap();
        let mut pad = xbox_pad();
        assert_eq!(pad.json()["light"], serde_json::Value::Null, "no lightbar, no light");
        pad.lightbar = Some(Lightbar::Multi(leds.path().to_path_buf()));
        pad.light_key = light::key_of("AA:BB:CC:00:11:22");
        pad.resolve(&ControllerConfig::default());
        assert_eq!(pad.json()["light"]["saved"], false);
        assert_eq!(pad.json()["light"]["color"], "0000ff", "the pad's own colour, as it reports it");
        pad.apply_light();
        assert_eq!(std::fs::read_to_string(leds.path().join("multi_intensity")).unwrap(), "0 0 255", "nothing saved, nothing written");
        pad.resolve(&cfg);
        pad.apply_light();
        assert_eq!(std::fs::read_to_string(leds.path().join("multi_intensity")).unwrap(), "255 0 128");
        let shown = pad.json()["light"].clone();
        assert_eq!((shown["saved"].clone(), shown["color"].clone(), shown["brightness"].clone()), (true.into(), "ff0080".into(), 60.into()));
    }

    #[test]
    fn a_pads_nintendo_layout_is_its_models_choice_else_its_prints() {
        let cfg: ControllerConfig = toml::from_str("[layout]\n8bitdo-pro-3 = \"xbox\"\nxbox = \"sideways\"\n").unwrap();
        let json = |family: &str| {
            let (cmd, _rx) = mpsc::channel(1);
            let caps = Caps {
                name: family.into(),
                family: super::super::family_by_id(family).unwrap(),
                vendor: 0,
                product: 0,
                keys: vec![],
                axes: vec![],
                ranges: BTreeMap::new(),
                uniq: "aa:bb:cc:00:00:01".into(),
                rumble: false,
            };
            pad_of("pad".into(), PathBuf::new(), "bluetooth".into(), caps, &cfg, cmd).json()
        };
        let seen = |family: &str| {
            let j = json(family);
            (j["layout"].as_str().unwrap().to_string(), j["printed_layout"].as_str().unwrap().to_string())
        };
        assert_eq!(seen("8bitdo-pro-3"), ("xbox".into(), "positional".into()), "A printed on the right, set to the bottom");
        assert_eq!(seen("dualsense-edge"), (String::new(), "xbox".into()), "Cross counts as A");
        assert_eq!(seen("switch-pro").1, "positional");
        assert_eq!(seen("xbox"), (String::new(), "xbox".into()), "a value no frontend wrote is no choice");
        assert!(super::super::layout_value("controller.layout.xbox", "positional").is_ok() && super::super::layout_value("controller.layout.xbox", "").is_ok());
        assert!(super::super::layout_value("controller.layout.xbox", "sideways").is_err());
        assert!(super::super::layout_value("controller.layout.gamecube", "xbox").is_err(), "no such family");
        assert_eq!(json("dualsense-edge")["address"], "aa:bb:cc:00:00:01", "a Bluetooth pad names the address BlueZ reconnects it by");
    }

    // Each recorded pad as the watcher reads its node: its family, every control on the slot it sits at, its sticks and triggers.
    #[test]
    fn every_recorded_pad_reads_as_it_is() {
        let cfg = ControllerConfig::default();
        let mut misprinted = vec![];
        for pad in super::super::corpus::pads() {
            let e = &pad.entry;
            let family = detect_family_on(false, pad.id_field("vendor"), pad.id_field("product"), pad.name(), &pad.keys());
            let seen = read_as(&pad, &cfg);
            assert_eq!(seen["family"], e["family"], "{}", pad.id);
            for (slot, code) in e["buttons"].as_object().unwrap() {
                assert_eq!(seen["slots"][slot]["code"], *code, "{}: {slot}", pad.id);
            }
            let unbound: Vec<&str> = super::super::STANDARD.iter().map(|s| s.id).filter(|s| seen["slots"][*s]["bound"] != true).collect();
            assert!(unbound.is_empty(), "{}: {unbound:?} unbound", pad.id);
            let faces: BTreeSet<&str> = ["south", "east", "west", "north"].iter().map(|s| seen["slots"][*s]["code"].as_str().unwrap()).collect();
            assert_eq!(faces.len(), 4, "{}: two face buttons on one code", pad.id);
            assert_eq!(seen["axes"], e["axes"], "{}: sticks and triggers", pad.id);
            assert_eq!(seen["rumble"], e["evdev"]["ff"], "{}: rumble", pad.id);
            if family.slots().take(4).any(|s| e["print"][s.id] != s.label) {
                misprinted.push(pad.id.clone());
            }
        }
        assert_eq!(misprinted, ["8bitdo-pro-3-xinput-usb"], "only an 8BitDo in X-input mode, an Xbox 360 pad to xpad, reads as another print");
    }

    fn read_as(pad: &super::super::corpus::Pad, cfg: &ControllerConfig) -> serde_json::Value {
        let (vendor, product, keys) = (pad.id_field("vendor"), pad.id_field("product"), pad.keys());
        let family = detect_family_on(false, vendor, product, pad.name(), &keys);
        let rumble = pad.entry["evdev"]["ff"].as_bool().unwrap();
        let caps = Caps { name: pad.name().into(), family, vendor, product, keys, axes: pad.axes(), ranges: pad.ranges(), uniq: String::new(), rumble };
        let (cmd, _rx) = mpsc::channel(1);
        pad_of("pad".into(), PathBuf::new(), pad.entry["bus"].as_str().unwrap().into(), caps, cfg, cmd).json()
    }

    // With no core, a frontend still maps a pad as its controller setup left it: [controller] read alone from a file the core refuses.
    #[test]
    fn a_config_the_core_refuses_still_gives_the_pads_their_saved_buttons() {
        let dir = tempfile::tempdir().unwrap();
        let config = dir.path().join("config.toml");
        let pad = super::super::corpus::pad("8bitdo-pro-3-dinput-bt");
        let swapped = "[controller.buttons.8bitdo-pro-3]\nsouth = [\"BTN_SOUTH\"]\neast = [\"BTN_EAST\"]\n";
        let south = |text: &str| {
            std::fs::write(&config, text).unwrap();
            read_as(&pad, &super::super::saved(&config))["sdl"]["south"].clone()
        };
        let (seeded, learned) = (south(""), south(swapped));
        assert_ne!(seeded, learned, "the learned button moves A");
        assert_eq!(south(&format!("[launch]\nhdr = \"maybe\"\n{swapped}")), learned, "a bad value elsewhere leaves [controller] read");
        assert_eq!(south(&format!("not toml [\n{swapped}")), seeded, "a file that is no TOML gives the seeds");
        std::fs::write(&config, [b"# \xff\n".as_slice(), swapped.as_bytes()].concat()).unwrap();
        assert_eq!(read_as(&pad, &super::super::saved(&config))["sdl"]["south"], learned, "a byte that is no text leaves [controller] read");
    }

    // The walk moves to the next step while the stick is still where the last one asked: only leaving rest answers.
    #[test]
    fn an_axis_learn_answers_once_per_throw() {
        let mut pad = xbox_pad();
        assert_eq!(pad.axis_newly_thrown(0, 30000).as_deref(), Some("ABS_X"));
        assert_eq!(pad.axis_newly_thrown(0, 31000), None, "a stick still held is not a new answer");
        assert_eq!(pad.axis_newly_thrown(0, 12000), None, "nor is it on the way back past the threshold");
        assert_eq!(pad.axis_newly_thrown(0, 0), None);
        assert_eq!(pad.axis_newly_thrown(0, -30000).as_deref(), Some("ABS_X-"), "thrown again, it answers again");
        assert_eq!(pad.axis_newly_thrown(2, 900).as_deref(), Some("ABS_Z"), "a trigger by its pull");
        assert_eq!(pad.axis_newly_thrown(2, 700), None);
    }

    // A push held is the answer; a stick swinging back through the threshold, or one the walk has already placed, is not.
    #[test]
    fn an_axis_learn_takes_the_throw_held_longest_and_furthest() {
        let pad = xbox_pad();
        let t0 = Instant::now();
        let mut learn = AxisLearn { role: "rx".into(), except: [0, 1].into(), held: BTreeMap::new() };
        learn.observe(1, pad.axis_thrown(1, -30000), t0);
        assert_eq!(learn.due(), None, "the left stick's swing back is not this stick's");
        learn.observe(3, pad.axis_thrown(3, 20000), t0);
        learn.observe(4, pad.axis_thrown(4, 25000), t0 + Duration::from_millis(20));
        assert_eq!(learn.due(), Some(t0 + AXIS_HOLD));
        assert_eq!(learn.settled(t0 + Duration::from_millis(100)), None, "not yet");
        learn.observe(4, pad.axis_thrown(4, 0), t0 + Duration::from_millis(60));
        learn.observe(3, pad.axis_thrown(3, 31000), t0 + Duration::from_millis(120));
        assert_eq!(learn.settled(t0 + AXIS_HOLD).as_deref(), Some("ABS_RX"), "held since t0, the way it is thrown now");
        learn.observe(3, pad.axis_thrown(3, -31000), t0 + Duration::from_millis(140));
        assert_eq!(learn.settled(t0 + AXIS_HOLD).as_deref(), Some("ABS_RX-"));
    }

    // L2's pull, however it is wired at the time, is an answer for L2 and nothing else; a button or a hat answers whatever is asked.
    #[test]
    fn a_trigger_axis_answers_its_own_slot_only() {
        let pad = xbox_pad();
        let (l2, r2) = (Source::Axis { code: 2, positive: true }, Source::Axis { code: 5, positive: true });
        assert!(pad.answers(l2, "lt") && pad.answers(r2, "rt"));
        assert!(!pad.answers(l2, "rt") && !pad.answers(r2, "lt") && !pad.answers(l2, "guide"));
        assert!(pad.answers(Source::Key(0x130), "rt"), "the click at the end of a pull answers as any button does");
        assert!(pad.answers(Source::Axis { code: 16, positive: false }, "dpad_left"));
        assert!(pad.answers(Source::Axis { code: 0, positive: true }, "dpad_right"), "a stick may stand in for a button");
    }

    // A trigger the pad owns keeps its pressed state across a learn: the pull that answered `lt` does not answer `rt` on its way down.
    #[test]
    fn a_learn_forgets_only_the_axes_nobody_owns() {
        let mut pad = xbox_pad();
        assert_eq!(pad.axis(2, 900), vec![(Source::Axis { code: 2, positive: true }, true)]);
        assert_eq!(pad.axis(5, 900), vec![(Source::Axis { code: 5, positive: true }, true)]);
        assert_eq!(pad.axis(16, -1), vec![(Source::Axis { code: 16, positive: false }, true)]);
        pad.by_source.remove(&Source::Axis { code: 5, positive: true });
        pad.forget_stale_axes();
        assert_eq!(pad.axis(2, 800), vec![], "L2 still pulled is still pulled");
        assert_eq!(pad.axis(16, -1), vec![], "so is the hat");
        assert_eq!(pad.axis(5, 800), vec![(Source::Axis { code: 5, positive: true }, true)], "an unowned axis starts over");
    }

    // A Pro 3 report over Bluetooth, at rest, as captured: report 4, byte 14 = 0x50.
    #[test]
    fn an_8bitdo_report_carries_its_charge() {
        let mut report = vec![0x04, 0x0f, 0x80, 0x7f, 0x7f, 0x80, 0, 0, 0, 0, 0, 0, 0x09, 0x60, 0x50, 0xb8];
        assert_eq!(battery_of(EIGHTBITDO, &report), Some((80, false)));
        report[14] = 0x80 | 45;
        assert_eq!(battery_of(EIGHTBITDO, &report), Some((45, true)), "the top bit is the charger");
        report[14] = 100;
        assert_eq!(battery_of(EIGHTBITDO, &report), Some((100, true)), "full on the cable reads as charging, as sysfs's Full does");
        assert_eq!(battery_of(0x054c, &report), None, "another maker's report means something else");
        report[0] = 0x06;
        assert_eq!(battery_of(EIGHTBITDO, &report), None, "only the state reports");
        assert_eq!(battery_of(EIGHTBITDO, &[0x04, 0x0f]), None);
    }

    #[test]
    fn a_bluez_percentage_is_a_byte_capped_at_full() {
        use zbus::Variant;
        assert_eq!(percent_of(Some(&Variant::U8(45))), Some(45));
        assert_eq!(percent_of(Some(&Variant::U8(120))), Some(100));
        assert_eq!(percent_of(Some(&Variant::from("45"))), None);
        assert_eq!(percent_of(None), None);
    }

    // Every connected Bluetooth device BlueZ lists: one with a Battery1 yields its percent first, one without yields nothing yet.
    #[tokio::test]
    #[ignore]
    async fn live_bluez_reads_a_pads_battery_service() {
        let Ok(conn) = zbus::Connection::system().await else {
            eprintln!("no system bus; skipped");
            return;
        };
        let manager = zbus::fdo::ObjectManagerProxy::builder(&conn).destination("org.bluez").path("/").build().await.unwrap();
        let mut seen = 0;
        for (_, ifaces) in manager.get_managed_objects().await.unwrap() {
            let Some(device) = ifaces.get("org.bluez.Device1") else { continue };
            if !device.get("Connected").and_then(|v| bool::try_from(&**v).ok()).unwrap_or(false) {
                continue;
            }
            let address = <&str>::try_from(&**device.get("Address").unwrap()).unwrap();
            let expected = ifaces.get(BLUEZ_BATTERY).and_then(|b| percent_of(b.get("Percentage").map(|v| &**v)));
            let mut stream = bluez_battery(address).await.unwrap_or_else(|| panic!("{address}: listed by BlueZ"));
            let first = tokio::time::timeout(Duration::from_millis(200), stream.next()).await.ok();
            eprintln!("{address}: {first:?}");
            assert_eq!(first.flatten(), expected, "{address}");
            seen += 1;
        }
        assert_eq!(bluez_battery("00:00:00:00:00:00").await.map(|_| ()), None, "a device BlueZ does not know");
        eprintln!("{seen} connected device(s)");
    }
}
