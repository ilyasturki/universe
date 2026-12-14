use std::cell::{Cell, RefCell};
use std::rc::{Rc, Weak};

use adw::prelude::*;
use gettextrs::{gettext, ngettext};
use gtk::{gio, glib};
use serde_json::Value;
use universe::discover::{Disk, Launcher, Store};

use crate::backend;
use crate::components;
use crate::dialogs::signin;
use crate::jobs::Kind;
use crate::window::Window;

const IMPORTERS: [&str; 2] = ["lutris", "roms"];

fn plural_games(n: usize) -> String {
    ngettext("{} game", "{} games", n as u32).replace("{}", &n.to_string())
}

fn text(v: &Value, key: &str) -> String {
    v[key].as_str().unwrap_or_default().to_string()
}

fn signed_out(source: &Value) -> bool {
    source["enabled"].as_bool() == Some(true) && source["available"].as_bool() != Some(false) && source["logged_in"].as_bool() != Some(true)
}

/// A source the setup can sign in to or turn on: it runs here, and where config.toml is read-only it is on already.
fn usable(source: &Value, writable: bool) -> bool {
    source["available"].as_bool() != Some(false) && (source["enabled"].as_bool() == Some(true) || writable)
}

/// Why the store a launcher's `via` names cannot adopt its games; `None` when it can, turned on first if it is off.
fn unusable(via: &str, sources: &[Value]) -> Option<String> {
    if IMPORTERS.contains(&via) {
        return None;
    }
    match sources.iter().find(|s| s["id"] == via) {
        None => Some(gettext("{} is not available here").replace("{}", via)),
        Some(s) if s["available"].as_bool() == Some(false) && s["incompatible"].as_str().is_some_and(|i| !i.is_empty()) => {
            s["incompatible"].as_str().map(String::from)
        }
        Some(s) if s["available"].as_bool() == Some(false) => {
            let missing: Vec<&str> = s["missing"].as_array().map(|m| m.iter().filter_map(Value::as_str).collect()).unwrap_or_default();
            Some(gettext("needs {}").replace("{}", &if missing.is_empty() { gettext("its programs") } else { missing.join(", ") }))
        }
        Some(_) => None,
    }
}

/// Under a read-only config, what the player has to write for a launcher's games to be adopted: the source turned on,
/// or Heroic's GOG folders in its `scan_dirs`. `None` when nothing stands in the way.
fn blocked(via: &str, sources: &[Value], gog_scan_dirs: &str, gog_dirs: &[String], owner: &str) -> Option<String> {
    let source = sources.iter().find(|s| s["id"] == via).filter(|_| !IMPORTERS.contains(&via))?;
    if source["enabled"].as_bool() != Some(true) {
        return Some(
            gettext("{name} is off: add {id} to sources.enabled in {owner}.")
                .replace("{name}", &text(source, "name"))
                .replace("{id}", via)
                .replace("{owner}", owner),
        );
    }
    let current: Vec<&str> = gog_scan_dirs.split(',').map(str::trim).filter(|d| !d.is_empty()).collect();
    let missing: Vec<&str> = gog_dirs.iter().map(String::as_str).filter(|d| via == "gog" && !current.contains(d)).collect();
    (!missing.is_empty()).then(|| gettext("Add {dirs} to sources.gog.scan_dirs in {owner}.").replace("{dirs}", &missing.join(", ")).replace("{owner}", owner))
}

/// The pages of the setup, in order: only those with something to ask. Nothing to add and no store to sign in to ends on
/// the two ways of bringing games in.
fn plan(tickable: bool, signable: bool, disks: bool) -> Vec<&'static str> {
    let mut steps = Vec::new();
    if tickable {
        steps.push("games");
    }
    if signable {
        steps.push("stores");
    }
    if disks {
        steps.push("folders");
    }
    if !tickable && !signable {
        steps.push("empty");
    }
    steps
}

/// The button under the last page says what it does: bring the ticked games in, or close.
fn next_label(last: bool, ticked: bool) -> String {
    match (last, ticked) {
        (false, _) => gettext("_Continue"),
        (true, true) => gettext("_Add Games"),
        (true, false) => gettext("_Finish"),
    }
}

/// What the setup brought in, in a line: Home would otherwise look the same as before.
fn result_line(added: usize, waiting: &[String]) -> String {
    let mut line =
        if added > 0 { ngettext("{} game added.", "{} games added.", added as u32).replace("{}", &added.to_string()) } else { gettext("No games came in.") };
    if !waiting.is_empty() {
        line.push(' ');
        line.push_str(&gettext("Sign in to {} to bring in the rest.").replace("{}", &waiting.join(", ")));
    }
    line
}

fn gigabytes(bytes: u64) -> String {
    format!("{:.0}", bytes as f64 / f64::from(1u32 << 30))
}

/// A folder games could install to: the one in use, the default, or an SD card or second disk.
#[derive(Debug, PartialEq)]
struct Place {
    label: String,
    detail: String,
    dir: String,
    in_use: bool,
}

fn tilde(dir: &str, home: &str) -> String {
    dir.strip_prefix(home).filter(|_| !home.is_empty()).map_or_else(|| dir.to_string(), |rest| format!("~{rest}"))
}

/// The default folder, then each disk's `Games` folder; the one `root` is on, or in, is in use.
fn places(first_root: &str, root: &str, disks: &[Disk], home: &str) -> Vec<Place> {
    let on = |disk: &Disk| root == disk.dir || root.starts_with(&format!("{}/", disk.dir.trim_end_matches('/')));
    let on_disk = disks.iter().any(on);
    let first = if on_disk { first_root } else { root };
    let mut places = vec![Place {
        label: gettext("Default Folder"),
        detail: if first.is_empty() { gettext("Where games install by default") } else { tilde(first, home) },
        dir: first.to_string(),
        in_use: !on_disk,
    }];
    for disk in disks {
        let kind = if disk.kind == "sd" { gettext("SD Card") } else { gettext("Second Disk") };
        places.push(Place {
            label: format!("{kind} · {}", disk.label),
            detail: gettext("{free} GB free of {total} GB").replace("{free}", &gigabytes(disk.free)).replace("{total}", &gigabytes(disk.total)),
            dir: format!("{}/Games", disk.dir.trim_end_matches('/')),
            in_use: on(disk),
        });
    }
    places
}

