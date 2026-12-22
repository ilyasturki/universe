use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

use adw::prelude::*;
use gettextrs::gettext;
use gtk::{gio, glib};
use serde_json::Value;

use crate::app::Application;
use crate::backend;
use crate::components::{toast, Ask};
use crate::dialogs::preferences::text;

const KINDS: [&str; 3] = ["module", "source", "theme"];

fn does(kind: &str) -> String {
    match kind {
        "source" => gettext("Adds a store to sign in to, download from and install games from."),
        "theme" => gettext("Changes how Universe Big Screen looks. Pick it there, in Settings › Appearance."),
        _ => gettext("Adds a feature that runs its own programs around your games."),
    }
}

/// What a row says beside its name: withdrawn, installed, an update, or why it cannot be installed.
pub fn state(row: &Value) -> String {
    let (update, installed) = (text(row, "update"), row["installed"] == true);
    match () {
        _ if !text(row, "withdrawn").is_empty() => gettext("Withdrawn"),
        _ if installed && !update.is_empty() => gettext("Update {}").replace("{}", &update),
        _ if installed && text(row, "origin") == "unlisted" => gettext("Installed · Unlisted"),
        _ if installed => gettext("Installed"),
        _ if !text(row, "incompatible").is_empty() => gettext("Incompatible"),
        _ => String::new(),
    }
}

/// What the add-on's page offers; `changed`: its link served another file on the last check.
pub fn actions(row: &Value, changed: bool) -> Vec<&'static str> {
    if row["installed"] != true {
        return if text(row, "incompatible").is_empty() { vec!["install"] } else { Vec::new() };
    }
    let from = text(row, "from");
    let checkable = text(row, "origin") == "unlisted" && from.contains("://") && !from.starts_with("file:");
    let update = match () {
        _ if changed => Some("replace"),
        _ if !text(row, "update").is_empty() => Some("update"),
        _ if checkable => Some("check"),
        _ => None,
    };
    update.into_iter().chain(["remove"]).collect()
}

/// The confirmation before `action` (`install`, `update`, `replace`, `remove`): that it runs with your rights, on a line
/// nothing of the add-on shares, who wrote it, where it comes from and what it replaces.
pub fn ask(row: &Value, action: &str, index: &str, found: &Value) -> Ask {
    let name = text(row, "name");
    if action == "remove" {
        let body = gettext("Universe deletes it and turns it off. {} cannot run until it is installed again.").replace("{}", &name);
        return Ask { heading: gettext("Remove {}?").replace("{}", &name), body, yes: gettext("_Remove"), destructive: true };
    }
    let listed = row["listed"] == true && text(row, "origin") != "unlisted";
    let origin = if listed {
        gettext("From the index at {}").replace("{}", &universe::extensions::host(index))
    } else {
        gettext("Unlisted, from {}").replace("{}", &universe::extensions::host(&text(row, "from")))
    };
    let by = Some(text(found, "by")).filter(|by| !by.is_empty()).unwrap_or_else(|| text(row, "by"));
    let mut body = format!("{}\n\n{by}\n{origin}", text(row, "trust"));
    let installed = text(row, "installed_version");
    let (heading, yes) = match action {
        "update" => {
            body += &format!("\n{}", gettext("Replaces {}, installed now").replace("{}", &installed));
            (gettext("Update {} to {}?").replacen("{}", &name, 1).replacen("{}", &text(row, "update"), 1), gettext("_Update"))
        }
        "replace" => {
            let line = gettext("Replaces {installed} with {version}, a new file at its address");
            body += &format!("\n{}", line.replace("{installed}", &installed).replace("{version}", &text(found, "version")));
            (gettext("Replace {}?").replace("{}", &name), gettext("_Replace"))
        }
        _ => (gettext("Install {}?").replace("{}", &name), gettext("_Install")),
    };
    Ask { heading, body, yes, destructive: false }
}

