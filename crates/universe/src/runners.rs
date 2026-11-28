use std::path::{Path, PathBuf};

use crate::config::Config;
use crate::game::Game;
use crate::paths;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Proton,
    Wine,
    Linux,
    Emulator,
}

impl Kind {
    pub fn as_str(&self) -> &'static str {
        match self {
            Kind::Proton => "proton",
            Kind::Wine => "wine",
            Kind::Linux => "linux",
            Kind::Emulator => "emulator",
        }
    }
}

#[derive(Debug, Clone)]
pub struct OptionSpec {
    pub key: &'static str,
    pub kind: &'static str,
    pub default: &'static str,
    pub label: &'static str,
    pub argument: &'static str,
    pub off_argument: &'static str,
}

const fn bool_opt(key: &'static str, default: bool, label: &'static str, argument: &'static str, off: &'static str) -> OptionSpec {
    OptionSpec { key, kind: "bool", default: if default { "true" } else { "false" }, label, argument, off_argument: off }
}

const fn path_opt(key: &'static str, label: &'static str, argument: &'static str) -> OptionSpec {
    OptionSpec { key, kind: "path", default: "", label, argument, off_argument: "" }
}

#[derive(Debug, Clone)]
pub struct RunnerSpec {
    pub id: &'static str,
    pub name: &'static str,
    pub kind: Kind,
    /// Lutris ids and forks sharing the CLI.
    pub aliases: &'static [&'static str],
    pub binaries: &'static [&'static str],
    pub platforms: &'static [&'static str],
    pub extensions: &'static [&'static str],
    pub file_flag: &'static [&'static str],
    pub options: &'static [OptionSpec],
    pub via_proton: bool,
    pub file_required: bool,
    /// A second SIGTERM 3 s after the first: Dolphin takes the first as a quit prompt. Eden's handler resets to the default on the first, so a second one kills it mid-shutdown.
    pub term_twice: bool,
}