/// The line under a ticked launcher: its games, then where they go, or that they wait for a sign-in the setup offers.
fn pick_detail(item: &Item, sources: &[Value]) -> String {
    let games = if item.games > 0 { plural_games(item.games) } else { gettext("Signed in") };
    match sources.iter().find(|s| s["id"] == item.via.as_str()).filter(|s| item.via != "steam" && signed_out(s)) {
        Some(store) => gettext("{games}. They come in once you sign in to {store}.").replace("{games}", &games).replace("{store}", &text(store, "name")),
        None => format!("{games}. {}", where_they_go(&item.via)),
    }
}

/// What a launcher's games come in as, for the line under its name.
fn where_they_go(via: &str) -> String {
    match via {
        "lutris" => gettext("They join the library with their play time."),
        "roms" => gettext("The games your emulators list join the library."),
        _ => gettext("Universe plays and updates them."),
    }
}

/// Where a launcher stands: waiting its turn, being read, done with `n` games, or short of a sign-in.
#[derive(Debug, Clone, Copy, PartialEq)]
enum State {
    Idle,
    Queued,
    Adding,
    Added(usize),
    Failed,
    Waiting,
}

impl State {
    fn running(self) -> bool {
        matches!(self, State::Queued | State::Adding)
    }

    fn word(self) -> String {
        match self {
            State::Idle => String::new(),
            State::Queued => gettext("Waiting…"),
            State::Adding => gettext("Adding…"),
            State::Added(0) => gettext("Nothing new"),
            State::Added(n) => ngettext("{} game added", "{} games added", n as u32).replace("{}", &n.to_string()),
            State::Failed => gettext("Not added"),
            State::Waiting => gettext("Waiting for a sign-in"),
        }
    }
}

/// A launcher or store whose games the setup offers, or a folder the player pointed at.
#[derive(Debug, Clone)]
struct Item {
    id: String,
    name: String,
    via: String,
    dir: String,
    games: usize,
    titles: Vec<String>,
    found: bool,
    importable: bool,
    pseudo: bool,
    why: String,
    picked: bool,
    state: State,
}

impl Item {
    fn tickable(&self) -> bool {
        self.found && self.importable && (self.games > 0 || self.pseudo)
    }

    /// A store the player is signed in to, with no launcher of its own holding games.
    fn store(id: &str, name: &str, unusable: Option<String>) -> Item {
        Item {
            id: format!("store:{id}"),
            name: name.to_string(),
            via: id.to_string(),
            dir: String::new(),
            games: 0,
            titles: Vec::new(),
            found: true,
            importable: unusable.is_none(),
            pseudo: true,
            why: unusable.unwrap_or_default(),
            picked: true,
            state: State::Idle,
        }
    }

    fn folder(path: &str) -> Item {
        let name = std::path::Path::new(path.trim_end_matches('/')).file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| path.to_string());
        Item {
            id: format!("folder:{path}"),
            name,
            via: "folder".into(),
            dir: path.to_string(),
            games: 0,
            titles: Vec::new(),
            found: true,
            importable: true,
            pseudo: false,
            why: String::new(),
            picked: false,
            state: State::Idle,
        }
    }
}

/// A group and the rows it holds now.
type PlaceRows = (adw::PreferencesGroup, Rc<RefCell<Vec<adw::ActionRow>>>);

/// A load that reads itself again, held weakly by what it hands out.
type Again = RefCell<Option<Weak<dyn Fn()>>>;

/// The game apps the library's games need that Universe installs: what the big screen's setup offers too.
fn needed(listed: &[Value]) -> Vec<Value> {
    listed.iter().filter(|c| c["proposal"] == "install" && matches!(text(c, "kind").as_str(), "proton" | "wine" | "emulator")).cloned().collect()
}

/// What the core said once the machine was looked at.
#[derive(Default)]
struct Look {
    gog_dirs: Vec<String>,
    sources: Vec<Value>,
    stores: Vec<Store>,
    disks: Vec<Disk>,
    config: Value,
    first_root: String,
}

impl Look {
    fn writable(&self) -> bool {
        self.config["config_writable"].as_bool() != Some(false)
    }

    fn owner(&self) -> &'static str {
        if self.config["config_owner"] == "home-manager" {
            "home-manager"
        } else {
            "config.toml"
        }
    }

    fn source(&self, id: &str) -> Option<&Value> {
        self.sources.iter().find(|s| s["id"] == id)
    }

    fn source_name(&self, id: &str) -> String {
        self.source(id).map(|s| text(s, "name")).unwrap_or_else(|| id.to_string())
    }

    /// The stores found here that still ask for a sign-in.
    fn signable(&self) -> Vec<Value> {
        let writable = self.writable();
        self.stores
            .iter()
            .filter(|store| !store.signed_in)
            .filter_map(|store| self.source(&store.id))
            .filter(|s| usable(s, writable) && s["enabled"].as_bool() != Some(false))
            .cloned()
            .collect()
    }
}

struct Onboarding {
    dialog: adw::Dialog,
    nav: adw::NavigationView,
    toasts: adw::ToastOverlay,
    win: glib::WeakRef<Window>,
    look: RefCell<Look>,
    items: RefCell<Vec<Item>>,
    plan: RefCell<Vec<&'static str>>,
    ready: Cell<bool>,
    /// The ticked games are going in: the page that follows lists them until they are.
    finishing: Cell<bool>,
    go: gio::SimpleAction,
    /// Each page's button under the content, to say what it does as the picks change.
    buttons: RefCell<Vec<(&'static str, gtk::Button)>>,
    switches: RefCell<Vec<(String, adw::SwitchRow)>>,
    adding: RefCell<Option<(adw::PreferencesGroup, Vec<adw::ActionRow>)>>,
    folder_rows: RefCell<Option<PlaceRows>>,
    /// The importers write the library one at a time.
    importer: Rc<tokio::sync::Mutex<()>>,
    /// Reads the runners group again: an import that brought games may need one.
    runners: RefCell<Option<Rc<dyn Fn()>>>,
}

impl Onboarding {
    /// Games came in, or are on their way: leaving the setup then skips nothing.
    fn added(&self) -> bool {
        self.items.borrow().iter().any(|i| i.state.running() || matches!(i.state, State::Added(n) if n > 0))
    }

    fn say(&self, text: &str) {
        self.toasts.add_toast(crate::dialogs::toast(text));
    }

    fn current(&self) -> Option<String> {
        self.nav.visible_page().and_then(|p| p.tag()).map(|t| t.to_string())
    }