/// An add-on's open page: its id, the page and the groups drawn on it.
type Opened = (String, glib::WeakRef<adw::PreferencesPage>, Vec<adw::PreferencesGroup>);

/// What the player is told of the add-ons found withdrawn, None without any.
pub fn withdrawn(rows: &[Value]) -> Option<String> {
    let [first, rest @ ..] = rows else { return None };
    if rest.is_empty() {
        let line = gettext("{} was withdrawn from the registry and turned off: {}");
        return Some(line.replacen("{}", &text(first, "name"), 1).replacen("{}", &text(first, "reason"), 1));
    }
    let names: Vec<String> = rows.iter().map(|r| text(r, "name")).collect();
    Some(gettext("{} were withdrawn from the registry and turned off").replace("{}", &names.join(", ")))
}

/// The add-ons over the dialog: what the list and the page of one add-on share.
struct Store {
    dialog: glib::WeakRef<adw::PreferencesDialog>,
    listing: RefCell<Value>,
    /// The links found serving another file, by id.
    found: RefCell<HashMap<String, Value>>,
    kind: RefCell<String>,
    list: glib::WeakRef<adw::PreferencesPage>,
    banner: glib::WeakRef<adw::Banner>,
    rows: RefCell<Option<adw::PreferencesGroup>>,
    open: RefCell<Option<Opened>>,
    changed: Rc<dyn Fn()>,
}

fn entry(listing: &Value, id: &str) -> Option<Value> {
    listing["extensions"].as_array()?.iter().find(|r| text(r, "id") == id).cloned()
}

/// Every add-on on a subpage of `dialog`, opened on `kind` (`module` or `source`); `changed` hears each install, update
/// and removal.
pub fn present(dialog: &adw::PreferencesDialog, kind: &'static str, changed: Rc<dyn Fn()>) {
    let page = adw::PreferencesPage::builder().name("addons").build();
    let filter = adw::ToggleGroup::new();
    for (name, label) in [("", gettext("All")), ("module", gettext("Features")), ("source", gettext("Stores")), ("theme", gettext("Looks"))] {
        filter.add(adw::Toggle::builder().name(name).label(label).build());
    }
    filter.set_active_name(Some(kind));
    let banner = adw::Banner::new("");
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&adw::HeaderBar::builder().title_widget(&filter).build());
    toolbar.add_top_bar(&banner);
    toolbar.set_content(Some(&page));
    let shown = adw::NavigationPage::new(&toolbar, &gettext("Add-ons"));
    dialog.push_subpage(&shown);
    let store = Rc::new(Store {
        dialog: dialog.downgrade(),
        listing: RefCell::default(),
        found: RefCell::default(),
        kind: RefCell::new(kind.to_string()),
        list: page.downgrade(),
        banner: banner.downgrade(),
        rows: RefCell::default(),
        open: RefCell::default(),
        changed,
    });
    let weak = Rc::downgrade(&store);
    let show = gio::SimpleAction::new("open", Some(glib::VariantTy::STRING));
    show.connect_activate(move |_, id| {
        if let (Some(store), Some(id)) = (weak.upgrade(), id.and_then(|v| v.get::<String>())) {
            open(&store, &id);
        }
    });
    // The open page's buttons, by name so that a script can press them.
    let run = gio::SimpleAction::new("act", Some(glib::VariantTy::STRING));
    let weak = Rc::downgrade(&store);
    run.connect_activate(move |_, action| {
        let (Some(store), Some(action)) = (weak.upgrade(), action.and_then(|v| v.get::<String>())) else { return };
        let Some((id, page)) = store.open.borrow().as_ref().map(|(id, page, _)| (id.clone(), page.clone())) else { return };
        if let Some(page) = page.upgrade() {
            act(&store, page.upcast_ref(), &id, &action);
        }
    });
    let actions = gio::SimpleActionGroup::new();
    actions.add_action(&show);
    actions.add_action(&run);
    dialog.insert_action_group("addons", Some(&actions));
    let weak = Rc::downgrade(&store);
    filter.connect_active_name_notify(move |filter| {
        let Some(store) = weak.upgrade() else { return };
        store.kind.replace(filter.active_name().unwrap_or_default().to_string());
        list(&store);
    });
    // The page holds the store; dropping the groups breaks the cycle its rows close.
    let held = RefCell::new(Some(store.clone()));
    shown.connect_destroy(move |_| {
        if let Some(store) = held.take() {
            drop(store.rows.take());
            drop(store.open.take());
        }
    });
    let spinner = adw::PreferencesGroup::new();
    spinner.add(&adw::Spinner::builder().height_request(48).margin_top(24).build());
    page.add(&spinner);
    store.rows.replace(Some(spinner));
    fetch(&store);
}

