use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use crate::config::Config;
use crate::paths;

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(default)]
pub struct Manifest {
    pub api: u32,
    pub id: String,
    #[serde(deserialize_with = "crate::plain::name")]
    pub name: String,
    #[serde(deserialize_with = "crate::plain::version")]
    pub version: String,
    #[serde(deserialize_with = "crate::plain::description")]
    pub description: String,
    pub requires: Requires,
    pub hooks: BTreeMap<String, toml::Value>,
    pub limits: Limits,
    pub settings: Vec<Setting>,
    pub applies: Applies,
}

/// The games the module serves: its hooks run for them alone, and their pages and `effective.modules` alone carry its settings.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(default)]
pub struct Applies {
    /// Runner kinds (`emulator`, `proton`, `wine`, `linux`); empty takes every game.
    pub runner_kinds: Vec<String>,
    /// Canonical runner ids (`rpcs3`, `dolphin`); empty takes every runner.
    pub runners: Vec<String>,
    /// Game platforms (`Nintendo Wii`) the hooks that list a game's data serve; empty takes every platform.
    pub platforms: Vec<String>,
}

impl Applies {
    pub fn takes_runner(&self, runner: &str) -> bool {
        self.runners.is_empty() || self.runners.iter().any(|r| r == runner)
    }

    pub fn takes(&self, runner_kind: &str) -> bool {
        self.runner_kinds.is_empty() || self.runner_kinds.iter().any(|k| k == runner_kind)
    }