    fn last(&self, step: &str) -> bool {
        self.plan.borrow().last().is_some_and(|last| *last == step)
    }

    fn ticked(&self) -> bool {
        self.items.borrow().iter().any(|i| i.tickable() && i.picked && i.state == State::Idle)
    }

    /// Each page's button says what it does now: only the last page's depends on the picks.
    fn refresh_buttons(&self) {
        let ticked = self.ticked();
        for (step, button) in self.buttons.borrow().iter() {
            let label = next_label(self.last(step), ticked);
            button.set_label(&label);
            button.update_property(&[gtk::accessible::Property::Label(&label.replace('_', ""))]);
        }
    }

    fn state_of(&self, id: &str, state: State) {
        if let Some(item) = self.items.borrow_mut().iter_mut().find(|i| i.id == id) {
            item.state = state;
        }
    }

    fn set_state(self: &Rc<Self>, id: &str, state: State) {
        self.state_of(id, state);
        self.refresh_adding();
        self.refresh_buttons();
        self.maybe_finish();
    }

    /// The pages are built from here on, once the look says which of them have something to ask.
    fn next(self: &Rc<Self>) {
        if !self.ready.get() || self.finishing.get() {
            return;
        }
        let Some(current) = self.current() else { return };
        let plan = self.plan.borrow().clone();
        match plan.iter().position(|s| *s == current).and_then(|i| plan.get(i + 1)) {
            Some(step) => self.nav.push(&page_for(self, step)),
            None => self.commit(),
        }
    }

    /// The last page is answered: what is ticked goes in, and the setup closes once it is all in.
    fn commit(self: &Rc<Self>) {
        let chosen: Vec<String> = self.items.borrow().iter().filter(|i| i.tickable() && i.picked && i.state == State::Idle).map(|i| i.id.clone()).collect();
        if chosen.is_empty() {
            self.dialog.force_close();
            return;
        }
        self.begin_adding();
        for id in chosen {
            self.start(&id);
        }
        self.maybe_finish();
    }

    fn begin_adding(self: &Rc<Self>) {
        if !self.finishing.replace(true) {
            self.go.set_enabled(false);
            self.nav.push(&adding_page(self));
        }
    }

    fn maybe_finish(&self) {
        if self.finishing.get() && !self.items.borrow().iter().any(|i| i.state.running()) {
            self.finishing.set(false);
            self.dialog.force_close();
        }
    }

    /// The line the window says once the setup is closed, when all that was started has ended.
    fn report(&self) -> Option<String> {
        let items = self.items.borrow();
        if items.iter().all(|i| i.state == State::Idle) || items.iter().any(|i| i.state.running()) {
            return None;
        }
        let added = items.iter().map(|i| if let State::Added(n) = i.state { n } else { 0 }).sum();
        let look = self.look.borrow();
        let waiting: Vec<String> = items.iter().filter(|i| i.state == State::Waiting).map(|i| look.source_name(&i.via)).collect();
        Some(result_line(added, &waiting))
    }

    /// The adding page's rows, as the launchers stand now.
    fn refresh_adding(&self) {
        let Some((group, old)) = self.adding.borrow_mut().take() else { return };
        for row in old {
            group.remove(&row);
        }
        let mut rows = Vec::new();
        for item in self.items.borrow().iter().filter(|i| i.state != State::Idle) {
            let row = crate::rows::plain(adw::ActionRow::builder().build(), &item.name, item.state.word());
            if item.state.running() {
                row.add_suffix(&adw::Spinner::new());
            }
            group.add(&row);
            rows.push(row);
        }
        self.adding.replace(Some((group, rows)));
    }

    /// Brings one launcher's games in; a store that holds none while signed out waits for its sign-in.
    fn start(self: &Rc<Self>, id: &str) {
        let Some(item) = self.items.borrow().iter().find(|i| i.id == id).cloned() else { return };
        let importer = IMPORTERS.contains(&item.via.as_str()) || item.via == "folder";
        let (gog_dirs, enable) = {
            let look = self.look.borrow();
            (look.gog_dirs.clone(), look.source(&item.via).is_some_and(|s| s["enabled"].as_bool() != Some(true)))
        };
        self.state_of(id, if importer { State::Queued } else { State::Adding });
        self.refresh_adding();
        self.refresh_buttons();
        let (weak, win, lock, id) = (Rc::downgrade(self), self.win.clone(), self.importer.clone(), id.to_string());
        glib::spawn_future_local(async move {
            let turn = if importer { Some(lock.lock().await) } else { None };
            if let Some(this) = weak.upgrade() {
                this.set_state(&id, State::Adding);
            }
            let result = bring_in(&item.via, &item.dir, gog_dirs, enable).await;
            drop(turn);
            if let (Ok((_, art)), Some(win)) = (&result, win.upgrade()) {
                win.app().library().refresh(&[]).await;
                win.app().fetch_art(art.clone());
            }
            let Some(this) = weak.upgrade() else { return };
            match result {
                Ok((0, _)) if !importer => {
                    let sources = backend::pinned(|core| async move { core.sources().await }).await;
                    let waits = sources.iter().any(|s| s["id"] == item.via.as_str() && signed_out(s));
                    this.look.borrow_mut().sources = sources;
                    this.set_state(&id, if waits { State::Waiting } else { State::Added(0) });
                }
                Ok((n, _)) => {
                    this.set_state(&id, State::Added(n));
                    if n > 0 {
                        let runners = this.runners.borrow().clone();
                        runners.inspect(|load| load());
                    }
                }
                Err(e) => {
                    this.set_state(&id, State::Failed);
                    this.say(&e);
                }
            }
        });
    }