fn fetch(store: &Rc<Store>) {
    let (weak, changed) = (Rc::downgrade(store), store.changed.clone());
    glib::spawn_future_local(async move {
        let listing = backend::call(|core| async move { core.extensions().await }).await;
        let listing = listing.unwrap_or_else(|e| serde_json::json!({"index": {"url": "", "error": e.to_string()}, "extensions": []}));
        // The core tells once: said even with the page closed by now.
        if let Some(said) = withdrawn(listing["withdrawn"].as_array().map_or(&[], |rows| rows)) {
            if let Some(app) = gio::Application::default().and_downcast::<Application>() {
                app.say(&said);
            }
            changed();
        }
        let Some(store) = weak.upgrade() else { return };
        store.listing.replace(listing);
        list(&store);
        detail(&store);
    });
}

fn thumbnail(url: &str, width: i32) -> gtk::Picture {
    let picture = gtk::Picture::builder().width_request(width).height_request(width * 9 / 16).content_fit(gtk::ContentFit::Cover).can_shrink(true).build();
    picture.set_valign(gtk::Align::Center);
    picture.set_overflow(gtk::Overflow::Hidden);
    picture.add_css_class("card");
    let (weak, url) = (picture.downgrade(), url.to_string());
    glib::spawn_future_local(async move {
        let file = backend::call(move |_| async move { universe::extensions::picture(&url).await }).await;
        if let (Some(picture), Ok(file)) = (weak.upgrade(), file) {
            picture.set_filename(Some(file));
        }
    });
    picture
}

fn list(store: &Rc<Store>) {
    let (Some(page), Some(banner)) = (store.list.upgrade(), store.banner.upgrade()) else { return };
    let listing = store.listing.borrow().clone();
    if listing.is_null() {
        return;
    }
    if let Some(old) = store.rows.take() {
        page.remove(&old);
    }
    let group = adw::PreferencesGroup::new();
    page.add(&group);
    store.rows.replace(Some(group.clone()));
    let error = text(&listing["index"], "error");
    let stale = listing["index"]["stale"] == true;
    banner.set_title(&gettext("Offline. Showing the list last seen."));
    banner.set_revealed(stale);
    if !error.is_empty() && !stale {
        let retry = gtk::Button::builder().label(gettext("_Try Again")).use_underline(true).valign(gtk::Align::Center).build();
        let weak = Rc::downgrade(store);
        retry.connect_clicked(move |_| {
            if let Some(store) = weak.upgrade() {
                fetch(&store);
            }
        });
        let row = crate::rows::plain(adw::ActionRow::new(), gettext("Couldn’t load add-ons"), &error);
        row.add_suffix(&retry);
        group.add(&row);
    }
    let kind = store.kind.borrow().clone();
    let mut none = true;
    for wanted in KINDS.iter().filter(|k| kind.is_empty() || kind == **k) {
        for entry in listing["extensions"].as_array().into_iter().flatten().filter(|r| text(r, "kind") == *wanted) {
            none = false;
            let line = [text(entry, "author"), text(entry, "description")].into_iter().filter(|p| !p.is_empty()).collect::<Vec<_>>().join(" · ");
            let row = crate::rows::plain(adw::ActionRow::builder().activatable(true).build(), text(entry, "name"), line);
            row.set_subtitle_lines(1);
            let picture = text(entry, "screenshot");
            if !picture.is_empty() {
                row.add_prefix(&thumbnail(&picture, 96));
            }
            row.add_suffix(&gtk::Label::builder().label(state(entry)).valign(gtk::Align::Center).css_classes(["dimmed"]).build());
            row.add_suffix(&gtk::Image::from_icon_name("go-next-symbolic"));
            row.set_action_target_value(Some(&text(entry, "id").to_variant()));
            row.set_action_name(Some("addons.open"));
            group.add(&row);
        }
    }
    if none && error.is_empty() {
        group.add(&crate::rows::plain(adw::ActionRow::new(), gettext("No add-ons of this kind yet"), String::new()));
    }
}