    pub fn takes_platform(&self, platform: &str) -> bool {
        self.platforms.is_empty() || self.platforms.iter().any(|p| p == platform)
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
#[serde(default)]
pub struct Requires {
    /// Comparators on Universe's version, comma-separated (`>=0.1.0, <0.2.0`); a bare version means `>=`, empty takes any.
    pub core: String,
    #[serde(deserialize_with = "crate::plain::names")]
    pub bins: Vec<String>,
    /// System tools (`components::SYSTEM` ids) Universe proposes to install while the module is on.
    #[serde(deserialize_with = "crate::plain::names")]
    pub system: Vec<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Limits {
    pub cpu_weight: u32,
    pub memory_high: String,
}
impl Default for Limits {
    fn default() -> Self {
        Limits { cpu_weight: 20, memory_high: "2G".into() }
    }
}

/// systemd's size syntax for `MemoryHigh=`: bytes, a K/M/G/T suffix on 1024, or `infinity`.
pub fn parse_bytes(s: &str) -> crate::Result<u64> {
    let s = s.trim();
    if s == "infinity" {
        return Ok(u64::MAX);
    }
    let (digits, unit) = s.split_at(s.find(|c: char| !c.is_ascii_digit() && c != '.').unwrap_or(s.len()));
    let scale: u64 = match unit.trim() {
        "" => 1,
        "K" => 1 << 10,
        "M" => 1 << 20,
        "G" => 1 << 30,
        "T" => 1 << 40,
        _ => return Err(crate::Error::Invalid(format!("memory_high {s:?}: bytes, K/M/G/T or infinity"))),
    };
    let n: f64 = digits.parse().map_err(|_| crate::Error::Invalid(format!("memory_high {s:?}: bytes, K/M/G/T or infinity")))?;
    Ok((n * scale as f64) as u64)
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(default)]
pub struct Setting {
    #[serde(deserialize_with = "crate::plain::setting")]
    pub key: String,
    #[serde(rename = "type")]
    pub kind: String,
    pub default: toml::Value,
    #[serde(deserialize_with = "crate::plain::setting")]
    pub label: String,
    #[serde(deserialize_with = "crate::plain::setting")]
    pub description: String,
    pub scope: String,
    pub choices: Vec<String>,
    /// What a choice reads as, by stored value; a value without one reads as itself.
    #[serde(deserialize_with = "crate::plain::labels")]
    pub choice_labels: BTreeMap<String, String>,
    pub choices_exec: String,
    pub advanced: bool,
    /// No usable default: the module does nothing until the user picks a value.
    pub required: bool,
    /// Binaries a chosen value needs, by value; a missing one makes the module unavailable.
    #[serde(deserialize_with = "crate::plain::names_by_value")]
    pub requires_bins: BTreeMap<String, Vec<String>>,
    /// Words a settings search finds the setting by that its label and description do not carry.
    pub keywords: Vec<String>,
    /// Runner ids whose games show this game-scope setting; empty takes every runner.
    pub runners: Vec<String>,
    /// Platforms whose games show this game-scope setting (`Nintendo Wii`); empty takes every platform.
    pub platforms: Vec<String>,
}
impl Default for Setting {
    fn default() -> Self {
        Setting {
            key: String::new(),
            kind: "string".into(),
            default: toml::Value::String(String::new()),
            label: String::new(),
            description: String::new(),
            scope: "global".into(),
            choices: vec![],
            choice_labels: BTreeMap::new(),
            choices_exec: String::new(),
            advanced: false,
            required: false,
            requires_bins: BTreeMap::new(),
            keywords: vec![],
            runners: vec![],
            platforms: vec![],
        }
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct Module {
    pub manifest: Manifest,
    pub dir: PathBuf,
    pub enabled: bool,
    pub available: bool,
    pub missing: Vec<String>,
    /// Why `[requires] core` rules out this Universe; empty when it fits.
    pub incompatible: String,
    /// `required` settings still without a value: the module is enabled but does nothing.
    pub unset: Vec<String>,
}

pub const HOOKS: [&str; 12] =
    ["pre-launch", "post-launch", "freeze", "thaw", "reconnect", "session-end", "post-process", "screenshot", "achievements", "check", "pads", "ask"];

impl Module {
    pub fn id(&self) -> &str {
        &self.manifest.id
    }
    /// None of a module withdrawn since it was read either.
    pub fn hook(&self, name: &str) -> Option<PathBuf> {
        let exe = self.manifest.hooks.get(name).and_then(|v| v.as_str()).map(|p| self.dir.join(p))?;
        crate::extensions::withdrawn_why("module", &self.dir).is_empty().then_some(exe)
    }
    pub fn timeout(&self) -> Duration {
        Duration::from_secs(self.manifest.hooks.get("timeout_s").and_then(|v| v.as_integer()).unwrap_or(20).max(1) as u64)
    }
    pub fn data_dir(&self) -> PathBuf {
        paths::modules_data_dir(self.id())
    }
    pub fn active(&self) -> bool {
        self.enabled && self.available
    }

    /// Why the module is unavailable: the Universe its manifest asks for, else the binaries it misses.
    pub fn unavailable(&self) -> String {
        unavailable(&self.incompatible, &self.missing)
    }

    /// Enabled and available, but a `required` setting has no value: its hooks run and do nothing.
    pub fn needs_setup(&self) -> bool {
        self.enabled && self.available && !self.unset.is_empty()
    }

    pub fn to_json(&self) -> serde_json::Value {
        let m = &self.manifest;
        let hooks: BTreeMap<String, String> =
            m.hooks.iter().filter(|(k, _)| HOOKS.contains(&k.as_str())).map(|(k, v)| (k.clone(), v.as_str().unwrap_or("").to_string())).collect();
        serde_json::json!({
            "id": m.id,
            "name": if m.name.is_empty() { m.id.clone() } else { m.name.clone() },
            "version": m.version,
            "description": m.description,
            "dir": self.dir,
            "enabled": self.enabled,
            "available": self.available,
            "missing": self.missing,
            "incompatible": self.incompatible,
            "unset": self.unset,
            "hooks": hooks,
            "settings": self.settings_json(),
            "applies": m.applies,
            "origin": crate::extensions::origin_of("module", &self.dir),
        })
    }

    pub fn settings_json(&self) -> serde_json::Value {
        let mut list: Vec<serde_json::Value> = Vec::new();
        let has_enabled = self.manifest.settings.iter().any(|s| s.key == "enabled");
        if !has_enabled {
            list.push(setting_json(&Setting::enabled()));
        }
        list.extend(self.manifest.settings.iter().map(setting_json));
        serde_json::Value::Array(list)
    }

    /// Global defaults ← config.toml [modules.<id>] ← game.toml [modules.<id>].
    pub fn merged_settings(&self, config: &Config, game: Option<&crate::game::Game>) -> serde_json::Map<String, serde_json::Value> {
        let mut out = serde_json::Map::new();
        out.insert("enabled".into(), serde_json::Value::Bool(true));
        for s in &self.manifest.settings {
            out.insert(s.key.clone(), toml_to_json(&s.default));
        }
        for t in config.modules.settings.get(self.id()).into_iter().chain(game.and_then(|g| g.modules.get(self.id()))) {
            for (k, v) in t {
                out.insert(k.clone(), toml_to_json(v));
            }
        }
        out
    }

    pub fn validate_setting(&self, key: &str, value: &str, scope_game: bool) -> crate::Result<()> {
        let (kind, choices): (&str, &[String]) = match self.manifest.settings.iter().find(|s| s.key == key) {
            Some(s) if scope_game && s.scope != "game" => return Err(crate::Error::Invalid(format!("{}.{key} is a global setting", self.id()))),
            Some(s) => (&s.kind, &s.choices),
            None if key == "enabled" => ("bool", &[]),
            None => return Err(crate::Error::Invalid(format!("{}: unknown setting {key}", self.id()))),
        };
        validate_value(key, kind, choices, value)
    }
}

impl Setting {
    /// The game switch every module takes when its manifest declares none.
    pub fn enabled() -> Setting {
        Setting {
            key: "enabled".into(),
            kind: "bool".into(),
            default: toml::Value::Boolean(true),
            label: "Enable".into(),
            scope: "game".into(),
            ..Setting::default()
        }
    }

    /// Whether a game run by `runner` (its canonical id) on `platform` shows this setting.
    pub fn applies_to(&self, runner: &str, platform: &str) -> bool {
        applies_to(&self.runners, &self.platforms, runner, platform)
    }

    pub fn choice_label<'a>(&'a self, value: &'a str) -> &'a str {
        self.choice_labels.get(value).map(String::as_str).unwrap_or(value)
    }
}

/// A setting's `runners` and `platforms` against a game's: an empty list takes every one.
pub fn applies_to(runners: &[String], platforms: &[String], runner: &str, platform: &str) -> bool {
    (runners.is_empty() || runners.iter().any(|r| r == runner)) && (platforms.is_empty() || platforms.iter().any(|p| p == platform))
}

pub fn setting_json(s: &Setting) -> serde_json::Value {
    serde_json::json!({
        "key": s.key,
        "type": s.kind,
        "default": toml_to_json(&s.default),
        "label": s.label,
        "description": s.description,
        "scope": s.scope,
        "choices": s.choices,
        "choice_labels": s.choice_labels,
        "dynamic": !s.choices_exec.is_empty(),
        "advanced": s.advanced || s.scope == "config",
        "required": s.required,
        "keywords": s.keywords,
        "runners": s.runners,
        "platforms": s.platforms,
    })
}

pub fn validate_value(key: &str, kind: &str, choices: &[String], value: &str) -> crate::Result<()> {
    match kind {
        "bool" if !matches!(value, "true" | "false") => Err(crate::Error::Invalid(format!("{key} must be true or false"))),
        // A listed non-numeric choice is a named value ("auto") the module resolves itself.
        "int" if value.parse::<i64>().is_err() && !choices.iter().any(|c| c == value) => Err(crate::Error::Invalid(format!("{key} must be an integer"))),
        "enum" if !choices.iter().any(|c| c == value) => Err(crate::Error::Invalid(format!("{key} must be one of {}", choices.join(", ")))),
        _ => Ok(()),
    }
}

pub fn toml_to_json(v: &toml::Value) -> serde_json::Value {
    match v {
        toml::Value::String(s) => serde_json::Value::String(s.clone()),
        toml::Value::Integer(i) => serde_json::json!(i),
        toml::Value::Float(f) => serde_json::json!(f),
        toml::Value::Boolean(b) => serde_json::Value::Bool(*b),
        toml::Value::Datetime(d) => serde_json::Value::String(d.to_string()),
        toml::Value::Array(a) => serde_json::Value::Array(a.iter().map(toml_to_json).collect()),
        toml::Value::Table(t) => serde_json::Value::Object(t.iter().map(|(k, v)| (k.clone(), toml_to_json(v))).collect()),
    }
}

/// A later root wins on the same id.
pub fn read_manifests<M: serde::de::DeserializeOwned>(
    roots: impl Iterator<Item = PathBuf>,
    file: &str,
    id: impl Fn(&M) -> &str,
) -> BTreeMap<String, (PathBuf, M)> {
    let mut found = BTreeMap::new();
    for root in roots {
        let Ok(rd) = std::fs::read_dir(root) else { continue };
        for e in rd.flatten() {
            let dir = e.path();
            let mp = dir.join(file);
            if !mp.is_file() {
                continue;
            }
            match std::fs::read_to_string(&mp).map_err(crate::Error::from).and_then(|s| toml::from_str::<M>(&s).map_err(Into::into)) {
                Ok(m) => match id(&m) {
                    "" => tracing::warn!("{}: manifest without id", mp.display()),
                    id => {
                        found.insert(id.to_string(), (dir, m));
                    }
                },
                Err(err) => tracing::warn!("{}: {err}", mp.display()),
            }
        }
    }
    found
}

pub(crate) fn unavailable(incompatible: &str, missing: &[String]) -> String {
    if incompatible.is_empty() {
        format!("missing {}", missing.join(", "))
    } else {
        incompatible.to_string()
    }
}

pub(crate) fn version(text: &str) -> Option<(u64, u64, u64)> {
    let mut parts = text.split('.').map(|p| p.parse::<u64>().ok());
    let v = (parts.next()??, parts.next().unwrap_or(Some(0))?, parts.next().unwrap_or(Some(0))?);
    parts.next().is_none().then_some(v)
}

/// Whether `running` fits `range`, `[requires] core`'s comparators; `Err` names what cannot be read.
pub fn core_fits(range: &str, running: &str) -> Result<bool, String> {
    let running = version(running).ok_or_else(|| format!("Universe's own version {running:?} is not X.Y.Z"))?;
    let mut fits = true;
    for comparator in range.split(',').map(str::trim).filter(|c| !c.is_empty()) {
        let at = comparator.find(|c: char| c.is_ascii_digit()).unwrap_or(comparator.len());
        let (op, wanted) = comparator.split_at(at);
        let wanted = version(wanted.trim()).ok_or_else(|| format!("[requires] core {range:?}: {comparator:?} is no version"))?;
        fits &= match op.trim() {
            "" | ">=" => running >= wanted,
            ">" => running > wanted,
            "<=" => running <= wanted,
            "<" => running < wanted,
            "=" => running == wanted,
            other => return Err(format!("[requires] core {range:?}: {other:?} is no comparator (>=, >, <=, <, =)")),
        };
    }
    Ok(fits)
}

/// Why the manifest's `api`, else `[requires] core`, rules out the running Universe; empty when both fit.
pub fn incompatible(api: u32, requires: &Requires) -> String {
    if let Some(why) = crate::extensions::unsupported(api) {
        return why;
    }
    match core_fits(&requires.core, crate::VERSION) {
        Ok(true) => String::new(),
        Ok(false) => format!("needs Universe {}, this is {}", requires.core.trim(), crate::VERSION),
        Err(e) => crate::plain::line(&e, crate::plain::DESCRIPTION),
    }
}

/// `owner`: the source asking, whose own `[[tools]]` count; empty for a module.
pub fn missing_bins(requires: &Requires, owner: &str) -> Vec<String> {
    requires.bins.iter().filter(|b| crate::runners::on_path(b).is_none() && crate::tools::find(b, owner).is_none()).cloned().collect()
}

/// The manifest's bins, plus the ones the chosen value of a `requires_bins` setting asks for; and the `required` settings left empty.
fn wants(m: &Manifest, chosen: Option<&toml::Table>) -> (Vec<String>, Vec<String>) {
    let mut missing = missing_bins(&m.requires, "");
    let mut unset = Vec::new();
    for s in &m.settings {
        let value = match chosen.and_then(|t| t.get(&s.key)).unwrap_or(&s.default) {
            toml::Value::String(v) => v.clone(),
            other => other.to_string(),
        };
        if s.required && value.is_empty() {
            unset.push(s.key.clone());
        }
        for bin in s.requires_bins.get(&value).into_iter().flatten() {
            if !missing.contains(bin) && crate::runners::on_path(bin).is_none() {
                missing.push(bin.clone());
            }
        }
    }
    (missing, unset)
}

/// The installed, then the shipped, then the user's own: a later root wins on the same id.
pub fn roots(kind: &str, shipped: Vec<PathBuf>, user: PathBuf) -> impl Iterator<Item = PathBuf> {
    std::iter::once(paths::extensions_dir(kind)).chain(shipped.into_iter().rev()).chain([user])
}

pub fn discover(config: &Config) -> Vec<Module> {
    read_manifests::<Manifest>(roots("module", paths::system_module_dirs(), paths::user_modules_dir()), "module.toml", |m| &m.id)
        .into_values()
        .map(|(dir, m)| {
            let (missing, unset) = wants(&m, config.modules.settings.get(&m.id));
            let withdrawn = crate::extensions::withdrawn_why("module", &dir);
            let incompatible = if withdrawn.is_empty() { incompatible(m.api, &m.requires) } else { withdrawn };
            let enabled = config.modules.enabled.iter().any(|e| e == &m.id);
            Module { available: missing.is_empty() && incompatible.is_empty(), missing, incompatible, unset, enabled, dir, manifest: m }
        })
        .collect()
}

#[derive(Debug, Clone, Default)]
pub struct HookEnv {
    pub vars: Vec<(String, String)>,
}

impl HookEnv {
    pub fn set(&mut self, k: &str, v: impl Into<String>) {
        self.vars.retain(|(kk, _)| kk != k);
        self.vars.push((k.into(), v.into()));
    }
}

pub struct HookOutcome {
    pub status: i32,
    pub stdout: String,
    pub stderr: String,
}

/// The code Universe's own modules share, exported as `UNIVERSE_LIB`.
fn shared_lib() -> Option<PathBuf> {
    paths::system_module_dirs().into_iter().map(|d| d.join("_lib")).find(|d| d.is_dir())
}

pub(crate) fn command(exe: &Path, dir: &Path, data_dir: &Path, prefix: &str) -> crate::Result<tokio::process::Command> {
    let withdrawn = crate::extensions::withdrawn_why(&prefix.to_lowercase(), dir);
    if !withdrawn.is_empty() {
        return Err(crate::Error::Invalid(format!("{} was {withdrawn}", dir.file_name().unwrap_or_default().to_string_lossy())));
    }
    std::fs::create_dir_all(data_dir)?;
    let mut cmd = tokio::process::Command::new(exe);
    crate::dies_with_parent(&mut cmd)
        .env(format!("{prefix}_DIR"), dir)
        .env(format!("{prefix}_DATA_DIR"), data_dir)
        .env("PATH", crate::tools::search_path())
        .envs(shared_lib().map(|lib| ("UNIVERSE_LIB", lib)))
        .current_dir(dir)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true);
    Ok(cmd)
}

/// What runs hooks around a session: an active module, or the source the game came from.
#[derive(Debug, Clone)]
pub enum Hooker {
    Module(Module),
    Source(crate::sources::Source),
}

impl Hooker {
    pub fn id(&self) -> &str {
        match self {
            Hooker::Module(m) => m.id(),
            Hooker::Source(s) => s.id(),
        }
    }
    pub fn hook(&self, name: &str) -> Option<PathBuf> {
        match self {
            Hooker::Module(m) => m.hook(name),
            Hooker::Source(s) => s.hook(name),
        }
    }
    pub fn timeout(&self) -> Duration {
        match self {
            Hooker::Module(m) => m.timeout(),
            Hooker::Source(s) => s.timeout(),
        }
    }
    fn dir(&self) -> &Path {
        match self {
            Hooker::Module(m) => &m.dir,
            Hooker::Source(s) => &s.dir,
        }
    }
    fn data_dir(&self) -> PathBuf {
        match self {
            Hooker::Module(m) => m.data_dir(),
            Hooker::Source(s) => s.data_dir(),
        }
    }
    /// `MODULE_DIR` or `SOURCE_DIR`…: the names the hook's environment uses.
    fn prefix(&self) -> &'static str {
        match self {
            Hooker::Module(_) => "MODULE",
            Hooker::Source(_) => "SOURCE",
        }
    }
    fn limits(&self) -> &Limits {
        match self {
            Hooker::Module(m) => &m.manifest.limits,
            Hooker::Source(s) => &s.manifest.limits,
        }
    }
}

pub async fn run_blocking(hooker: &Hooker, hook: &str, env: &HookEnv) -> crate::Result<HookOutcome> {
    run_lines(hooker, hook, env, |_| {}).await
}

/// `run_blocking` in a process group of its own, ended whole once `cancel` is set or the timeout passes.
pub async fn run_unless(hooker: &Hooker, hook: &str, env: &HookEnv, cancel: &std::sync::atomic::AtomicBool) -> crate::Result<HookOutcome> {
    run_hook(hooker, hook, env, |_| {}, Some(cancel)).await
}

/// `run_blocking`, each stdout line handed to `on_line` the moment the hook prints it.
pub async fn run_lines(hooker: &Hooker, hook: &str, env: &HookEnv, on_line: impl FnMut(&str) + Send) -> crate::Result<HookOutcome> {
    run_hook(hooker, hook, env, on_line, None).await
}

/// `run_lines` in a process group of its own, ended whole as `run_unless` does.
pub async fn run_lines_unless(
    hooker: &Hooker,
    hook: &str,
    env: &HookEnv,
    on_line: impl FnMut(&str) + Send,
    cancel: &std::sync::atomic::AtomicBool,
) -> crate::Result<HookOutcome> {
    run_hook(hooker, hook, env, on_line, Some(cancel)).await
}

/// Set by a command in the terminal's foreground, SIGTTOU ignored: a cancellable hook's group holds the terminal while it runs,
/// so a prompt there (sudo) is answered, and a Ctrl-C there calls the launch off.
pub static LEND_TERMINAL: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);

/// Resolves once the hook died of the terminal's Ctrl-C: what it left running may hold its pipes open long after.
async fn interrupted_on(hook: Option<libc::pid_t>) {
    let Some(pid) = hook else { return std::future::pending().await };
    let died = tokio::task::spawn_blocking(move || {
        // SAFETY: an all-zero siginfo_t is a valid value for waitid to fill.
        let mut info: libc::siginfo_t = unsafe { std::mem::zeroed() };
        // SAFETY: WNOWAIT leaves the child for tokio to reap.
        let exited = unsafe { libc::waitid(libc::P_PID, pid as libc::id_t, &mut info, libc::WEXITED | libc::WNOWAIT) } == 0;
        // SAFETY: filled by a waitid that returned an exited child.
        exited && matches!((info.si_code, unsafe { info.si_status() }), (libc::CLD_KILLED | libc::CLD_DUMPED, libc::SIGINT) | (libc::CLD_EXITED, 130))
    });
    if !died.await.unwrap_or(false) {
        std::future::pending::<()>().await;
    }
}

fn ended_by_ctrl_c(status: &std::process::ExitStatus) -> bool {
    use std::os::unix::process::ExitStatusExt;
    status.signal() == Some(libc::SIGINT) || status.code() == Some(130)
}

const GROUP_GRACE: std::time::Duration = std::time::Duration::from_secs(2);

async fn end_group(child: &mut tokio::process::Child, group: libc::pid_t) {
    // SAFETY: kill(2) on a process group of our own child's making.
    let signal = |sig| unsafe { libc::kill(-group, sig) == 0 };
    signal(libc::SIGTERM);
    let deadline = tokio::time::Instant::now() + GROUP_GRACE;
    // The hook unreaped is a zombie the group still counts.
    while (matches!(child.try_wait(), Ok(None)) || signal(0)) && tokio::time::Instant::now() < deadline {
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    if signal(0) {
        signal(libc::SIGKILL);
    }
    let _ = child.wait().await;
}

async fn run_hook(
    hooker: &Hooker,
    hook: &str,
    env: &HookEnv,
    mut on_line: impl FnMut(&str) + Send,
    cancel: Option<&std::sync::atomic::AtomicBool>,
) -> crate::Result<HookOutcome> {
    use tokio::io::{AsyncBufReadExt, AsyncReadExt};
    let Some(exe) = hooker.hook(hook) else {
        return Ok(HookOutcome { status: 0, stdout: String::new(), stderr: String::new() });
    };
    let mut cmd = command(&exe, hooker.dir(), &hooker.data_dir(), hooker.prefix())?;
    if cancel.is_some() {
        cmd.process_group(0);
    }
    let terminal = (cancel.is_some() && LEND_TERMINAL.load(std::sync::atomic::Ordering::Relaxed))
        .then(|| std::os::fd::AsFd::as_fd(&std::io::stdin()).try_clone_to_owned().ok())
        .flatten();
    if let Some(fd) = terminal.as_ref().map(std::os::fd::AsRawFd::as_raw_fd) {
        // SAFETY: async-signal-safe calls alone, before exec: lent after spawn, the terminal comes too late for a hook reading it at once.
        unsafe {
            cmd.pre_exec(move || {
                libc::setpgid(0, 0);
                libc::tcsetpgrp(fd, libc::getpid());
                libc::signal(libc::SIGTTOU, libc::SIG_DFL);
                Ok(())
            });
        }
    }
    let take_back = || {
        // SAFETY: tcsetpgrp on stdin, the terminal the hook held; SIGTTOU is ignored, so this background caller is not stopped.
        unsafe { libc::tcsetpgrp(0, libc::getpgrp()) };
    };
    let spawned = cmd.envs(env.vars.iter().map(|(k, v)| (k.as_str(), v.as_str()))).spawn();
    if spawned.is_err() && terminal.is_some() {
        take_back();
    }
    let mut child = spawned.map_err(|e| crate::Error::Io(format!("{}: {e}", exe.display())))?;
    let group = child.id().map_or(0, |pid| pid as libc::pid_t);
    let lent = terminal.is_some() && group > 0;
    drop(terminal);
    let mut stdout = tokio::io::BufReader::new(child.stdout.take().expect("piped"));
    let mut stderr = child.stderr.take().expect("piped");
    let errors = async {
        let mut text = Vec::new();
        stderr.read_to_end(&mut text).await?;
        Ok::<_, std::io::Error>(String::from_utf8_lossy(&text).into_owned())
    };
    let printed = async {
        let (mut printed, mut line) = (String::new(), Vec::new());
        while stdout.read_until(b'\n', &mut line).await? > 0 {
            let text = String::from_utf8_lossy(&line);
            on_line(text.trim_end_matches(['\n', '\r']));
            printed.push_str(&text);
            line.clear();
        }
        Ok::<_, std::io::Error>(printed)
    };
    let timeout = hooker.timeout();
    let ran = {
        let run = async {
            let (stdout, stderr) = tokio::try_join!(printed, errors)?;
            Ok::<_, std::io::Error>((child.wait().await?, stdout, stderr))
        };
        let stopped = async {
            match cancel {
                Some(flag) => crate::called_off(flag).await,
                None => std::future::pending().await,
            }
        };
        tokio::select! {
            biased;
            () = stopped => None,
            () = interrupted_on(lent.then_some(group)) => None,
            ran = tokio::time::timeout(timeout, run) => match ran {
                // Its pipes closed with it, the hook a Ctrl-C ended can finish before interrupted_on sees it go.
                Ok(Ok((status, ..))) if lent && ended_by_ctrl_c(&status) => None,
                ran => Some(ran),
            },
        }
    };
    if lent {
        take_back();
    }
    if let (None, Some(flag)) = (&ran, cancel) {
        flag.store(true, std::sync::atomic::Ordering::Relaxed);
    }
    if cancel.is_some() && group > 0 && !matches!(ran, Some(Ok(_))) {
        end_group(&mut child, group).await;
    }
    let Some(ran) = ran else {
        return Err(crate::Error::Busy(format!("{}:{hook} was called off", hooker.id())));
    };
    match ran {
        Ok(Ok((status, stdout, stderr))) => {
            let o = HookOutcome { status: status.code().unwrap_or(-1), stdout, stderr };
            if o.status != 0 {
                tracing::warn!("hook {}:{hook} exited {}: {}", hooker.id(), o.status, o.stderr.trim());
            }
            Ok(o)
        }
        Ok(Err(e)) => Err(e.into()),
        Err(_) => Err(crate::Error::Io(format!("{}:{hook} timed out after {timeout:?}", hooker.id()))),
    }
}

pub(crate) fn unit_name(id: &str, hook: &str, session_id: &str) -> String {
    format!("universe-{id}-{hook}-{session_id}")
}

/// A transient unit under the manifest limits, bound to the game's unit when `bind_to` names it; returns its name.
pub async fn run_async(
    units: &crate::host::Units,
    hooker: &Hooker,
    hook: &str,
    env: &HookEnv,
    session_id: &str,
    bind_to: Option<&str>,
) -> crate::Result<Option<String>> {
    let Some(exe) = hooker.hook(hook) else { return Ok(None) };
    let data_dir = hooker.data_dir();
    std::fs::create_dir_all(&data_dir)?;
    let prefix = hooker.prefix();
    let mut unit_env: BTreeMap<String, String> = env.vars.iter().cloned().collect();
    unit_env.insert(format!("{prefix}_DIR"), hooker.dir().to_string_lossy().into());
    unit_env.insert(format!("{prefix}_DATA_DIR"), data_dir.to_string_lossy().into());
    unit_env.extend(shared_lib().map(|lib| ("UNIVERSE_LIB".into(), lib.to_string_lossy().into())));
    let limits = hooker.limits();
    let spec = crate::host::UnitSpec {
        name: unit_name(hooker.id(), hook, session_id),
        description: format!("Universe {} {hook}", hooker.id()),
        program: exe.to_string_lossy().into(),
        args: vec![],
        env: unit_env,
        unset_env: vec![],
        cwd: Some(hooker.dir().to_path_buf()),
        properties: vec![
            ("CPUWeight".into(), crate::host::Prop::U64(limits.cpu_weight.into())),
            ("MemoryHigh".into(), crate::host::Prop::U64(parse_bytes(&limits.memory_high)?)),
        ],
        bind_to: bind_to.map(String::from),
        stop_post: vec![],
    };
    units.start(&spec).await?;
    Ok(Some(spec.name))
}

/// `<exec> <key>` prints a JSON array of strings, bounded to 20 s; the static list when there is no exec.
pub async fn setting_choices(module: &Module, settings: &serde_json::Map<String, serde_json::Value>, key: &str) -> crate::Result<Vec<String>> {
    run_choices(&module.manifest.settings, &module.dir, &module.data_dir(), "MODULE", module.id(), settings, key).await
}

pub(crate) async fn run_choices(
    list: &[Setting],
    dir: &Path,
    data_dir: &Path,
    prefix: &str,
    id: &str,
    settings: &serde_json::Map<String, serde_json::Value>,
    key: &str,
) -> crate::Result<Vec<String>> {
    let s = list.iter().find(|s| s.key == key).ok_or_else(|| crate::Error::Invalid(format!("{id}: unknown setting {key}")))?;
    if s.choices_exec.is_empty() {
        return Ok(s.choices.clone());
    }
    let exe = dir.join(&s.choices_exec);
    let child = command(&exe, dir, data_dir, prefix)?
        .arg(key)
        .env(format!("{prefix}_SETTINGS_JSON"), serde_json::Value::Object(settings.clone()).to_string())
        .env("UNIVERSE_BIN", paths::self_exe())
        .spawn()
        .map_err(|e| crate::Error::Io(format!("{}: {e}", exe.display())))?;
    let out = tokio::time::timeout(Duration::from_secs(20), child.wait_with_output())
        .await
        .map_err(|_| crate::Error::Io(format!("{id} {key}: choices timed out")))??;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr);
        return Err(crate::Error::Io(format!("{id} {key}: choices failed ({}): {}", out.status.code().unwrap_or(-1), err.trim())));
    }
    serde_json::from_slice(&out.stdout).map_err(|e| crate::Error::Io(format!("{id} {key}: bad choices: {e}")))
}

#[cfg(test)]
mod tests {
    #[test]
    fn memory_high_sizes() {
        assert_eq!(super::parse_bytes("2G").unwrap(), 2 << 30);
        assert_eq!(super::parse_bytes("512M").unwrap(), 512 << 20);
        assert_eq!(super::parse_bytes("1.5G").unwrap(), 3 << 29);
        assert_eq!(super::parse_bytes("4096").unwrap(), 4096);
        assert_eq!(super::parse_bytes("infinity").unwrap(), u64::MAX);
        assert!(super::parse_bytes("2GB").is_err());
        assert!(super::parse_bytes("lots").is_err());
    }