    /// A store's sign-in holds: its games come in now when they waited for it, or at the last page when it had none.
    fn signed_in(self: &Rc<Self>, id: &str) {
        let (weak, id) = (Rc::downgrade(self), id.to_string());
        glib::spawn_future_local(async move {
            let sources = backend::pinned(|core| async move { core.sources().await }).await;
            let Some(this) = weak.upgrade() else { return };
            let waiting: Vec<String> = {
                let mut look = this.look.borrow_mut();
                look.sources = sources;
                look.stores.iter_mut().filter(|s| s.id == id).for_each(|s| s.signed_in = true);
                this.items.borrow().iter().filter(|i| i.via == id && i.state == State::Waiting).map(|i| i.id.clone()).collect()
            };
            let known = this.items.borrow().iter().any(|i| i.via == id && i.found);
            if !known {
                let (name, why) = {
                    let look = this.look.borrow();
                    (look.source_name(&id), unusable(&id, &look.sources))
                };
                this.items.borrow_mut().push(Item::store(&id, &name, why));
            }
            for item in waiting {
                this.start(&item);
            }
            this.refresh_buttons();
        });
    }
}

/// The first run with an empty library: what other launchers hold here, the stores to sign in to and, with an SD card
/// or a second disk, where games install; then off to play.
pub fn present(win: &Window) {
    let dialog = adw::Dialog::builder().title(gettext("Welcome")).content_width(560).content_height(680).build();
    let toasts = adw::ToastOverlay::new();
    let nav = adw::NavigationView::new();
    toasts.set_child(Some(&nav));
    dialog.set_child(Some(&toasts));
    let go = gio::SimpleAction::new("continue", None);
    let this = Rc::new(Onboarding {
        dialog: dialog.clone(),
        nav: nav.clone(),
        toasts,
        win: win.downgrade(),
        look: RefCell::default(),
        items: RefCell::default(),
        plan: RefCell::default(),
        ready: Cell::new(false),
        finishing: Cell::new(false),
        go: go.clone(),
        buttons: RefCell::default(),
        switches: RefCell::default(),
        adding: RefCell::default(),
        folder_rows: RefCell::default(),
        importer: Rc::default(),
        runners: RefCell::default(),
    });
    dialog.insert_action_group("setup", Some(&actions(&this, &go)));
    nav.add(&looking_page());
    dialog.set_can_close(false);
    let weak = Rc::downgrade(&this);
    dialog.connect_close_attempt(move |dialog| match weak.upgrade() {
        Some(this) if !this.added() => confirm_skip(dialog),
        _ => dialog.force_close(),
    });
    let (weak, held) = (win.downgrade(), RefCell::new(Some(this.clone())));
    dialog.connect_closed(move |_| {
        let line = held.take().and_then(|this| this.report());
        if let Some(win) = weak.upgrade() {
            win.set_onboarded();
            if let Some(line) = line {
                win.toast(crate::dialogs::toast(&line));
            }
            win.show_first_game();
        }
    });
    dialog.present(Some(win));
    let weak = Rc::downgrade(&this);
    glib::spawn_future_local(async move {
        let found = look().await;
        let Some(this) = weak.upgrade() else { return };
        this.settle(found);
    });
}

fn actions(this: &Rc<Onboarding>, go: &gio::SimpleAction) -> gio::SimpleActionGroup {
    let group = gio::SimpleActionGroup::new();
    let weak = Rc::downgrade(this);
    go.connect_activate(move |_, _| {
        if let Some(this) = weak.upgrade() {
            this.next();
        }
    });
    group.add_action(go);
    let (close, weak) = (gio::SimpleAction::new("close", None), this.dialog.downgrade());
    close.connect_activate(move |_, _| {
        weak.upgrade().inspect(|dialog| {
            dialog.close();
        });
    });
    group.add_action(&close);
    let (choose, weak) = (gio::SimpleAction::new("choose", Some(glib::VariantTy::STRING)), Rc::downgrade(this));
    choose.connect_activate(move |_, way| {
        if let (Some(this), Some(way)) = (weak.upgrade(), way.and_then(|w| w.str().map(String::from))) {
            choose_way(&this, &way);
        }
    });
    group.add_action(&choose);
    let (folder, weak) = (gio::SimpleAction::new("use-folder", Some(glib::VariantTy::STRING)), Rc::downgrade(this));
    folder.connect_activate(move |_, dir| {
        if let (Some(this), Some(dir)) = (weak.upgrade(), dir.and_then(|d| d.str().map(String::from))) {
            set_games_root(&this, dir);
        }
    });
    group.add_action(&folder);
    let (pick, weak) = (gio::SimpleAction::new("pick", Some(glib::VariantTy::STRING)), Rc::downgrade(this));
    pick.connect_activate(move |_, id| {
        let (Some(this), Some(id)) = (weak.upgrade(), id.and_then(|i| i.str().map(String::from))) else { return };
        let switch = this.switches.borrow().iter().find(|(i, _)| *i == id).map(|(_, s)| s.clone());
        switch.inspect(|s| s.set_active(!s.is_active()));
    });
    group.add_action(&pick);
    group
}

fn confirm_skip(dialog: &adw::Dialog) {
    let ask =
        adw::AlertDialog::new(Some(&gettext("Skip Setup?")), Some(&gettext("It won’t open again by itself. First-Run Setup in Add Games brings it back.")));
    ask.add_responses(&[("keep", &gettext("_Keep Going")), ("skip", &gettext("_Skip"))]);
    ask.set_default_response(Some("keep"));
    ask.set_close_response("keep");
    let weak = dialog.downgrade();
    ask.connect_response(Some("skip"), move |_, _| {
        weak.upgrade().inspect(|dialog| dialog.force_close());
    });
    ask.present(Some(dialog));
}

/// The names a screen reader reads for a control: what it is and what it does.
fn named(widget: &impl IsA<gtk::Widget>, label: &str, description: &str) {
    widget.upcast_ref::<gtk::Widget>().update_property(&[gtk::accessible::Property::Label(label), gtk::accessible::Property::Description(description)]);
}

struct Step {
    page: adw::NavigationPage,
    button: gtk::Button,
}

/// A page of the flow: a header bar, a title and a line over the content, the button to go on in a bar of its own at
/// the foot, in view whatever the content's length.
fn step(tag: &str, title: &str, heading: &str, body: &str, content: &gtk::Widget, next: &str) -> Step {
    let column =
        gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(24).margin_top(12).margin_bottom(24).margin_start(12).margin_end(12).build();
    let head = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(8).build();
    let heading = gtk::Label::builder().label(heading).wrap(true).justify(gtk::Justification::Center).css_classes(["title-1"]).build();
    heading.update_property(&[gtk::accessible::Property::Description(body)]);
    let body = gtk::Label::builder().label(body).wrap(true).justify(gtk::Justification::Center).css_classes(["body", "dimmed"]).build();
    head.append(&heading);
    head.append(&body);
    column.append(&head);
    column.append(content);
    let button = gtk::Button::builder()
        .label(next)
        .use_underline(true)
        .halign(gtk::Align::Center)
        .action_name("setup.continue")
        .css_classes(["pill", "suggested-action"])
        .build();
    named(&button, &next.replace('_', ""), "");
    let bar = gtk::Box::builder().halign(gtk::Align::Center).margin_top(12).margin_bottom(12).build();
    bar.append(&button);
    let clamp = adw::Clamp::builder().maximum_size(480).child(&column).build();
    let scroll = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::Never).vexpand(true).child(&clamp).build();
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&adw::HeaderBar::builder().show_title(false).build());
    toolbar.set_content(Some(&scroll));
    toolbar.add_bottom_bar(&bar);
    let page = adw::NavigationPage::new(&toolbar, title);
    page.set_tag(Some(tag));
    Step { page, button }
}