pub const RUNNERS: &[RunnerSpec] = &[
    RunnerSpec {
        id: "proton",
        name: "Proton",
        kind: Kind::Proton,
        aliases: &["umu"],
        binaries: &["umu-run"],
        platforms: &["windows"],
        extensions: &["exe", "bat", "msi"],
        file_flag: &[],
        options: &[],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "wine",
        name: "Wine",
        kind: Kind::Wine,
        aliases: &[],
        binaries: &["wine"],
        platforms: &["windows"],
        extensions: &["exe", "bat", "msi"],
        file_flag: &[],
        options: &[],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "linux",
        name: "Linux",
        kind: Kind::Linux,
        aliases: &["native"],
        binaries: &[],
        platforms: &["linux"],
        extensions: &[],
        file_flag: &[],
        options: &[],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "dolphin",
        name: "Dolphin",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["dolphin-emu"],
        platforms: &["Nintendo GameCube", "Nintendo Wii"],
        extensions: &["iso", "gcm", "gcz", "ciso", "wbfs", "rvz", "wia", "dol", "elf", "m3u", "wad"],
        file_flag: &["-e"],
        options: &[bool_opt("batch", true, "Batch mode (quit with the game)", "--batch", ""), path_opt("user_directory", "User directory", "-u")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "eden",
        name: "Eden",
        kind: Kind::Emulator,
        aliases: &["yuzu", "citron", "sudachi", "suyu"],
        binaries: &["eden", "citron", "sudachi", "suyu", "yuzu"],
        platforms: &["Nintendo Switch"],
        extensions: &["nsp", "xci", "nca", "nro", "nso", "nsz", "xcz"],
        file_flag: &["-g"],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-f", "")],
        via_proton: false,
        file_required: true,
        term_twice: false,
    },
    RunnerSpec {
        id: "ryujinx",
        name: "Ryujinx",
        kind: Kind::Emulator,
        aliases: &["ryubing"],
        binaries: &["Ryujinx", "ryujinx", "Ryujinx.Headless.SDL2"],
        platforms: &["Nintendo Switch"],
        extensions: &["nsp", "xci", "nca", "nro", "nso"],
        file_flag: &[],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "--fullscreen", "")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "rpcs3",
        name: "RPCS3",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["rpcs3"],
        platforms: &["Sony PlayStation 3"],
        extensions: &["bin", "self", "elf", "pkg"],
        file_flag: &[],
        options: &[bool_opt("nogui", true, "No GUI (quit with the game)", "--no-gui", "")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "pcsx2",
        name: "PCSX2",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["pcsx2-qt", "pcsx2", "PCSX2"],
        platforms: &["Sony PlayStation 2"],
        extensions: &["iso", "chd", "cso", "zso", "gz", "bin", "elf", "irx"],
        file_flag: &["--"],
        options: &[
            bool_opt("fullscreen", true, "Fullscreen", "-fullscreen", ""),
            bool_opt("nogui", true, "No GUI (quit with the game)", "-nogui", ""),
            bool_opt("full_boot", false, "Full boot (BIOS screen)", "-slowboot", ""),
        ],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "duckstation",
        name: "DuckStation",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["duckstation-qt", "duckstation-nogui", "DuckStation", "duckstation"],
        platforms: &["Sony PlayStation"],
        extensions: &["cue", "bin", "chd", "iso", "img", "pbp", "ecm", "mds", "m3u", "psexe", "exe"],
        file_flag: &["--"],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-fullscreen", ""), bool_opt("nogui", true, "No GUI (quit with the game)", "-nogui", "")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "cemu",
        name: "Cemu",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["Cemu", "cemu"],
        platforms: &["Nintendo Wii U"],
        extensions: &["wud", "wux", "wua", "rpx", "iso", "elf"],
        file_flag: &["-g"],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-f", ""), path_opt("mlc", "MLC folder", "-m")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "azahar",
        name: "Azahar",
        kind: Kind::Emulator,
        aliases: &["citra", "lime3ds"],
        binaries: &["azahar", "azahar-qt", "lime3ds", "citra-qt", "citra"],
        platforms: &["Nintendo 3DS"],
        extensions: &["3ds", "3dsx", "cci", "cxi", "cia", "app", "elf", "axf"],
        file_flag: &[],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-f", "")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "melonds",
        name: "melonDS",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["melonDS", "melonds"],
        platforms: &["Nintendo DS"],
        extensions: &["nds", "dsi", "ids", "srl"],
        file_flag: &[],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "--fullscreen", "")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "mgba",
        name: "mGBA",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["mgba-qt", "mgba"],
        platforms: &["Nintendo Game Boy Advance", "Nintendo Game Boy"],
        extensions: &["gba", "gb", "gbc", "agb", "mb"],
        file_flag: &[],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-f", "")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "ppsspp",
        name: "PPSSPP",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["PPSSPPSDL", "PPSSPPQt", "ppsspp", "ppsspp-sdl", "ppsspp-qt"],
        platforms: &["Sony PlayStation Portable"],
        extensions: &["iso", "cso", "chd", "pbp", "elf", "prx"],
        file_flag: &[],
        options: &[
            bool_opt("fullscreen", true, "Fullscreen", "--fullscreen", ""),
            bool_opt("pause_exit", true, "Quit from the pause menu", "--pause-menu-exit", ""),
        ],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "xemu",
        name: "xemu",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["xemu"],
        platforms: &["Microsoft Xbox"],
        extensions: &["iso", "xiso"],
        file_flag: &["-dvd_path"],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-full-screen", "")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "xenia",
        name: "Xenia",
        kind: Kind::Emulator,
        aliases: &["xenia-canary"],
        binaries: &["xenia_canary.exe", "xenia.exe"],
        platforms: &["Microsoft Xbox 360"],
        extensions: &["iso", "xex", "zar", "xcp"],
        file_flag: &[],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "--fullscreen", "")],
        via_proton: true,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "shadps4",
        name: "shadPS4",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["shadps4", "shadPS4", "shadps4-qt"],
        platforms: &["Sony PlayStation 4"],
        extensions: &["bin", "elf", "self", "pkg"],
        file_flag: &["-g"],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-f true", "-f false")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "vita3k",
        name: "Vita3K",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["Vita3K", "vita3k"],
        platforms: &["Sony PlayStation Vita"],
        extensions: &["vpk"],
        file_flag: &["-r"],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-F", "")],
        via_proton: false,
        file_required: false, // -r takes a title id, not a path
        term_twice: true,
    },
    RunnerSpec {
        id: "kytyps5",
        name: "KytyPS5",
        kind: Kind::Emulator,
        aliases: &[],
        // Never kyty_launcher: it starts the emulator again in a terminal.
        binaries: &["kyty_emulator"],
        platforms: &["Sony PlayStation 5"],
        extensions: &["bin", "zar"],
        file_flag: &["--game"],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "--fullscreen", "")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "sharpemu",
        name: "SharpEmu",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["SharpEmu", "sharpemu"],
        platforms: &["Sony PlayStation 5"],
        extensions: &["bin", "zar"],
        file_flag: &[],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "--window-mode=borderless", "--window-mode=windowed")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "mupen64plus",
        name: "Mupen64Plus",
        kind: Kind::Emulator,
        aliases: &["m64p"],
        binaries: &["mupen64plus", "m64p"],
        platforms: &["Nintendo 64"],
        extensions: &["n64", "z64", "v64", "rom"],
        file_flag: &[],
        options: &[
            bool_opt("fullscreen", true, "Fullscreen", "--fullscreen", "--windowed"),
            bool_opt("hide_osd", true, "Hide the on-screen display", "--noosd", "--osd"),
        ],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "zelda64recomp",
        name: "Zelda 64: Recompiled",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["Zelda64Recompiled"],
        platforms: &["Nintendo 64"],
        extensions: &["z64", "n64", "v64"],
        file_flag: &[],
        options: &[],
        via_proton: false,
        file_required: true,
        // An SDL quit in game only asks whether to quit; the runtime writes its saves as the game makes them.
        term_twice: false,
    },
    RunnerSpec {
        id: "banjorecomp",
        name: "Banjo: Recompiled",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["BanjoRecompiled"],
        platforms: &["Nintendo 64"],
        extensions: &["z64", "n64", "v64"],
        file_flag: &[],
        options: &[],
        via_proton: false,
        file_required: true,
        term_twice: false,
    },
    RunnerSpec {
        id: "starfox64recomp",
        name: "Starfox 64: Recompiled",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["Starfox64Recompiled"],
        platforms: &["Nintendo 64"],
        extensions: &["z64", "n64", "v64"],
        file_flag: &[],
        options: &[],
        via_proton: false,
        file_required: true,
        term_twice: false,
    },
    RunnerSpec {
        id: "mariokart64recomp",
        name: "MarioKart 64: Recompiled",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["MarioKart64Recompiled"],
        platforms: &["Nintendo 64"],
        extensions: &["z64", "n64", "v64"],
        file_flag: &[],
        options: &[],
        via_proton: false,
        file_required: true,
        term_twice: false,
    },
    RunnerSpec {
        id: "dinoplanetrecomp",
        name: "Dinosaur Planet: Recompiled",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["DinosaurPlanetRecompiled"],
        platforms: &["Nintendo 64"],
        extensions: &["z64", "n64", "v64"],
        file_flag: &[],
        options: &[],
        via_proton: false,
        file_required: true,
        term_twice: false,
    },
    RunnerSpec {
        id: "snes9x",
        name: "Snes9x",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["snes9x-gtk", "snes9x"],
        platforms: &["Nintendo SNES"],
        extensions: &["sfc", "smc", "fig", "swc", "bs"],
        file_flag: &[],
        options: &[],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "flycast",
        name: "Flycast",
        kind: Kind::Emulator,
        aliases: &["reicast"],
        binaries: &["flycast", "reicast"],
        platforms: &["Sega Dreamcast"],
        extensions: &["gdi", "cdi", "chd", "cue", "elf", "bin"],
        file_flag: &[],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-config window:fullscreen=yes", "-config window:fullscreen=no")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "scummvm",
        name: "ScummVM",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["scummvm"],
        platforms: &["ScummVM"],
        extensions: &[],
        file_flag: &["--auto-detect", "-p"],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-f", ""), bool_opt("subtitles", false, "Subtitles", "-n", "")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "dosbox",
        name: "DOSBox",
        kind: Kind::Emulator,
        aliases: &["dosbox-staging", "dosbox-x"],
        binaries: &["dosbox-staging", "dosbox-x", "dosbox"],
        platforms: &["MS-DOS"],
        extensions: &["exe", "com", "bat", "conf"],
        file_flag: &[],
        options: &[bool_opt("fullscreen", true, "Fullscreen", "-fullscreen", ""), bool_opt("exit", true, "Quit with the program", "-exit", "")],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
    RunnerSpec {
        id: "mame",
        name: "MAME",
        kind: Kind::Emulator,
        aliases: &[],
        binaries: &["mame"],
        platforms: &["Arcade"],
        extensions: &["zip", "7z", "chd"],
        file_flag: &[],
        options: &[
            bool_opt("fullscreen", true, "Fullscreen", "", "-window"),
            bool_opt("skip_gameinfo", true, "Skip the game info screen", "-skip_gameinfo", ""),
        ],
        via_proton: false,
        file_required: true,
        term_twice: true,
    },
];