    use super::*;

    #[test]
    fn manifest_and_settings_merge() {
        let m: Manifest = toml::from_str(
            r#"
api = 2
id = "capture"
name = "Capture"
[requires]
bins = ["definitely-missing-binary-xyz"]
[hooks]
post-launch = "bin/start"
timeout_s = 5
[[settings]]
key = "cursor"
type = "bool"
default = false
label = "Curseur"
scope = "game"
[[settings]]
key = "codec"
type = "enum"
default = "av1_10bit"
choices = ["av1_10bit", "hevc"]
[[settings]]
key = "fps"
type = "int"
default = 60
choices = ["auto", "60"]
[[settings]]
key = "model"
type = "string"
default = "m"
choices_exec = "bin/choices"
[[settings]]
key = "gsr_extra_args"
type = "string"
default = ""
scope = "config"
"#,
        )
        .unwrap();
        let module = Module {
            available: false,
            missing: vec!["x".into()],
            incompatible: String::new(),
            unset: vec![],
            enabled: true,
            dir: PathBuf::from("/m"),
            manifest: m,
        };
        let cfg: Config = toml::from_str("[modules.capture]\ncodec = \"hevc\"\ngsr_extra_args = \"-cr full\"").unwrap();
        let mut g = crate::game::Game::new("X");
        g.modules.insert("capture".into(), toml::from_str("cursor = true").unwrap());
        let merged = module.merged_settings(&cfg, Some(&g));
        assert_eq!(merged["enabled"], true);
        assert_eq!(merged["cursor"], true);
        assert_eq!(merged["codec"], "hevc");
        assert!(module.validate_setting("codec", "vp9", false).is_err());
        assert!(module.validate_setting("codec", "hevc", true).is_err());
        assert!(module.validate_setting("cursor", "true", true).is_ok());
        assert!(module.validate_setting("fps", "144", false).is_ok());
        assert!(module.validate_setting("fps", "auto", false).is_ok());
        assert!(module.validate_setting("fps", "fast", false).is_err());
        assert_eq!(merged["gsr_extra_args"], "-cr full");
        assert!(module.validate_setting("gsr_extra_args", "-keyint 2", false).is_ok());
        assert!(module.validate_setting("gsr_extra_args", "-keyint 2", true).is_err());
        assert_eq!(module.timeout(), Duration::from_secs(5));
        assert_eq!(module.hook("post-launch"), Some(PathBuf::from("/m/bin/start")));
        let j = module.to_json();
        assert_eq!(j["settings"][0]["key"], "enabled");
        assert_eq!(j["settings"][3]["dynamic"], false);
        assert_eq!(j["settings"][4]["dynamic"], true);
        assert_eq!(
            (j["settings"][2]["advanced"].as_bool(), j["settings"][5]["advanced"].as_bool()),
            (Some(false), Some(true)),
            "a config-scope setting is advanced"
        );
    }