fn looking_page() -> adw::NavigationPage {
    let status = adw::StatusPage::builder()
        .title(gettext("Looking for Your Games…"))
        .child(&adw::Spinner::builder().width_request(48).height_request(48).build())
        .build();
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&adw::HeaderBar::builder().show_title(false).build());
    toolbar.set_content(Some(&status));
    let page = adw::NavigationPage::new(&toolbar, &gettext("Welcome"));
    page.set_tag(Some("looking"));
    page
}

/// What discovery and the core said about this machine.
async fn look() -> (universe::discover::Setup, Vec<Value>, Value, Value) {
    // The first `sources()` of a process asks every store whether its sign-in still holds.
    backend::pinned(|core| async move {
        let setup = core.first_run().await;
        let sources = core.sources().await;
        let gog = if sources.iter().any(|s| s["id"] == "gog") { core.source_settings("gog", "").await.unwrap_or_default() } else { Value::Null };
        (setup, sources, core.settings().await, gog)
    })
    .await
}

impl Onboarding {
    /// The look is in: which launchers can come in, which pages have a question, and the first of them.
    fn settle(self: &Rc<Self>, found: (universe::discover::Setup, Vec<Value>, Value, Value)) {
        let (setup, everything, config, gog) = found;
        let mut look = Look {
            gog_dirs: setup.gog_dirs.clone(),
            first_root: config["paths"]["games_root"].as_str().unwrap_or_default().to_string(),
            stores: setup.stores.clone(),
            config,
            ..Look::default()
        };
        let writable = look.writable();
        look.disks = if writable { setup.disks.clone() } else { Vec::new() };
        look.sources = everything.iter().filter(|s| usable(s, writable)).cloned().collect();
        let gog_scan = gog["scan_dirs"].as_str().unwrap_or_default().to_string();
        let mut items: Vec<Item> = setup.launchers.iter().map(|l| launcher_item(l, &everything, &look, &gog_scan)).collect();
        for store in look.stores.iter().filter(|s| s.signed_in) {
            if !items.iter().any(|i| i.via == store.id && i.found) {
                items.push(Item::store(&store.id, &store.name, unusable(&store.id, &everything)));
            }
        }
        let plan = plan(items.iter().any(Item::tickable), !look.signable().is_empty(), !look.disks.is_empty());
        self.look.replace(look);
        self.items.replace(items);
        self.plan.replace(plan.clone());
        self.ready.set(true);
        self.nav.replace(&[page_for(self, plan[0])]);
    }
}

fn launcher_item(launcher: &Launcher, sources: &[Value], look: &Look, gog_scan: &str) -> Item {
    let via = Some(launcher.via.as_str()).filter(|via| !via.is_empty());
    let mut why = via.and_then(|via| unusable(via, sources));
    let mut importable = launcher.importable && why.is_none();
    if why.is_none() && !launcher.importable {
        why = Some(gettext("not importable yet"));
    }
    if let Some(block) = via.filter(|_| why.is_none() && !look.writable()).and_then(|via| blocked(via, sources, gog_scan, &look.gog_dirs, look.owner())) {
        why = Some(block);
        importable = false;
    }
    Item {
        id: launcher.id.clone(),
        name: launcher.name.clone(),
        via: launcher.via.clone(),
        dir: String::new(),
        games: launcher.games,
        titles: launcher.titles.clone(),
        found: launcher.found,
        importable,
        pseudo: false,
        why: why.unwrap_or_default(),
        picked: launcher.found && importable && launcher.games > 0,
        state: State::Idle,
    }
}

fn page_for(this: &Rc<Onboarding>, step: &'static str) -> adw::NavigationPage {
    let page = match step {
        "games" => games_page(this),
        "stores" => stores_page(this, this.look.borrow().signable()),
        "folders" => folders_page(this),
        _ => empty_page(this),
    };
    this.refresh_buttons();
    page
}

/// What each launcher found holds, ticked, and the runners they need.
fn games_page(this: &Rc<Onboarding>) -> adw::NavigationPage {
    let content = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(12).build();
    let group = adw::PreferencesGroup::new();
    this.switches.borrow_mut().clear();
    let sources = this.look.borrow().sources.clone();
    for item in this.items.borrow().iter().filter(|i| i.found) {
        if item.tickable() {
            let detail = pick_detail(item, &sources);
            let row = adw::SwitchRow::builder().use_markup(false).title(&item.name).subtitle(&detail).active(item.picked).build();
            named(&row, &item.name, &detail);
            if !item.titles.is_empty() {
                row.set_tooltip_text(Some(&item.titles.join(", ")));
            }
            let (weak, id) = (Rc::downgrade(this), item.id.clone());
            row.connect_active_notify(move |row| {
                let Some(this) = weak.upgrade() else { return };
                if let Some(item) = this.items.borrow_mut().iter_mut().find(|i| i.id == id) {
                    item.picked = row.is_active();
                }
                this.refresh_buttons();
            });
            this.switches.borrow_mut().push((item.id.clone(), row.clone()));
            group.add(&row);
        } else if item.games > 0 {
            let line = if item.why.is_empty() { plural_games(item.games) } else { format!("{} · {}", plural_games(item.games), item.why) };
            group.add(&crate::rows::plain(adw::ActionRow::builder().subtitle_lines(0).build(), &item.name, line));
        }
    }
    content.append(&group);
    content.append(&runners_group(this));
    let step = step(
        "games",
        &gettext("Add Your Games"),
        &gettext("Add Your Games"),
        &gettext("Found on this machine. Adding them moves nothing."),
        content.upcast_ref(),
        &next_label(this.last("games"), this.ticked()),
    );
    this.buttons.borrow_mut().push(("games", step.button.clone()));
    step.page
}