pub fn spec(id: &str) -> Option<&'static RunnerSpec> {
    let id = canonical(id);
    RUNNERS.iter().find(|r| r.id == id)
}

pub fn canonical(name: &str) -> String {
    let n = name.trim().to_lowercase();
    RUNNERS.iter().find(|r| r.id == n || r.aliases.contains(&n.as_str())).map(|r| r.id.to_string()).unwrap_or(n)
}

impl RunnerSpec {
    pub fn option(&self, key: &str) -> Option<&OptionSpec> {
        self.options.iter().find(|o| o.key == key)
    }

    pub fn default_platform(&self) -> &'static str {
        self.platforms.first().copied().unwrap_or("")
    }

    pub fn merged_options(&self, config: &Config, game: Option<&Game>) -> serde_json::Map<String, serde_json::Value> {
        let mut out = serde_json::Map::new();
        for o in self.options {
            out.insert(o.key.into(), typed_value(o, o.default));
        }
        let global = config.runners.get(self.id).into_iter().flatten();
        for (k, v) in global.chain(game.into_iter().flat_map(|g| &g.launch.options)) {
            if let Some(o) = self.option(k) {
                out.insert(k.clone(), coerce(o, v));
            }
        }
        out
    }

    pub fn option_args(&self, options: &serde_json::Map<String, serde_json::Value>) -> Vec<String> {
        let mut args = Vec::new();
        for o in self.options {
            let v = options.get(o.key);
            match o.kind {
                "bool" => {
                    let on = v.and_then(|v| v.as_bool()).unwrap_or(o.default == "true");
                    let flag = if on { o.argument } else { o.off_argument };
                    args.extend(flag.split_whitespace().map(String::from));
                }
                _ => {
                    let s = v.and_then(|v| v.as_str()).unwrap_or("").to_string();
                    if !s.is_empty() && !o.argument.is_empty() {
                        args.extend(o.argument.split_whitespace().map(String::from));
                        args.push(if o.kind == "path" { paths::expand(&s).to_string_lossy().into() } else { s });
                    }
                }
            }
        }
        args
    }

    pub fn validate_option(&self, key: &str, value: &str) -> crate::Result<()> {
        let o = self.option(key).ok_or_else(|| crate::Error::Invalid(format!("{}: unknown option {key}", self.id)))?;
        match o.kind {
            "bool" => match value {
                "true" | "false" => Ok(()),
                _ => Err(crate::Error::Invalid(format!("{key} must be true or false"))),
            },
            _ => Ok(()),
        }
    }

    pub fn options_json(&self, config: &Config) -> serde_json::Value {
        let merged = self.merged_options(config, None);
        serde_json::Value::Array(
            self.options
                .iter()
                .map(|o| {
                    serde_json::json!({
                        "key": o.key, "type": o.kind, "default": typed_value(o, o.default), "label": o.label,
                        "choices": [], "value": merged.get(o.key).cloned().unwrap_or(serde_json::Value::Null),
                    })
                })
                .collect(),
        )
    }
}