fn open(store: &Rc<Store>, id: &str) {
    let Some(dialog) = store.dialog.upgrade() else { return };
    let page = adw::PreferencesPage::new();
    let toolbar = adw::ToolbarView::new();
    toolbar.add_top_bar(&adw::HeaderBar::builder().show_title(false).build());
    toolbar.set_content(Some(&page));
    let name = entry(&store.listing.borrow(), id).map(|e| text(&e, "name")).filter(|n| !n.is_empty()).unwrap_or_else(|| id.to_string());
    store.open.replace(Some((id.to_string(), page.downgrade(), Vec::new())));
    detail(store);
    dialog.push_subpage(&adw::NavigationPage::new(&toolbar, &name));
}

fn fact(title: String, value: String) -> adw::ActionRow {
    let row = crate::rows::plain(adw::ActionRow::new(), title, value);
    row.add_css_class("property");
    row.set_subtitle_selectable(true);
    row
}

fn detail(store: &Rc<Store>) {
    let Some((id, weak_page, old)) = store.open.take() else { return };
    let Some(page) = weak_page.upgrade() else { return };
    for group in old {
        page.remove(&group);
    }
    let mut groups = Vec::new();
    let found = store.found.borrow().get(&id).cloned();
    if let Some(row) = entry(&store.listing.borrow(), &id) {
        let kind = text(&row, "kind");
        let withdrawn = text(&row, "withdrawn");
        let warning = if !withdrawn.is_empty() {
            Some((gettext("Withdrawn from the registry and turned off"), withdrawn))
        } else {
            Some((gettext("Incompatible"), text(&row, "incompatible"))).filter(|(_, why)| !why.is_empty())
        };
        if let Some((title, why)) = warning {
            let line = fact(title, why);
            line.add_css_class("error");
            let group = adw::PreferencesGroup::new();
            group.add(&line);
            groups.push(group);
        }
        let head = adw::PreferencesGroup::builder().title(glib::markup_escape_text(&text(&row, "name"))).build();
        head.set_description(Some(&glib::markup_escape_text(&text(&row, "description"))));
        let buttons = adw::WrapBox::builder().child_spacing(8).line_spacing(8).build();
        for action in actions(&row, found.is_some()) {
            let label = match action {
                "install" => gettext("_Install"),
                "update" => gettext("_Update to {}").replace("{}", &text(&row, "update").replace('_', "__")),
                "replace" => gettext("_Replace With the New File…"),
                "check" => gettext("_Check for a New Version"),
                _ => gettext("Re_move…"),
            };
            let button = gtk::Button::builder().label(label).use_underline(true).build();
            if matches!(action, "install" | "update" | "replace") {
                button.add_css_class("suggested-action");
            }
            button.set_action_target_value(Some(&action.to_variant()));
            button.set_action_name(Some("addons.act"));
            buttons.append(&button);
        }
        head.add(&buttons);
        let picture = text(&row, "screenshot");
        if !picture.is_empty() {
            let shot = thumbnail(&picture, 480);
            shot.set_content_fit(gtk::ContentFit::Contain);
            shot.remove_css_class("card");
            shot.set_margin_top(12);
            head.add(&shot);
        }
        groups.push(head);

        let about = adw::PreferencesGroup::new();
        let size = row["size"].as_u64().filter(|s| *s > 0).map(|s| glib::format_size(s).to_string()).unwrap_or_default();
        let license = text(&row, "license");
        let installed = text(&row, "installed_version");
        for (title, value) in [
            (gettext("Who wrote it"), text(&row, "by")),
            (gettext("What it can reach"), text(&row, "trust")),
            (gettext("What it does"), does(&kind)),
            (gettext("Licence"), if license.is_empty() { gettext("Not stated") } else { license }),
            (gettext("Version"), Some(text(&row, "version")).filter(|v| *v != installed).unwrap_or_default()),
            (gettext("Installed version"), installed),
            (gettext("Download size"), size),
        ] {
            if !value.is_empty() {
                about.add(&fact(title, value));
            }
        }
        let source = text(&row, "source");
        let line = fact(gettext("Source"), if source.is_empty() { gettext("Not stated") } else { source.clone() });
        if source.starts_with("https://") {
            line.set_activatable(true);
            line.add_suffix(&gtk::Image::from_icon_name("adw-external-link-symbolic"));
            line.connect_activated(move |line| {
                let window = line.root().and_downcast::<gtk::Window>();
                gtk::UriLauncher::new(&source).launch(window.as_ref(), gtk::gio::Cancellable::NONE, |_| {});
            });
        }
        about.add(&line);
        groups.push(about);
    } else {
        groups.push(adw::PreferencesGroup::builder().description(gettext("No longer listed")).build());
    }
    for group in &groups {
        page.add(group);
    }
    store.open.replace(Some((id, weak_page, groups)));
}