/// The runners the games need, each with Install (`components::act`, which asks first); read again as a component's job
/// starts or ends and after an import brought games. Hidden while none is needed.
fn runners_group(this: &Rc<Onboarding>) -> adw::PreferencesGroup {
    let group = adw::PreferencesGroup::builder().title(gettext("Game Apps Your Games Need")).visible(false).build();
    let rows: Rc<RefCell<Vec<adw::ActionRow>>> = Rc::default();
    let me: Rc<Again> = Rc::default();
    let (weak, again, win) = (group.downgrade(), me.clone(), this.win.clone());
    let load: Rc<dyn Fn()> = Rc::new(move || {
        let (weak, rows, again, win) = (weak.clone(), rows.clone(), again.clone(), win.clone());
        glib::spawn_future_local(async move {
            let listed = components::listing(false).await.unwrap_or_default();
            let Some(group) = weak.upgrade() else { return };
            let changed: Rc<dyn Fn()> = Rc::new(move || {
                let load = again.borrow().as_ref().and_then(Weak::upgrade);
                load.inspect(|load| load());
            });
            for row in rows.take() {
                group.remove(&row);
            }
            let picked = needed(&listed);
            group.set_visible(!picked.is_empty());
            let installing = win.upgrade().and_then(|win| win.app().job()).filter(|job| job.kind() == Kind::Component).map(|job| job.target());
            for c in picked {
                let used = c["used_by"].as_u64().unwrap_or(0) as u32;
                let line = ngettext("{} game needs it", "{} games need it", used).replace("{}", &used.to_string());
                let row = crate::rows::plain(adw::ActionRow::builder().build(), text(&c, "name"), line);
                if installing.as_deref() == Some(text(&c, "id").as_str()) {
                    row.set_subtitle(&gettext("Installing…"));
                    row.add_suffix(&adw::Spinner::new());
                } else {
                    let button = gtk::Button::builder().label(gettext("Install")).valign(gtk::Align::Center).build();
                    named(&button, &gettext("Install {}").replace("{}", &text(&c, "name")), "");
                    let changed = changed.clone();
                    button.connect_clicked(move |button| components::act(button, &c, "install", changed.clone()));
                    row.add_suffix(&button);
                }
                group.add(&row);
                rows.borrow_mut().push(row);
            }
        });
    });
    me.replace(Some(Rc::downgrade(&load)));
    this.runners.replace(Some(load.clone()));
    let handler = this.win.upgrade().map(|win| {
        let (app, load) = (win.app(), Rc::downgrade(&load));
        let handler = components::on_jobs(&app, move || {
            load.upgrade().inspect(|load| load());
        });
        (app.downgrade(), handler)
    });
    load();
    let held = RefCell::new(handler);
    group.connect_destroy(move |_| {
        if let Some((app, handler)) = held.take() {
            app.upgrade().inspect(|app| app.disconnect(handler));
        }
    });
    group
}

/// Lutris, the emulators' folders and a folder the player pointed at are imported; another launcher's installs are
/// adopted by the scan of the store `via` names, turned on first when `enable` says it is off (the GOG store's scan reads
/// Heroic's GOG folders too). The count, and the `(id, title)` of the games whose art is still to fetch.
async fn bring_in(via: &str, dir: &str, gog_dirs: Vec<String>, enable: bool) -> Result<(usize, Vec<(String, String)>), String> {
    let (via, dir) = (via.to_string(), dir.to_string());
    backend::pinned(move |core| async move {
        match via.as_str() {
            "lutris" => match core.import_lutris(true).await {
                Ok(r) => Ok((r.imported.len(), crate::jobs::titled(&core, r.imported).await)),
                Err(e) => Err(e),
            },
            "roms" => core.import_roms(true).await.map(|r| (r.imported.len(), r.imported.into_iter().map(|f| (f.id, f.title)).collect())),
            "folder" => core.import_folder(&dir, true).await.map(|r| (r.imported.len(), r.imported.into_iter().map(|f| (f.id, f.title)).collect())),
            store => {
                if enable {
                    core.enable_source(store, true).await?;
                }
                if store == "gog" {
                    let settings = core.source_settings("gog", "").await?;
                    let mut dirs: Vec<String> =
                        settings["scan_dirs"].as_str().unwrap_or_default().split(',').map(|d| d.trim().to_string()).filter(|d| !d.is_empty()).collect();
                    let before = dirs.len();
                    dirs.extend(gog_dirs.into_iter().filter(|d| !dirs.contains(d)).collect::<Vec<_>>());
                    if dirs.len() != before {
                        core.set_source_setting("gog", "", "scan_dirs", &dirs.join(",")).await?;
                    }
                }
                let found = core.source_scan(store, None).await?;
                Ok((found.len(), crate::jobs::titled(&core, found).await))
            }
        }
    })
    .await
    .map_err(|e| e.to_string())
}

/// The stores found on this machine that still ask for a sign-in, each with its account.
fn stores_page(this: &Rc<Onboarding>, stores: Vec<Value>) -> adw::NavigationPage {
    let content = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(18).build();
    for source in &stores {
        content.append(&account(this, source));
    }
    let step = step(
        "stores",
        &gettext("Stores"),
        &gettext("Your Stores"),
        &gettext("Sign in to see and install the games you own. Optional: you can sign in later in Settings."),
        content.upcast_ref(),
        &next_label(this.last("stores"), this.ticked()),
    );
    this.buttons.borrow_mut().push(("stores", step.button.clone()));
    step.page
}

/// A store's sign-in, which brings in the games that waited on it once it holds.
fn account(this: &Rc<Onboarding>, source: &Value) -> adw::PreferencesGroup {
    let name = text(source, "name");
    let weak = Rc::downgrade(this);
    let say: signin::Say = Rc::new(move |text: &str| {
        if let Some(this) = weak.upgrade() {
            this.say(text);
        }
    });
    let (weak, id) = (Rc::downgrade(this), text(source, "id"));
    let signed_in: signin::Say = Rc::new(move |_: &str| {
        if let Some(this) = weak.upgrade() {
            this.signed_in(&id);
        }
    });
    let group = signin::account_group(source, say, signed_in, true);
    group.set_title(&name);
    group
}