    #[test]
    fn a_core_range_is_comparators_and_a_bare_version_is_a_floor() {
        assert_eq!(core_fits("", "0.0.9"), Ok(true));
        assert_eq!(core_fits("0.0.9", "0.0.9"), Ok(true), "a bare version is >=");
        assert_eq!(core_fits("0.1", "0.0.9"), Ok(false));
        assert_eq!(core_fits(">=0.0.5, <0.1.0", "0.0.9"), Ok(true));
        assert_eq!(core_fits(">=0.0.5, <0.0.9", "0.0.9"), Ok(false));
        assert_eq!(core_fits("=0.0.9", "0.0.9"), Ok(true));
        assert!(core_fits("^0.1", "0.0.9").is_err() && core_fits(">=zero", "0.0.9").is_err(), "a range it cannot read never fits");
        let module = |api: u32, core: &str| {
            let m: Manifest = toml::from_str(&format!("api = {api}\nid = \"m\"\n[requires]\ncore = \"{core}\"\n")).unwrap();
            incompatible(m.api, &m.requires)
        };
        let api = crate::extensions::API;
        assert_eq!(module(api, ""), "");
        assert_eq!(module(api, ">=99.0.0"), format!("needs Universe >=99.0.0, this is {}", crate::VERSION));
        assert!(module(api, "~1").contains("no comparator"), "a malformed range is the reason, not a crash");
        assert!(module(api + 1, "").contains("extension api"), "an api this Universe does not read rules it out first");
    }