/// Every action but the check asks first.
fn act(store: &Rc<Store>, anchor: &gtk::Widget, id: &str, action: &str) {
    let Some(action) = ["install", "update", "replace", "check", "remove"].into_iter().find(|a| *a == action) else { return };
    let listing = store.listing.borrow().clone();
    let Some(row) = entry(&listing, id) else { return };
    let found = store.found.borrow().get(id).cloned().unwrap_or_default();
    if action == "check" {
        return run(store, anchor, &row, action, String::new());
    }
    let question = ask(&row, action, &text(&listing["index"], "url"), &found);
    let dialog = adw::AlertDialog::new(Some(&question.heading), Some(&question.body));
    let keeps = question.destructive || action == "replace";
    let no = if keeps { gettext("_Keep It") } else { gettext("_Not Now") };
    dialog.add_responses(&[("no", &no), ("yes", &question.yes)]);
    dialog.set_response_appearance("yes", if question.destructive { adw::ResponseAppearance::Destructive } else { adw::ResponseAppearance::Suggested });
    dialog.set_default_response(Some("no"));
    dialog.set_close_response("no");
    let (weak, weak_anchor, accept) = (Rc::downgrade(store), anchor.downgrade(), text(if action == "replace" { &found } else { &row }, "token"));
    dialog.connect_response(Some("yes"), move |_, _| {
        if let (Some(store), Some(anchor)) = (weak.upgrade(), weak_anchor.upgrade()) {
            run(&store, &anchor, &row, action, accept.clone());
        }
    });
    dialog.present(Some(anchor));
}