/// The SD card or second disk the games could install on, next to the folder they install in now.
fn folders_page(this: &Rc<Onboarding>) -> adw::NavigationPage {
    let content = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(12).build();
    let group = adw::PreferencesGroup::new();
    content.append(&group);
    fill_places(this, &group, &Rc::default());
    let step = step(
        "folders",
        &gettext("Install Folder"),
        &gettext("Where Games Install"),
        &gettext("New installs go here. Games already installed stay where they are."),
        content.upcast_ref(),
        &next_label(this.last("folders"), this.ticked()),
    );
    this.buttons.borrow_mut().push(("folders", step.button.clone()));
    step.page
}

fn fill_places(this: &Rc<Onboarding>, group: &adw::PreferencesGroup, rows: &Rc<RefCell<Vec<adw::ActionRow>>>) {
    for row in rows.borrow_mut().drain(..) {
        group.remove(&row);
    }
    let found = {
        let look = this.look.borrow();
        places(&look.first_root, &text(&look.config["paths"], "games_root"), &look.disks, &universe::paths::home().to_string_lossy())
    };
    for place in found {
        let row = crate::rows::plain(adw::ActionRow::builder().build(), &place.label, &place.detail);
        if place.in_use {
            row.add_suffix(&gtk::Image::from_icon_name("object-select-symbolic"));
            named(&row, &place.label, &gettext("In use. {}").replace("{}", &place.detail));
        } else {
            let button = gtk::Button::builder().label(gettext("Use")).valign(gtk::Align::Center).action_name("setup.use-folder").build();
            button.set_action_target_value(Some(&place.dir.to_variant()));
            named(&button, &gettext("Use {}").replace("{}", &place.label), &place.detail);
            row.add_suffix(&button);
        }
        group.add(&row);
        rows.borrow_mut().push(row);
    }
    this.folder_rows.replace(Some((group.clone(), rows.clone())));
}

fn set_games_root(this: &Rc<Onboarding>, dir: String) {
    let weak = Rc::downgrade(this);
    glib::spawn_future_local(async move {
        let result = backend::pinned(move |core| async move {
            core.set_setting("paths.games_root", &dir).await?;
            Ok::<_, universe::Error>(core.settings().await)
        })
        .await;
        let Some(this) = weak.upgrade() else { return };
        match result {
            Ok(config) => {
                this.look.borrow_mut().config = config;
                let held = this.folder_rows.borrow().clone();
                if let Some((group, rows)) = held {
                    fill_places(&this, &group, &rows);
                }
            }
            Err(e) => this.say(&e.to_string()),
        }
    });
}

fn ways() -> [(&'static str, String, String, &'static str); 2] {
    [
        ("file", gettext("Add a Game File"), gettext("A game or an emulator file on this machine, such as a .gba or .iso."), "document-open-symbolic"),
        ("roms", gettext("Choose a ROM Folder"), gettext("Every game your emulators can play in that folder."), "folder-open-symbolic"),
    ]
}

/// Nothing found: the two ways of bringing games in. A store is offered when its launcher is found, never here.
fn empty_page(this: &Rc<Onboarding>) -> adw::NavigationPage {
    let content = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(12).build();
    let group = adw::PreferencesGroup::new();
    for (way, title, detail, icon) in ways() {
        let row = crate::rows::plain(adw::ActionRow::builder().activatable(true).subtitle_lines(0).build(), &title, &detail);
        row.add_prefix(&gtk::Image::from_icon_name(icon));
        row.add_suffix(&gtk::Image::from_icon_name("go-next-symbolic"));
        row.set_action_name(Some("setup.choose"));
        row.set_action_target_value(Some(&way.to_variant()));
        named(&row, &title, &detail);
        group.add(&row);
    }
    content.append(&group);
    let step = step(
        "empty",
        &gettext("Add Games"),
        &gettext("Add Your Games"),
        &gettext("No games in the usual places. Add some yourself."),
        content.upcast_ref(),
        &next_label(true, false),
    );
    this.buttons.borrow_mut().push(("empty", step.button.clone()));
    step.page
}

fn choose_way(this: &Rc<Onboarding>, way: &str) {
    match way {
        "file" => {
            if let Some(win) = this.win.upgrade() {
                crate::dialogs::add_game::present(&win);
            }
        }
        "roms" => {
            let dialog = gtk::FileDialog::builder().title(gettext("Choose a ROM Folder")).modal(true).build();
            let weak = Rc::downgrade(this);
            dialog.select_folder(this.dialog.root().and_downcast::<gtk::Window>().as_ref(), gio::Cancellable::NONE, move |result| {
                let (Some(this), Some(path)) = (weak.upgrade(), result.ok().and_then(|f| f.path())) else { return };
                import_folder(&this, &path.to_string_lossy());
            });
        }
        _ => {}
    }
}

/// A ROM folder the player pointed at: what the installed emulators play in it joins the library.
fn import_folder(this: &Rc<Onboarding>, path: &str) {
    let item = Item::folder(path);
    let id = item.id.clone();
    this.items.borrow_mut().push(item);
    this.begin_adding();
    this.start(&id);
}