    #[tokio::test]
    async fn setting_choices_run_the_module_or_stay_static() {
        let env = crate::paths::test_env();
        std::fs::create_dir_all(env.path().join("bin")).unwrap();
        let exe = env.path().join("bin/choices");
        std::fs::write(
            &exe,
            r##"#!/bin/sh
[ "$1" = model ] || exit 2
provider=$(printf '%s' "$MODULE_SETTINGS_JSON" | sed 's/.*"provider":"\([a-z]*\)".*/\1/')
printf '["provider:%s"]\n' "$provider"
"##,
        )
        .unwrap();
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&exe, std::fs::Permissions::from_mode(0o755)).unwrap();
        let m: Manifest = toml::from_str(
            r#"
id = "journal"
[[settings]]
key = "provider"
type = "enum"
default = "codex"
choices = ["codex", "claude"]
[[settings]]
key = "model"
type = "string"
default = "m"
choices_exec = "bin/choices"
"#,
        )
        .unwrap();
        let module =
            Module { available: true, missing: vec![], incompatible: String::new(), unset: vec![], enabled: true, dir: env.path().to_path_buf(), manifest: m };
        let cfg: Config = toml::from_str("").unwrap();
        let settings = module.merged_settings(&cfg, None);
        assert_eq!(setting_choices(&module, &settings, "provider").await.unwrap(), vec!["codex", "claude"]);
        let listed = setting_choices(&module, &settings, "model").await.unwrap();
        assert_eq!(listed.len(), 1);
        assert!(listed[0].contains("provider:codex"), "{listed:?}");
        assert!(setting_choices(&module, &settings, "nope").await.is_err());
    }
}