fn typed_value(o: &OptionSpec, s: &str) -> serde_json::Value {
    match o.kind {
        "bool" => serde_json::Value::Bool(s == "true"),
        _ => serde_json::Value::String(s.to_string()),
    }
}

fn coerce(o: &OptionSpec, v: &toml::Value) -> serde_json::Value {
    match v {
        toml::Value::String(s) => typed_value(o, s),
        other => crate::modules::toml_to_json(other),
    }
}

#[derive(Debug, Clone, Default, PartialEq, serde::Serialize)]
pub struct Located {
    pub program: String,
    /// `config`, `path`, `universe`, or empty when nothing was found
    pub source: String,
    /// The version of Universe's build, when that is what runs.
    pub build: String,
}

pub(crate) fn on_path(bin: &str) -> Option<PathBuf> {
    if bin.contains('/') {
        let p = paths::expand(bin);
        return p.is_file().then_some(p);
    }
    on_system_path(bin).or_else(|| Some(crate::tools::dir().join(bin)).filter(|p| p.is_file()))
}

/// PATH without the tools Universe fetched.
pub(crate) fn on_system_path(bin: &str) -> Option<PathBuf> {
    if bin.is_empty() || bin.contains('/') {
        return None;
    }
    let mut dirs: Vec<PathBuf> = std::env::var_os("PATH").map(|p| std::env::split_paths(&p).collect()).unwrap_or_default();
    dirs.push("/run/wrappers/bin".into());
    dirs.iter().map(|d| d.join(bin)).find(|p| p.is_file())
}