fn run(store: &Rc<Store>, anchor: &gtk::Widget, row: &Value, action: &'static str, accept: String) {
    let (id, name) = (text(row, "id"), text(row, "name"));
    let busy = match action {
        "remove" => gettext("Removing {}…"),
        "check" => gettext("Checking {}…"),
        _ => gettext("Installing {}…"),
    };
    toast(anchor, &busy.replace("{}", &name));
    anchor.set_sensitive(false);
    let (weak, weak_anchor, dialog) = (Rc::downgrade(store), anchor.downgrade(), store.dialog.clone());
    let changed = store.changed.clone();
    glib::spawn_future_local(async move {
        let which = id.clone();
        let result = backend::pinned(move |core| async move {
            match action {
                "install" => core.extension_install(&which, &accept, None).await,
                "remove" => core.extension_remove(&which).await.map(|_| Value::Null),
                _ => core.extension_update(&which, &accept, None).await.map(Value::from),
            }
        })
        .await;
        let waits = |u: &&Value| u["changed"] == true;
        let mut new_file = result.as_ref().ok().and_then(|v| v.as_array().map_or(Some(v).filter(waits), |rows| rows.iter().find(waits)).cloned());
        // The list, fetched again below, holds the entry to ask about.
        let relisted = matches!(action, "install" | "update") && new_file.take().is_some();
        let said = match (&result, action) {
            (Err(e), _) => e.to_string(),
            (Ok(_), _) if relisted => gettext("{} changed in the index since you were asked: nothing was installed").replace("{}", &name),
            (Ok(_), "remove") => gettext("Removed {}").replace("{}", &name),
            (Ok(_), "install") => gettext("Installed {}").replace("{}", &name),
            (Ok(_), _) if new_file.is_some() => gettext("{} has a new file at its address").replace("{}", &name),
            (Ok(_), "check") => gettext("{} is up to date").replace("{}", &name),
            (Ok(_), _) => gettext("Updated {}").replace("{}", &name),
        };
        if let Some(dialog) = dialog.upgrade() {
            toast(dialog.upcast_ref(), &said);
        }
        if let Some(anchor) = weak_anchor.upgrade() {
            anchor.set_sensitive(true);
        }
        let Some(store) = weak.upgrade() else { return changed() };
        match new_file {
            Some(found) => drop(store.found.borrow_mut().insert(id, found)),
            None if result.is_ok() => drop(store.found.borrow_mut().remove(&id)),
            None => {}
        }
        changed();
        fetch(&store);
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn row(installed: bool, origin: &str, update: &str) -> Value {
        json!({"id": "now-playing", "kind": "module", "name": "Now Playing", "trust": "It runs with your rights.", "by": "By Ada",
            "version": "1.2.0", "size": 48000, "listed": true, "installed": installed, "installed_version": "", "origin": origin,
            "from": "https://example.org/now-playing.tar.gz", "update": update, "incompatible": "", "withdrawn": ""})
    }

    #[test]
    fn a_page_offers_by_state_and_each_confirmation_says_who_wrote_it_and_its_origin() {
        let index = "https://raw.githubusercontent.com/ilyasturki/universe-extensions/index/index.json";
        let install = ask(&row(false, "", ""), "install", index, &Value::Null);
        assert!(
            !install.destructive && install.body.starts_with("It runs with your rights.\n\nBy Ada\n") && install.body.contains("raw.githubusercontent.com"),
            "{}",
            install.body
        );
        let replace = ask(&row(true, "unlisted", ""), "replace", index, &json!({"version": "2.0.0", "by": "Its author changed: Eve, before Ada"}));
        assert!(
            replace.body.contains("Eve")
                && replace.body.contains("2.0.0")
                && replace.body.contains("example.org")
                && !replace.body.contains("raw.githubusercontent.com")
        );
        assert!(ask(&row(true, "registry", ""), "remove", index, &Value::Null).destructive);

        assert_eq!(actions(&row(false, "", ""), false), ["install"]);
        assert_eq!(actions(&row(true, "registry", "1.3.0"), false), ["update", "remove"]);
        assert_eq!(actions(&row(true, "unlisted", ""), false), ["check", "remove"]);
        assert_eq!(actions(&row(true, "unlisted", ""), true), ["replace", "remove"]);
        assert_eq!(actions(&row(true, "registry", "1.3.0"), true), ["replace", "remove"], "an update that asks again");
        assert_eq!(state(&row(true, "registry", "1.3.0")), "Update 1.3.0");
        assert_eq!(state(&row(true, "unlisted", "")), "Installed · Unlisted");
    }
}