/// The games on their way, a row for each, until the last is in.
fn adding_page(this: &Rc<Onboarding>) -> adw::NavigationPage {
    let content = gtk::Box::builder().orientation(gtk::Orientation::Vertical).spacing(12).build();
    let group = adw::PreferencesGroup::new();
    content.append(&group);
    this.adding.replace(Some((group, Vec::new())));
    let step = step(
        "adding",
        &gettext("Adding"),
        &gettext("Adding Your Games"),
        &gettext("They keep arriving in the library if you leave now."),
        content.upcast_ref(),
        &next_label(true, false),
    );
    step.button.set_visible(false);
    step.page.set_can_pop(false);
    this.refresh_adding();
    step.page
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_launchers_games_go_to_the_store_its_via_names_when_that_store_can_run() {
        let sources = [
            serde_json::json!({"id": "gog", "available": true, "enabled": true}),
            serde_json::json!({"id": "epic", "available": true, "enabled": false}),
            serde_json::json!({"id": "steam", "available": false, "missing": ["steam"]}),
        ];
        assert_eq!(unusable("lutris", &sources), None, "an importer needs no store");
        assert_eq!(unusable("epic", &sources), None, "a store that is off is turned on");
        assert_eq!(unusable("steam", &sources).as_deref(), Some("needs steam"));
        assert_eq!(unusable("itch", &sources).as_deref(), Some("itch is not available here"));
        assert!(signed_out(&sources[0]) && !signed_out(&sources[1]), "off is not signed out: adopting turns it on");
    }

    #[test]
    fn a_read_only_config_names_what_to_write_before_anything_is_tried() {
        let sources =
            [serde_json::json!({"id": "gog", "name": "GOG", "enabled": true}), serde_json::json!({"id": "epic", "name": "Epic Games", "enabled": false})];
        let heroic = ["/mnt/games/PC".to_string()];
        assert_eq!(blocked("lutris", &sources, "", &heroic, "home-manager"), None, "an importer writes no setting");
        assert!(blocked("epic", &sources, "", &heroic, "home-manager").is_some_and(|b| b.contains("sources.enabled") && b.contains("home-manager")));
        assert!(blocked("gog", &sources, "", &heroic, "config.toml").is_some_and(|b| b.contains("/mnt/games/PC") && b.contains("config.toml")));
        assert_eq!(blocked("gog", &sources, "/mnt/games/PC", &heroic, "config.toml"), None, "the folder is there already");
    }

    #[test]
    fn a_page_shows_only_when_it_has_something_to_ask() {
        assert_eq!(plan(true, true, true), ["games", "stores", "folders"]);
        assert_eq!(plan(true, false, false), ["games"]);
        assert_eq!(plan(false, true, false), ["stores"]);
        assert_eq!(plan(false, false, false), ["empty"], "nothing found gives the two choices");
        assert_eq!(plan(false, false, true), ["folders", "empty"]);
    }

    #[test]
    fn the_last_pages_button_says_what_it_does() {
        assert_eq!(next_label(false, true), "_Continue");
        assert_eq!(next_label(true, true), "_Add Games");
        assert_eq!(next_label(true, false), "_Finish");
    }

    #[test]
    fn the_result_says_what_came_in_and_which_store_still_waits() {
        assert_eq!(result_line(2, &[]), "2 games added.");
        assert_eq!(result_line(1, &["GOG".into()]), "1 game added. Sign in to GOG to bring in the rest.");
        assert_eq!(result_line(0, &[]), "No games came in.");
    }

    #[test]
    fn games_install_to_the_default_folder_unless_an_sd_card_holds_them() {
        let sd = Disk { dir: "/run/media/deck/SD".into(), label: "SD".into(), kind: "sd".into(), free: 100 << 30, total: 128 << 30 };
        let found = places("/home/me/Games", "/home/me/Games", std::slice::from_ref(&sd), "/home/me");
        assert_eq!(found.iter().map(|p| (p.dir.as_str(), p.in_use)).collect::<Vec<_>>(), [("/home/me/Games", true), ("/run/media/deck/SD/Games", false)]);
        assert_eq!((found[0].label.as_str(), found[0].detail.as_str()), ("Default Folder", "~/Games"), "the role is the title, the path the detail");
        assert_eq!((found[1].label.as_str(), found[1].detail.as_str()), ("SD Card · SD", "100 GB free of 128 GB"));
        let on_card = places("/home/me/Games", "/run/media/deck/SD/Games", &[sd], "/home/me");
        assert_eq!(on_card.iter().map(|p| (p.dir.as_str(), p.in_use)).collect::<Vec<_>>(), [("/home/me/Games", false), ("/run/media/deck/SD/Games", true)]);
    }

    #[test]
    fn the_stores_page_offers_only_the_stores_found_here_that_ask_for_a_sign_in() {
        let store = |id: &str, signed_in: bool| Store { id: id.into(), name: id.into(), signed_in, ..Store::default() };
        let source = |id: &str, enabled: bool, available: bool| serde_json::json!({"id": id, "enabled": enabled, "available": available});
        let look = Look {
            stores: vec![store("gog", false), store("epic", true), store("itch", false), store("amazon", false), store("steam", false)],
            sources: vec![
                source("gog", true, true),
                source("epic", true, true),
                source("itch", false, true),
                source("amazon", true, false),
                source("itch2", true, true),
            ],
            config: serde_json::json!({"config_writable": true}),
            ..Look::default()
        };
        let ids: Vec<String> = look.signable().iter().map(|s| text(s, "id")).collect();
        assert_eq!(ids, ["gog"], "not a store signed in, off, missing its programs, unknown here or not found on this machine");
    }

    #[test]
    fn a_launcher_promises_a_sign_in_only_when_its_store_is_one_the_setup_offers() {
        let item = |via: &str| Item { via: via.into(), games: 2, ..Item::store(via, via, None) };
        let sources = [
            serde_json::json!({"id": "gog", "name": "GOG", "enabled": true, "available": true, "logged_in": false}),
            serde_json::json!({"id": "epic", "name": "Epic Games", "enabled": false, "available": true, "logged_in": false}),
            serde_json::json!({"id": "itch", "name": "itch.io", "enabled": true, "available": true, "logged_in": true}),
        ];
        assert!(pick_detail(&item("gog"), &sources).contains("sign in to GOG"));
        assert!(!pick_detail(&item("epic"), &sources).contains("sign in"), "a store that is off has no sign-in here: adopting turns it on");
        assert!(!pick_detail(&item("itch"), &sources).contains("sign in"));
        assert!(!pick_detail(&item("lutris"), &sources).contains("sign in"));
    }

    #[test]
    fn nothing_found_offers_only_ways_that_lead_somewhere() {
        assert_eq!(ways().map(|w| w.0), ["file", "roms"], "a store is offered with its launcher, on the page that signs it in");
    }

    #[test]
    fn a_store_the_player_is_signed_in_to_is_offered_when_it_can_run() {
        let ok = Item::store("epic", "Epic Games", None);
        assert!(ok.tickable() && ok.picked, "its games come in with the rest, ticked");
        assert!(!Item::store("steam", "Steam", Some("needs steam".into())).tickable());
        assert!(!Item::folder("/mnt/ROMs").tickable(), "a folder the player chose goes in at once");
        assert_eq!(Item::folder("/mnt/ROMs/").name, "ROMs");
    }

    #[test]
    fn the_runners_offered_are_the_ones_a_game_waits_on() {
        let listed = [
            serde_json::json!({"id": "eden", "kind": "emulator", "proposal": "install"}),
            serde_json::json!({"id": "ge-proton", "kind": "proton", "proposal": "newer"}),
            serde_json::json!({"id": "gogdl", "kind": "tool", "proposal": "install"}),
        ];
        assert_eq!(needed(&listed).iter().map(|c| text(c, "id")).collect::<Vec<_>>(), ["eden"], "a runner to install, not a newer build nor a tool");
    }
}