pub fn system_program(spec: &RunnerSpec) -> Option<PathBuf> {
    spec.binaries.iter().find_map(|b| on_system_path(b))
}

pub fn locate(spec: &RunnerSpec, config: &Config) -> Located {
    let at = |p: PathBuf, source: &str| Located { program: p.to_string_lossy().into(), source: source.into(), build: String::new() };
    if spec.kind == Kind::Linux {
        return Located { source: "path".into(), ..Located::default() };
    }
    if let Some(exe) = config.runners.get(spec.id).and_then(|t| t.get("exe")).and_then(|v| v.as_str()).filter(|s| !s.is_empty()) {
        return at(on_path(exe).unwrap_or_else(|| paths::expand(exe)), "config");
    }
    if spec.kind == Kind::Proton {
        return at(on_path(&config.launch.umu_run).unwrap_or_default(), "path");
    }
    let system = || system_program(spec).map(|p| at(p, "path"));
    let ours =
        |version: &str| crate::components::find_build(spec.id, version).map(|b| Located { build: b.version.clone(), ..at(b.program_path(), "universe") });
    match crate::components::build_setting(config, spec.id).as_str() {
        "" => system().or_else(|| ours("")),
        "latest" => ours("").or_else(system),
        v => ours(v).or_else(|| ours("")).or_else(system),
    }
    .unwrap_or_default()
}

pub fn global_args(spec: &RunnerSpec, config: &Config) -> Vec<String> {
    match config.runners.get(spec.id).and_then(|t| t.get("args")) {
        Some(toml::Value::String(s)) => shell_words::split(s).unwrap_or_else(|_| vec![s.clone()]),
        Some(toml::Value::Array(a)) => a.iter().filter_map(|v| v.as_str().map(String::from)).collect(),
        _ => vec![],
    }
}

pub fn file_args(spec: &RunnerSpec, file: &Path) -> Vec<String> {
    let f = file.to_string_lossy().to_string();
    let dir = file.parent().map(|p| p.to_string_lossy().to_string());
    let target = match spec.id {
        "mame" => return vec!["-rompath".into(), dir.unwrap_or_default(), file.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or(f)],
        "dosbox" if f.to_lowercase().ends_with(".conf") => return vec!["-conf".into(), f],
        "scummvm" if !file.is_dir() => dir.unwrap_or(f),
        _ => f,
    };
    spec.file_flag.iter().map(|s| s.to_string()).chain([target]).collect()
}

/// The emulators that write their saves and caches beside themselves or into their working directory: the folder under
/// `$XDG_DATA_HOME` that holds them for Universe's build, whose slot an update prunes, and the variable that points the
/// program there (none: its working directory does).
const HOMES: &[(&str, &str, &str)] = &[("kytyps5", "KytyPS5", ""), ("sharpemu", "SharpEmu", "SHARPEMU_USER_DIR")];

#[derive(Debug, Clone, PartialEq)]
pub struct Home {
    pub dir: PathBuf,
    pub var: &'static str,
    /// `dir` is the one under `$XDG_DATA_HOME`: the launch makes it and points the program there.
    pub stable: bool,
}

