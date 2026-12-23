//! The registry's withdrawals, kept on disk: what a list withdrew runs nowhere, whichever app read that list and offline too.

use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};
use std::time::Duration;

use serde::{Deserialize, Serialize};

use crate::extensions::{Installed, Removed};
use crate::{components, paths, plain, Result};

/// At a launch, an older list is read again.
pub const OLD: Duration = Duration::from_secs(6 * 3600);

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
pub(crate) struct Known {
    /// By index URL.
    lists: BTreeMap<String, List>,
    /// `<kind>/<id>` of the installs the player was told about.
    told: BTreeSet<String>,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct List {
    /// Unix seconds.
    read_at: i64,
    /// Reasons by id.
    removed: BTreeMap<String, String>,
}

fn file() -> PathBuf {
    paths::state_home().join("extensions-withdrawn.json")
}

/// The same bytes beside it, read when the file is damaged or gone.
fn copy() -> PathBuf {
    file().with_extension("json.bak")
}

fn save(known: &Known) -> Result<()> {
    let bytes = serde_json::to_vec_pretty(known)?;
    components::write_atomic(&copy(), &bytes)?;
    components::write_atomic(&file(), &bytes)
}

fn parsed(path: &Path) -> Option<Known> {
    serde_json::from_slice(&std::fs::read(path).ok()?).ok()
}

/// What is wrong with the list on disk, "" when it reads.
pub(crate) fn damage() -> String {
    if !file().exists() || parsed(&file()).is_some() {
        return String::new();
    }
    let rest = if parsed(&copy()).is_some() { "its copy is used" } else { "nor does its copy: no withdrawal is known until the registry is read again" };
    format!("{} does not read, {rest}", file().display())
}

/// The file changed by one process at a time; what `change` returns, even when it could not be written.
fn change<T>(change: impl FnOnce(&mut Known) -> T) -> T {
    let locked = || -> Result<std::fs::File> {
        std::fs::create_dir_all(paths::state_home())?;
        let lock = std::fs::File::create(file().with_extension("lock"))?;
        rustix::fs::flock(&lock, rustix::fs::FlockOperation::LockExclusive).map_err(std::io::Error::from)?;
        Ok(lock)
    };
    let held = locked();
    let mut known = Known::read();
    let out = change(&mut known);
    if let Err(e) = held.and_then(|_held| save(&known)) {
        tracing::warn!("{}: {e}", file().display());
    }
    out
}

fn key(i: &Installed) -> String {
    format!("{}/{}", i.kind, i.id)
}

impl Known {
    pub(crate) fn read() -> Known {
        if let Some(known) = parsed(&file()) {
            return known;
        }
        let damage = damage();
        if !damage.is_empty() {
            tracing::warn!("withdrawn extensions: {damage}");
        }
        let mut known = parsed(&copy()).unwrap_or_default();
        // Read again at the next launch: the copy may be older.
        known.lists.values_mut().for_each(|l| l.read_at = 0);
        known
    }

    /// Why `id` is withdrawn, "" when it is not. `index`: the one it was installed from; without one every list reaches it.
    pub(crate) fn why(&self, id: &str, index: Option<&str>) -> String {
        let reached = self.lists.iter().filter(|(url, _)| index.is_none_or(|i| i == *url));
        reached.filter_map(|(_, l)| l.removed.get(id)).next().map(|r| plain::line(r, plain::DESCRIPTION)).unwrap_or_default()
    }

    pub(crate) fn why_installed(&self, i: &Installed) -> String {
        self.why(&i.id, Some(i.from.as_str()).filter(|from| i.origin == "registry" && !from.is_empty()))
    }

    pub(crate) fn older(&self, url: &str, than: Duration) -> bool {
        let age = chrono::Utc::now().timestamp() - self.lists.get(url).map_or(0, |l| l.read_at);
        // A clock set back leaves a time to come.
        !(0..=than.as_secs() as i64).contains(&age)
    }
}

/// What `url`'s index withdraws now. An id it no longer does stays withdrawn while `on` says it would run at once.
pub(crate) fn learn(url: &str, removed: &[Removed], on: impl Fn(&str) -> bool) {
    change(|known| {
        let list = known.lists.entry(url.to_string()).or_default();
        list.read_at = chrono::Utc::now().timestamp();
        list.removed.retain(|id, _| on(id));
        let reason = |r: &Removed| if r.reason.is_empty() { "no reason given".to_string() } else { r.reason.clone() };
        list.removed.extend(removed.iter().map(|r| (r.id.clone(), reason(r))));
    });
}

/// The withdrawn ones of `installed` the player was not told about: a frontend that has shown them says so with `tell`.
pub(crate) fn untold(installed: Vec<Installed>) -> Vec<Installed> {
    let withdrawn: Vec<Installed> = installed.into_iter().filter(|i| !i.withdrawn.is_empty()).collect();
    let keys: BTreeSet<String> = withdrawn.iter().map(key).collect();
    let mut told = Known::read().told;
    if !told.is_subset(&keys) {
        // Lifted: withdrawn once more, it is told once more.
        change(|known| known.told.retain(|k| keys.contains(k)));
        told.retain(|k| keys.contains(k));
    }
    withdrawn.into_iter().filter(|i| !told.contains(&key(i))).collect()
}

pub(crate) fn tell(installed: Vec<Installed>, ids: &[String]) {
    let keys: Vec<String> = installed.iter().filter(|i| !i.withdrawn.is_empty() && ids.contains(&i.id)).map(key).collect();
    if !keys.is_empty() {
        change(|known| known.told.extend(keys));
    }
}