/// Where `program` keeps its saves and caches: under `data` (`$XDG_DATA_HOME`) for Universe's build, else the program's own folder when it can write there.
pub fn home(spec: &RunnerSpec, program: &Path, data: &Path) -> Option<Home> {
    if crate::recomp::of(spec.id).is_some() {
        // A recomp reads its assets and `portable.txt` from its working directory: the folder its real program is in.
        let real = std::fs::canonicalize(program).unwrap_or_else(|_| program.to_path_buf());
        return real.parent().filter(|d| !d.as_os_str().is_empty()).map(|dir| Home { dir: dir.to_path_buf(), var: "", stable: false });
    }
    let &(_, name, var) = HOMES.iter().find(|(id, _, _)| *id == spec.id)?;
    let root = crate::components::root();
    let ours = |p: &Path| p.starts_with(&root) || std::fs::canonicalize(&root).is_ok_and(|r| p.starts_with(r));
    let own = std::fs::canonicalize(program).ok().filter(|p| !ours(program) && !ours(p)).and_then(|p| p.parent().map(Path::to_path_buf));
    match own.filter(|d| rustix::fs::access(d, rustix::fs::Access::WRITE_OK).is_ok()) {
        Some(dir) => Some(Home { dir, var, stable: false }),
        None => Some(Home { dir: data.join(name), var, stable: true }),
    }
}

pub fn to_json(spec: &RunnerSpec, config: &Config) -> serde_json::Value {
    let located = locate(spec, config);
    let available = match spec.kind {
        Kind::Linux => true,
        Kind::Proton => !located.program.is_empty() && config.proton_path(&config.launch.proton).is_some(),
        _ => !located.program.is_empty(),
    };
    let configured = config.runners.get(spec.id);
    serde_json::json!({
        "id": spec.id, "name": spec.name, "kind": spec.kind.as_str(), "aliases": spec.aliases,
        "binaries": spec.binaries, "platforms": spec.platforms, "extensions": spec.extensions,
        "exe": configured.and_then(|t| t.get("exe")).and_then(|v| v.as_str()).unwrap_or(""),
        "build": crate::components::build_setting(config, spec.id), "version": located.build,
        "builds": crate::components::installed(spec.id).into_iter().rev().map(|b| b.version).collect::<Vec<_>>(),
        "args": shell_words::join(global_args(spec, config)),
        "gamescope": configured.and_then(|t| t.get("gamescope")).and_then(|v| v.as_bool()),
        "path": located.program, "source": located.source, "available": available,
        "options": spec.options_json(config),
        "plays": crate::recomp::of(spec.id).map_or("", |r| r.game),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn aliases_resolve() {
        assert_eq!(canonical("yuzu"), "eden");
        assert_eq!(canonical("Citra"), "azahar");
        assert_eq!(canonical("native"), "linux");
        assert_eq!(canonical("reicast"), "flycast");
        assert_eq!(canonical("dolphin"), "dolphin");
        assert_eq!(canonical("unknown-thing"), "unknown-thing");
        assert!(spec("wine").is_some() && spec("umu").is_some());
    }

    #[test]
    fn options_merge_and_flag() {
        let s = spec("dolphin").unwrap();
        let mut cfg = Config::default();
        let mut t = toml::Table::new();
        t.insert("batch".into(), toml::Value::Boolean(false));
        t.insert("user_directory".into(), toml::Value::String("~/dolphin".into()));
        cfg.runners.insert("dolphin".into(), t);
        let merged = s.merged_options(&cfg, None);
        assert_eq!(merged["batch"], false);
        let args = s.option_args(&merged);
        assert_eq!(args[0], "-u");
        assert!(args[1].ends_with("/dolphin"));
        let mut g = Game::new("x");
        g.launch.options.insert("batch".into(), toml::Value::Boolean(true));
        let merged = s.merged_options(&cfg, Some(&g));
        assert_eq!(s.option_args(&merged)[0], "--batch");
        assert!(s.validate_option("batch", "maybe").is_err());
        assert!(s.validate_option("nope", "1").is_err());
    }

    #[test]
    fn file_args_shapes() {
        assert_eq!(file_args(spec("dolphin").unwrap(), Path::new("/g/F-Zero GX.iso")), vec!["-e", "/g/F-Zero GX.iso"]);
        assert_eq!(file_args(spec("mame").unwrap(), Path::new("/roms/sf2.zip")), vec!["-rompath", "/roms", "sf2"]);
        assert_eq!(file_args(spec("dosbox").unwrap(), Path::new("/d/game.conf")), vec!["-conf", "/d/game.conf"]);
        assert_eq!(file_args(spec("ryujinx").unwrap(), Path::new("/s/a.nsp")), vec!["/s/a.nsp"]);
        let sh = spec("shadps4").unwrap();
        assert_eq!(sh.option_args(&sh.merged_options(&Config::default(), None))[..2], ["-f", "true"]);
    }
}
