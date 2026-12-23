// Colour reaches a terminal only; NO_COLOR and CLICOLOR_FORCE are honoured.
use anstream::{eprint, eprintln, print, println};
use clap::{Parser, Subcommand};
use comfy_table::{presets::UTF8_FULL_CONDENSED, Attribute, Cell, ColumnConstraint, ContentArrangement, Table};
use owo_colors::OwoColorize;
use serde_json::Value;

use crate::core::Core;
use crate::journal::Locale;
use crate::launcher;
use crate::sessions;

const AFTER_HELP: &str = "\
Games are named by id, whole word, substring or path; an ambiguous name asks on a terminal and fails elsewhere.
A game starts through its runner: proton (umu-run), wine, linux, or an emulator (`universe runner ls`); `universe add <file> --runner <id>` adds one.
A game runs as the transient unit universe-game-<id>-<session>.service; `universe session-end` closes it when its cgroup empties.

Files:
  ~/.config/universe/config.toml — paths, launch defaults, enabled modules and sources, [modules.<id>] and [sources.<id>] settings, keys
  ~/.local/share/universe/games/<id>/ — game.toml, sessions.jsonl, journal/, media/
  ~/.config/universe/modules/<id>/, ~/.config/universe/sources/<id>/ — user modules and sources, overriding the shipped ones
  ~/.local/share/universe/modules/<id>/, ~/.local/share/universe/sources/<id>/ — their data: caches, logins
  ~/.local/share/universe/saves/<id>/ — a game's save backups, as ludusavi lays them out (paths.saves_root)
  ~/.local/share/universe/ludusavi/ — the config and manifest of Universe's ludusavi, apart from your own
  ~/.local/state/universe/current-session.json — the running session
  ~/.local/state/universe/logs/<id>/<session>/ — Proton's and DXVK's logs of a launch with debug_log on; the game's own output is the journal's (`universe logs`)
  $XDG_RUNTIME_DIR/universe/controller.lock — held by the one controller watcher (the launcher's, or a session's)
  $XDG_RUNTIME_DIR/universe/active-pad — the sysfs device of the pad a button was last pressed on: player 1 in the emulators

Environment:
  UNIVERSE_CONFIG_HOME, UNIVERSE_DATA_HOME, UNIVERSE_STATE_HOME, UNIVERSE_CACHE_HOME — replace the XDG directories
  UNIVERSE_MODULES_PATH, UNIVERSE_SOURCES_PATH — extra module and source roots, colon-separated
  RUST_LOG — tracing filter, warn (and each screenshot's timings) by default

Errors are printed as `universe: <kind>: <message>` on stderr. --json works on every command: a command that changes something
prints one object, {\"ok\", \"error\", \"message\", \"result\"}, as does any command that fails.
A command that asks first takes --yes; without a terminal, or under --json, it refuses rather than ask.

Exit status: 0 done; 1 failed, in whole or in part; 2 usage (the command line, or a question no one can answer); 130 play stopped by a second Ctrl-C.";

#[derive(Parser, Debug)]
#[command(name = "universe", version = crate::build(), about = "Universe: launch, record and remember your games", after_long_help = AFTER_HELP)]
pub struct Cli {
    /// Print raw JSON instead of tables
    #[arg(long, global = true)]
    pub json: bool,
    #[command(subcommand)]
    pub cmd: Option<Cmd>,
}

#[derive(Subcommand, Debug)]
pub enum Cmd {
    /// Library, last played first (default command)
    Ls {
        /// Show hidden games too
        #[arg(long)]
        all: bool,
        /// The games rm removed instead: what restore brings back
        #[arg(long, conflicts_with = "all")]
        removed: bool,
    },
    /// Launch a game (exact › word › substring or path) and wait for it to end; the game ends with this command (Ctrl-C stops it, or calls off a launch still getting ready)
    #[command(alias = "launch")]
    Play {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// DRM connector the game runs on, e.g. DP-1 (default: the desktop profile decides)
        #[arg(long, default_value = "")]
        screen: String,
        /// Return once launched and leave the game to systemd instead of waiting for the session to end
        #[arg(long)]
        no_wait: bool,
    },
    /// Ask the assistant about a game: it answers from the picture of the running game, the play time, the journal, the achievements and the saves it can read (needs the assistant module on)
    Ask {
        /// Game: exact id, then whole word, substring or path
        name: String,
        #[arg(required_unless_present = "history")]
        question: Option<String>,
        /// This image in place of the running game's own picture
        #[arg(long, value_name = "PNG", conflicts_with = "no_picture")]
        picture: Option<std::path::PathBuf>,
        /// Send no picture
        #[arg(long)]
        no_picture: bool,
        /// Print exactly what would be sent, and send nothing
        #[arg(long)]
        dry_run: bool,
        /// The questions answered in the running play session
        #[arg(long, conflicts_with_all = ["question", "picture", "no_picture", "dry_run"])]
        history: bool,
    },
    /// Stop the running session
    Stop,
    /// Current session and last sessions
    Status,
    /// The sites a game can be searched on (IGDB, SteamGridDB, ProtonDB, PCGamingWiki, Lutris, HowLongToBeat); with a site, opens the search where this session can
    Links {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// Site id to open; omitted, lists them all with their links
        site: Option<String>,
    },
    /// Source, build, installed version, prefix, hours, modules
    Info {
        /// Game: exact id, then whole word, substring or path
        name: String,
    },
    /// Search a source's catalogue
    Search {
        query: String,
        /// Source id; the one enabled when omitted
        #[arg(long)]
        source: Option<String>,
    },
    /// Install a title from a source
    Install {
        /// Id in the source's catalogue
        id: String,
        /// Source id; the one enabled when omitted
        #[arg(long)]
        source: Option<String>,
    },
    /// The games with an update and how each is updated, then the store updates after asking; or update one game
    Update {
        /// Game: exact id, then whole word, substring or path; lists pending updates when omitted, of the games not hidden
        name: Option<String>,
        /// Every game, hidden ones too: its version, upstream's latest and its status
        #[arg(long, conflicts_with = "name")]
        all: bool,
        /// After updating the game by hand: take upstream's newest build, or BUILD, as the one installed
        #[arg(long, value_name = "BUILD", num_args = 0..=1, default_missing_value = "", requires = "name")]
        mark_current: Option<String>,
        /// Do not ask before updating
        #[arg(long, short)]
        yes: bool,
    },
    /// Remove a game: parks recordings and journal; --purge trashes the prefix
    Rm {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// Do not ask for confirmation
        #[arg(long, short)]
        yes: bool,
        /// Also trash the Wine prefix
        #[arg(long)]
        purge: bool,
    },
    /// Bring back a game rm removed: unhides it and moves its recordings back, never over a file already there
    Restore {
        /// Game: exact id, then whole word, substring or path
        name: String,
    },
    /// Uninstall a game: trashes its install folder, keeps it in the library
    Uninstall {
        /// Game: exact id, then whole word, substring or path; with --source, the store's id of an install no library game uses
        name: String,
        /// Do not ask for confirmation
        #[arg(long, short)]
        yes: bool,
        /// Trash that store's install of <name>, which the library does not hold, or its stopped download
        #[arg(long)]
        source: Option<String>,
    },
    /// Where a game's data lives, each part's size: install, prefix, saves, Universe's files, recordings, logs; or act on its prefix
    Data {
        /// Game: exact id, then whole word, substring or path
        name: String,
        #[command(subcommand)]
        action: Option<DataCmd>,
    },
    /// Universe's folders with their size and free space, the games by size, and what no game holds any more
    Storage {
        #[command(subcommand)]
        action: Option<StorageCmd>,
    },
    /// A game's saves through ludusavi: where they are, the backups kept, backing up, restoring, exporting
    Saves {
        #[command(subcommand)]
        action: SavesCmd,
    },
    /// Add a game by its file: a program, or a ROM, image or folder for an emulator
    Add {
        /// The game file (a .exe for proton/wine, a native program for linux, a ROM or image for an emulator)
        file: std::path::PathBuf,
        /// Runner id: proton, wine, linux, dolphin, eden, ryujinx, rpcs3, melonds, mgba, pcsx2, duckstation, cemu, azahar, ppsspp, xemu, xenia, shadps4, kytyps5, sharpemu, vita3k, mupen64plus, snes9x, flycast, scummvm, dosbox, mame (an alias such as yuzu or citra works)
        #[arg(long, short)]
        runner: String,
        /// Title; the file's name, cleaned of release tags, when omitted
        #[arg(long, short, default_value = "")]
        title: String,
        /// Platform; the runner's first when omitted (Dolphin: "Nintendo GameCube" or "Nintendo Wii")
        #[arg(long, short, default_value = "")]
        platform: String,
        /// Fetch artwork right away
        #[arg(long)]
        media: bool,
    },
    /// Runners: what starts a game (proton, wine, linux and the emulators), where each was found, their options
    Runner {
        #[command(subcommand)]
        action: RunnerCmd,
    },
    /// Components: the Proton and Wine builds, emulators and tools, those on the system and those Universe installs and updates
    #[command(alias = "components")]
    Component {
        #[command(subcommand)]
        action: ComponentCmd,
    },
    /// Record a question from the microphone and print it, read on this machine; Enter or Ctrl-C ends it
    Listen {
        /// Game whose names help read it: the running one when left out
        name: Option<String>,
        /// Microphone, an id of --inputs; else voice.input, else the system's default
        #[arg(long)]
        input: Option<String>,
        /// List the microphones instead
        #[arg(long, conflicts_with_all = ["name", "input"])]
        inputs: bool,
    },
    /// Set game keys: runner=dolphin proton=proton-em options.fullscreen=false capture.cursor=true hidden=true
    Set {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// key=value; launch keys (`universe launch-keys`) need no `launch.` prefix, a runner option is options.<key>; the installed
        /// version is version.pin (said by hand), version.probe (@<file> or @<file>:<regex>, where the files hold it),
        /// version.switch_title_id, version.seen (the upstream build taken as installed), version.seen_installed (the version installed then)
        /// and version.final=true (no update flagged)
        pairs: Vec<String>,
    },
    /// The launch keys: what `set` and `config set launch.*` take, with each one's type, default and scope
    #[command(name = "launch-keys")]
    LaunchKeys,
    /// Sessions of a game
    Sessions {
        /// Game: exact id, then whole word, substring or path
        name: String,
    },
    /// Play time over a week (the default), a month, a year or all time: the totals, the time of each day (week, month) or month
    /// (year, all), the games ranked by time; with a game, that game's time and its records across all time. A day runs from 06:00
    /// to 06:00, a session past 06:00 counts on both days; hidden and removed games count; hours with no date (Lutris's) count in
    /// --all alone
    Stats {
        /// Monday to Sunday
        #[arg(long, group = "period")]
        week: bool,
        /// The calendar month
        #[arg(long, group = "period")]
        month: bool,
        /// The calendar year
        #[arg(long, group = "period")]
        year: bool,
        /// From the first day played to today
        #[arg(long, group = "period")]
        all: bool,
        /// Any day of the period, YYYY-MM-DD; default today
        #[arg(long, value_name = "DATE")]
        at: Option<String>,
        /// Game: exact id, then whole word, substring or path
        name: Option<String>,
    },
    /// What a session's processes wrote: the unit's journal, the launched command line first
    Logs {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// A session id (`universe sessions`); default the running one, else the last played
        session: Option<String>,
        /// The last N lines; 0 prints them all
        #[arg(short = 'n', long, default_value_t = 200)]
        lines: usize,
        /// Keep printing as the game writes (the running session)
        #[arg(short, long)]
        follow: bool,
    },
    /// Journal entries of a game
    Journal {
        /// Game: exact id, then whole word, substring or path
        name: Option<String>,
        /// Trash the entry of this session (a pending one is cancelled)
        #[arg(long, value_name = "SESSION")]
        remove: Option<String>,
        /// Write the entry of this session now: a retry, or a first entry for a session that never had one
        #[arg(long, value_name = "SESSION")]
        write: Option<String>,
        /// With --write: replace the entry the session already has
        #[arg(long)]
        force: bool,
        /// Start the entry owed to the oldest session waiting for another try; without a game, across the library
        #[arg(long)]
        retry: bool,
        /// Do not ask for confirmation
        #[arg(long, short)]
        yes: bool,
    },
    /// Recordings of a game
    Recordings {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// Trash the recording of this session; the hours stay
        #[arg(long, value_name = "SESSION")]
        remove: Option<String>,
        /// Do not ask for confirmation
        #[arg(long, short)]
        yes: bool,
    },
    /// Artwork of a game (`all` refreshes every game)
    Media {
        /// Game: exact id, then whole word, substring or path, or `all`
        name: String,
        #[command(subcommand)]
        action: MediaCmd,
    },
    /// Modules and their settings
    Module {
        #[command(subcommand)]
        action: ModuleCmd,
    },
    /// Sources and their settings
    Source {
        #[command(subcommand)]
        action: SourceCmd,
    },
    /// Extensions: modules, sources and themes that do not ship with Universe, from its index, a URL, an archive or a folder
    #[command(alias = "extensions")]
    Extension {
        #[command(subcommand)]
        action: ExtensionCmd,
    },
    /// Sources and their state: login, cached library, install folder
    Sources,
    /// Log into a source: prints the link and what to do there, then takes the code or key, from the terminal or piped on stdin
    Login {
        /// Source id
        source: String,
        /// The code or key the link leads to; without a terminal, the command prints the link and stops
        code: Option<String>,
    },
    /// Owned titles of a source
    Library {
        /// Source id; the one enabled when omitted
        source: Option<String>,
        /// Fetch again instead of reading the cache
        #[arg(long)]
        refresh: bool,
    },
    /// Scan installed games of the sources (all by default)
    Scan {
        /// Source id; every source when omitted
        source: Option<String>,
        /// Add only this install to the library, by the store's id; the source is the one enabled when omitted
        #[arg(long)]
        only: Option<String>,
    },
    /// Import the Lutris library (report only without --apply)
    Migrate {
        /// Write the games and their hours instead of reporting
        #[arg(long)]
        apply: bool,
    },
    /// What other launchers (Lutris, Steam, Heroic) and the emulators' own folders hold on this machine, and what can be imported
    Discover,
    /// Check prerequisites of the core, the enabled modules and sources; past a config.toml that does not read, on the defaults
    Doctor,
    /// After an install: put the desktop's part in place (GNOME's shell extension), then run doctor
    Setup,
    /// Universe Big Screen in Steam's library, for Game Mode
    Steam {
        #[command(subcommand)]
        action: SteamCmd,
    },
    /// Global config
    Config {
        #[command(subcommand)]
        action: ConfigCmd,
    },
    /// Playback outputs; with an id, play through that one: the system default, as the desktop's own picker sets it
    Output {
        /// The output's id, as the list prints it
        id: Option<String>,
    },
    /// Take a screenshot through the module that provides one
    Screenshot,
    /// The player's own screenshots, newest first: of one game, or of every game
    Screenshots {
        /// Game: exact id, then whole word, substring or path
        name: Option<String>,
        /// Trash this shot (its file name) and drop it from the journal entry naming it
        #[arg(long, value_name = "NAME")]
        remove: Option<String>,
        /// Skip the confirmation
        #[arg(short, long)]
        yes: bool,
    },
    /// A game's achievements, as its store last listed them
    Achievements {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// Ask the store again instead of reading the cache
        #[arg(long)]
        refresh: bool,
        /// Show the latest unlocks again over the running game, as banners; nothing reaches the store
        #[arg(long, conflicts_with = "refresh")]
        replay: bool,
        /// With --replay: only the N latest
        #[arg(long, value_name = "N", requires = "replay")]
        count: Option<usize>,
    },
    /// Controller macros: paddles and spare buttons bound to actions
    Controller {
        #[command(subcommand)]
        action: ControllerCmd,
    },
    /// Wi-Fi through NetworkManager: the networks in range (default), joining, forgetting
    Network {
        #[command(subcommand)]
        action: Option<NetworkCmd>,
    },
    /// Bluetooth through BlueZ: paired and found devices (default), pairing, forgetting
    Bluetooth {
        #[command(subcommand)]
        action: Option<BluetoothCmd>,
    },
    /// The Universe session's PIN lock: whether a PIN is set, forgetting it, the sleep watcher
    Lock {
        #[command(subcommand)]
        action: LockCmd,
    },
    /// Reload config, reread the library, add the games under the emulators' own folders (universe discover lists them)
    Rescan,
    /// Close a session: run by systemd's ExecStopPost when the game's cgroup empties
    #[command(name = "session-end", hide = true)]
    SessionEnd { id: String, session: String },
    /// Read the registry's withdrawals again when they are hours old: the unit `play --no-wait` leaves beside the game
    #[command(name = "withdrawn-refresh", hide = true)]
    WithdrawnRefresh,
    /// File a recording under the session (capture module's session-end hook)
    #[command(name = "recording-file", hide = true)]
    RecordingFile {
        session: String,
        path: String,
        /// JSON `{"started_at": RFC3339, "pauses": [[from, to]]}`: the recorder's clock against the wall's
        #[arg(long)]
        timeline: Option<String>,
    },
    /// Add a journal entry to the session (journal module's post-process hook)
    #[command(name = "journal-add", hide = true)]
    JournalAdd { session: String, entry: String },
    /// Mark an achievement unlocked in the game's cache (a source's post-launch hook); prints whether it is new
    #[command(name = "achievement-unlocked", hide = true)]
    AchievementUnlocked {
        id: String,
        /// JSON `{"key", "name", "description", "unlocked_at", "icon", …}`
        achievement: String,
    },
    /// The running game's window as the shell extension lists it (capture module's post-launch hook)
    #[command(name = "session-window", hide = true)]
    SessionWindow {
        /// Block up to this many seconds for the window to map, then focus it
        #[arg(long)]
        wait: Option<u64>,
        /// A window recording's restore token file, for a desktop whose portal forgets the window chosen; with --wait, the
        /// window to record is waited for in place of the first one
        #[arg(long)]
        restore: Option<std::path::PathBuf>,
        /// Block until a recording of this window should move on; prints whether it should
        #[arg(long, requires = "wait", conflicts_with = "restore")]
        left: Option<String>,
    },
    /// The connector's current mode: width, height, refresh (capture module's fps choices)
    #[command(name = "screen-mode", hide = true)]
    ScreenMode {
        /// DRM connector, e.g. DP-1 (default: the desktop profile decides)
        #[arg(default_value = "")]
        screen: String,
    },
    /// The render node of the GPU games draw on (tools/ui-record's, the GPU tests')
    #[command(name = "render-node", hide = true)]
    RenderNode,
    /// The overlay's unit over a game in its own gamescope: universe-ui, then the pads' macros if it goes before the game
    #[command(hide = true)]
    Overlay {
        /// Where splash writes that gamescope's display
        display: std::path::PathBuf,
    },
    /// gamescope's primary child: the keep-alive window, then the game (universe splash [--image P] -- <cmd…>)
    #[command(hide = true)]
    Splash {
        #[arg(long)]
        image: Option<std::path::PathBuf>,
        #[arg(trailing_var_arg = true, allow_hyphen_values = true, required = true)]
        cmd: Vec<String>,
    },
    /// Put the full screen niri or Cinnamon missed for the game in <unit> into effect until stopped: the unit a launch binds to it
    #[command(name = "fill-screen", hide = true)]
    FillScreen {
        unit: String,
        /// The game's own setting says full screen
        #[arg(long)]
        setting: bool,
    },
    /// Hold the desktop's idle inhibitor until stopped: the unit a launch binds to the game (desktop.keep_awake)
    #[command(name = "keep-awake", hide = true)]
    KeepAwake {
        /// What the desktop shows as the reason
        #[arg(long, default_value = "a game is running")]
        reason: String,
    },
    /// Save what the gamescope around this process shows to <path>, through its own screenshot: the screenshot module inside the launcher's gamescope
    #[command(name = "nest-shot", hide = true)]
    NestShot {
        path: std::path::PathBuf,
        /// The overlay layers too (mangoapp's HUD), not the game alone
        #[arg(long)]
        overlays: bool,
    },
    /// Save a screenshot to <path> through the desktop (desktop.profile): the screenshot module off gamescope
    #[command(name = "desktop-shot", hide = true)]
    DesktopShot {
        path: std::path::PathBuf,
        /// DRM connector of a whole-screen shot, e.g. DP-1 (default: the desktop's choice)
        #[arg(long, default_value = "")]
        screen: String,
        /// The focused window alone
        #[arg(long)]
        window: bool,
        /// Draw the pointer
        #[arg(long)]
        cursor: bool,
    },
    /// Show the desktop's on-screen display: <icon> is a themed icon name, --level in [0, 1] draws a bar
    #[command(name = "osd", hide = true)]
    Osd {
        icon: String,
        label: String,
        #[arg(long)]
        level: Option<f64>,
    },
    /// Completion candidates for the shell: games | sources | modules | …
    #[command(name = "__complete", hide = true)]
    Complete { what: String },
    /// Write the Fish completions and the man pages under <dir>, or with --markdown one Markdown page per command (the site's CLI reference)
    #[command(name = "__generate", hide = true)]
    Generate {
        dir: std::path::PathBuf,
        #[arg(long)]
        markdown: bool,
    },
}

const MEDIA_SLOTS: [&str; 7] = ["box_front", "square", "banner", "background", "logo", "wallpaper", "screenshot"];

#[derive(Subcommand, Debug)]
pub enum MediaCmd {
    /// Fetch art and details from the game's store, Steam, GOG GamesDB, libretro (and SteamGridDB with a key)
    Refresh {
        /// Fetch again even when every slot is filled
        #[arg(long)]
        force: bool,
    },
    /// Every slot: what shows, the fetched default, the override, where each came from
    Status,
    /// Pick a file or a URL for a slot: its override, kept over what refresh fetches
    Set {
        #[arg(value_parser = MEDIA_SLOTS)]
        slot: String,
        /// Image file or http(s) URL, placed under the game's media/picked/
        source: String,
    },
    /// Remove a slot's pick, so it shows the fetched default again
    Unset {
        #[arg(value_parser = MEDIA_SLOTS)]
        slot: String,
    },
    /// List the candidates of a slot
    Candidates {
        #[arg(default_value = "box_front", value_parser = MEDIA_SLOTS)]
        slot: String,
        /// The provider's page (50 per page)
        #[arg(long, default_value_t = 0)]
        page: u32,
    },
    /// Search the provider's games by name (the title when empty), to find the id to pin
    Search { query: Vec<String> },
    /// Pin the game to a provider id
    Pin {
        #[arg(value_parser = ["steam", "gamesdb", "sgdb"])]
        provider: String,
        /// The game's id at the provider
        id: String,
    },
}

#[derive(Subcommand, Debug)]
pub enum DataCmd {
    /// Move the prefix into prefixes_root (a rename, or a copy across filesystems); every game on it follows. Steam's compatdata stays
    MovePrefix {
        /// Do not ask for confirmation
        #[arg(long, short)]
        yes: bool,
    },
    /// Trash Universe's prefix once its saves are backed up: the next launch makes a fresh one
    ResetPrefix {
        /// Do not ask for confirmation
        #[arg(long, short)]
        yes: bool,
    },
    /// winecfg in the game's prefix
    Winecfg,
    /// winetricks in the game's prefix, with its verbs; none opens its window
    Winetricks { verbs: Vec<String> },
    /// Run a Windows program in the game's prefix
    Run {
        exe: std::path::PathBuf,
        #[arg(trailing_var_arg = true, allow_hyphen_values = true)]
        args: Vec<String>,
    },
    /// Stop the prefix's wineserver, and every program in the prefix with it
    Kill,
}

#[derive(Subcommand, Debug)]
pub enum StorageCmd {
    /// Trash a leftover the storage view lists, named by its path
    Trash {
        path: String,
        /// Do not ask for confirmation
        #[arg(long, short)]
        yes: bool,
    },
}

#[derive(Subcommand, Debug)]
pub enum SavesCmd {
    /// Where ludusavi finds the saves, and the backups kept
    #[command(alias = "ls")]
    List {
        /// Game: exact id, then whole word, substring or path
        name: String,
    },
    /// Back the saves up now; unchanged saves make no new backup
    Backup {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// The unit a session's end starts: a game with nothing to back up is passed over without an error
        #[arg(long, hide = true)]
        auto: bool,
    },
    /// Put a backup's saves back where the game reads them
    Restore {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// The backup's id (`universe saves list`); the latest when omitted
        backup: Option<String>,
        /// Do not ask for confirmation
        #[arg(long, short)]
        yes: bool,
    },
    /// Every backup of the game in one zip, which any ludusavi restores from once unpacked
    Export {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// The folder the zip lands in
        #[arg(default_value = ".")]
        to: String,
    },
    /// The game's cloud saves through its store: their state, a sync now, or the side a conflict keeps
    Cloud {
        /// Game: exact id, then whole word, substring or path
        name: String,
        /// Bring the cloud's saves down, as before a session
        #[arg(long, group = "cloud_action")]
        download: bool,
        /// Send the saves up, as after a session
        #[arg(long, group = "cloud_action")]
        upload: bool,
        /// Settle a conflict with the saves on this device: the cloud's are replaced
        #[arg(long, group = "cloud_action")]
        keep_local: bool,
        /// Settle a conflict with the cloud's saves: the ones here are backed up, then replaced
        #[arg(long, group = "cloud_action")]
        keep_cloud: bool,
        /// Do not ask for confirmation
        #[arg(long, short)]
        yes: bool,
    },
}

#[derive(Subcommand, Debug)]
pub enum RunnerCmd {
    /// Every runner: its platforms, where its program was found, whether it is usable
    #[command(alias = "list")]
    Ls,
    /// One runner's options and their current global values
    Options {
        /// Runner id
        id: String,
    },
    /// Set a runner's global keys: exe=/path args="--flag" fullscreen=false gamescope=false (an empty value resets)
    Set {
        /// Runner id
        id: String,
        /// key=value, validated against the runner's options
        pairs: Vec<String>,
    },
}

#[derive(Subcommand, Debug)]
pub enum ComponentCmd {
    /// Every component: what runs, what Universe installed, what the catalogue offers
    #[command(alias = "list")]
    Ls {
        /// Fetch the catalogue even when the cached one is less than a day old
        #[arg(long)]
        refresh: bool,
    },
    /// Install a build: the newest this machine runs when no version is given
    Install {
        /// Component id (universe component ls)
        id: String,
        version: Option<String>,
        /// Accept the component's notice without asking
        #[arg(long, short)]
        yes: bool,
    },
    /// Remove a build Universe installed
    Remove { id: String, version: String },
    /// Remove every build Universe installed of a component
    Uninstall { id: String },
    /// Install what is newer than Universe's builds, keeping the previous one; every component when no id is given
    Update { id: Option<String> },
    /// Remove Universe's newest build and never take its version again
    Rollback { id: String },
    /// What runs: latest (Universe's newest build), system (a runner's own program) or a version
    Use { id: String, build: String },
}

#[derive(Subcommand, Debug)]
pub enum ExtensionCmd {
    /// The index's extensions and the installed ones
    #[command(alias = "list")]
    Ls,
    /// Install an extension, asking first: an id from the index, an https:// URL, or the path (./x, ~/x, /x) of an archive (tar or zip) or a folder
    Install {
        what: String,
        /// Install without asking
        #[arg(long, short)]
        yes: bool,
    },
    /// Fetch installed extensions again from where they came from: the index's newer version, else the URL, archive or folder; every one when no id is given
    Update {
        id: Option<String>,
        /// Replace a link's extension whose file changed, without asking
        #[arg(long, short)]
        yes: bool,
    },
    /// Remove an installed extension, a module or a source switched off first
    Remove { id: String },
    /// Check an extension's folder and write what sharing it takes: its archive, and its entry for the registry
    Pack {
        folder: std::path::PathBuf,
        /// Where the files go, else the current folder, or beside the packed one when run from inside it
        #[arg(long)]
        out: Option<std::path::PathBuf>,
        /// Where the archive will be downloaded from, else a release of the manifest's `homepage` is guessed
        #[arg(long)]
        url: Option<String>,
        /// Do not open the proposal page
        #[arg(long)]
        no_open: bool,
    },
}

#[derive(Subcommand, Debug)]
pub enum SourceCmd {
    /// Installed sources
    #[command(alias = "list")]
    Ls,
    /// Enable a source
    Enable {
        /// Source id
        id: String,
    },
    /// Disable a source
    Disable {
        /// Source id
        id: String,
    },
    /// Settings of a source, global or merged with a game's
    Settings {
        /// Source id
        id: String,
        /// Game: exact id, then whole word, substring or path: merge its overrides
        game: Option<String>,
    },
    /// Set source settings: key=value…, globally or for --game
    Set {
        /// Source id
        id: String,
        /// key=value, validated against the source's settings
        pairs: Vec<String>,
        /// Write a game-scope key into this game's game.toml instead of config.toml
        #[arg(long)]
        game: Option<String>,
    },
}

#[derive(Subcommand, Debug)]
pub enum ModuleCmd {
    /// Installed modules
    #[command(alias = "list")]
    Ls,
    /// Enable a module
    Enable {
        /// Module id
        id: String,
    },
    /// Disable a module
    Disable {
        /// Module id
        id: String,
    },
    /// Settings of a module, global or merged with a game's
    Settings {
        /// Module id
        id: String,
        /// Game: exact id, then whole word, substring or path: merge its overrides
        game: Option<String>,
    },
    /// Set module settings: key=value…, globally or for --game
    Set {
        /// Module id
        id: String,
        /// key=value, validated against the module's settings
        pairs: Vec<String>,
        /// Write into this game's game.toml instead of config.toml
        #[arg(long)]
        game: Option<String>,
    },
}

#[derive(Subcommand, Debug)]
pub enum SteamCmd {
    /// Add Universe Big Screen, with its artwork, to every Steam user's non-Steam games, or update it; their other shortcuts stay as they are, with a backup of each file beside it. A running Steam is left alone
    Add {
        /// Close Steam first and start it again after: Steam rewrites its shortcuts when it exits
        #[arg(long)]
        restart: bool,
    },
    /// Take Universe Big Screen and its artwork out of every Steam user's non-Steam games
    Remove {
        /// Close Steam first and start it again after
        #[arg(long)]
        restart: bool,
    },
}

#[derive(Subcommand, Debug)]
pub enum ConfigCmd {
    /// Resolved config, or one dotted key
    Get {
        /// Dotted key, e.g. launch.proton
        key: Option<String>,
    },
    /// Write a dotted key (an empty value deletes it); a key config.toml does not take is refused, naming the closest one
    Set {
        /// Dotted key, e.g. launch.proton
        key: String,
        /// Empty deletes the key
        #[arg(default_value = "")]
        value: String,
    },
}

#[derive(Subcommand, Debug)]
pub enum ControllerCmd {
    /// Connected pads with their buttons, then the macros and presets
    #[command(alias = "list")]
    Ls,
    /// Run the macro engine (the launcher and a game's unit start it themselves)
    Watch {
        /// One JSON object per line on stdout, commands on stdin
        #[arg(long)]
        json: bool,
        /// Wait for the running watcher to end instead of exiting at once
        #[arg(long)]
        wait: bool,
    },
    /// Bind an action to a button
    Bind {
        /// Family: dualsense-edge, xbox-elite, … or `*` for every pad
        family: String,
        /// Button: paddle_left, fn_right, guide, …
        button: String,
        /// press or hold
        #[arg(value_parser = crate::controller::TRIGGERS)]
        trigger: String,
        /// volume_up, volume_down, mute, screenshot, mangohud, stop, keys, command
        action: String,
        /// For `keys`: the combo, e.g. Super_L+F12
        #[arg(long, default_value = "")]
        keys: String,
        /// For `command`: run with sh -c
        #[arg(long, default_value = "")]
        command: String,
    },
    /// Remove a button's macro (both triggers when none is given)
    Unbind {
        family: String,
        button: String,
        #[arg(value_parser = crate::controller::TRIGGERS)]
        trigger: Option<String>,
    },
    /// Press a button on the pad: its code becomes the slot's
    Learn {
        family: String,
        /// The slot the pressed button will drive
        slot: String,
    },
    /// Forget a learned button (the shipped codes apply again)
    Forget { family: String, slot: String },
    /// A pad as tests/pads records it: ids, keys, axis ranges, driver, HID report descriptor and what the modules see (SDL3's view)
    Dump {
        /// A pad's id from `controller ls`; every pad when none
        id: Option<String>,
        /// Ask for each button, stick and trigger in turn and record what the pad reports for it
        #[arg(long)]
        walk: bool,
    },
    /// Set a pad's lightbar (a DualSense or DualShock 4): kept for the pad and put on again when it connects while Universe runs
    Light {
        /// A pad's id from `controller ls`
        id: String,
        /// blue, red, green, pink, white, orange, yellow, purple, cyan, off or #rrggbb; `default` forgets the choice
        colour: String,
        /// Percent of the colour's full brightness
        #[arg(long, default_value_t = 100, value_parser = clap::value_parser!(u8).range(0..=100))]
        brightness: u8,
    },
    /// Drop a Bluetooth pad's link and bring it back, then tell the running game's modules (a cable's pad has to be re-plugged)
    Reconnect {
        /// A pad's id from `controller ls`, or `all`
        #[arg(default_value = "all")]
        id: String,
    },
}

#[derive(Subcommand, Debug)]
pub enum NetworkCmd {
    /// The link, then the Wi-Fi networks in range
    #[command(alias = "list")]
    Ls,
    /// Ask the Wi-Fi card for a fresh scan
    Scan,
    /// Join a network; a new secured one reads its password from the terminal or stdin
    Connect { ssid: String },
    /// Delete a saved network
    Forget { ssid: String },
    /// Turn Wi-Fi on or off
    Wifi {
        #[arg(value_parser = ["on", "off"])]
        state: String,
    },
    /// Run NetworkManager's internet check now
    Check,
    /// Stream the state and each command's outcome: what the launcher's Network pages run
    Watch {
        /// One JSON object per line on stdout, commands on stdin
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand, Debug)]
pub enum LockCmd {
    /// Whether a PIN is set, and how long a wrong try left the next one waiting
    Status,
    /// Remove the PIN without asking for it: the way back in when it is forgotten
    Forget,
    /// Hold the system's sleep until the launcher shows its lock: what the session's launcher runs
    Watch {
        /// One JSON object per line on stdout, commands on stdin
        #[arg(long)]
        json: bool,
    },
}

#[derive(Subcommand, Debug)]
pub enum BluetoothCmd {
    /// The adapter, then the paired devices and those a scan found
    #[command(alias = "list")]
    Ls,
    /// Look for devices for a while, then list them
    Scan {
        #[arg(long, default_value_t = 10)]
        seconds: u64,
    },
    /// Pair, trust and connect a device; a passkey or PIN is asked here
    Pair {
        address: String,
    },
    Connect {
        address: String,
    },
    Disconnect {
        address: String,
    },
    /// Unpair a device and forget it
    Remove {
        address: String,
    },
    /// Turn the adapter on or off
    Power {
        #[arg(value_parser = ["on", "off"])]
        state: String,
    },
    /// Stream the state, pairing questions and each command's outcome: what the launcher's Bluetooth pages run
    Watch {
        /// One JSON object per line on stdout, commands on stdin
        #[arg(long)]
        json: bool,
    },
}

fn table(headers: &[&str]) -> Table {
    let mut t = Table::new();
    t.load_style(UTF8_FULL_CONDENSED);
    t.set_content_arrangement(ContentArrangement::Dynamic);
    t.set_header(headers.iter().map(|h| Cell::new(h).add_attribute(Attribute::Bold)));
    t
}

fn s(v: &Value, k: &str) -> String {
    match &v[k] {
        Value::Null => String::new(),
        Value::String(s) => s.clone(),
        other => other.to_string(),
    }
}

/// A JSON list of strings, joined.
fn joined(v: &Value, sep: &str) -> String {
    v.as_array().map(|a| a.iter().filter_map(|v| v.as_str()).collect::<Vec<_>>().join(sep)).unwrap_or_default()
}

/// A module's or a source's Missing column: the Universe it needs, else its missing binaries.
fn missing(m: &Value) -> String {
    m["incompatible"].as_str().filter(|i| !i.is_empty()).map(String::from).unwrap_or_else(|| joined(&m["missing"], ","))
}

/// `1.6.0 (eden) · title 01007ef00011e000`: the installed version, where it was read, then what an update check goes by.
fn version_line(v: &Value) -> String {
    let mut parts = vec![match (s(v, "installed"), s(v, "from")) {
        (installed, _) if installed.is_empty() => "unknown".to_string(),
        (installed, from) => format!("{installed} ({from})"),
    }];
    parts.extend([("title", "title_id"), ("build", "build")].into_iter().filter(|(_, k)| !s(v, k).is_empty()).map(|(label, k)| format!("{label} {}", s(v, k))));
    if v["final"].as_bool() == Some(true) || s(v, "channel") == "final" {
        parts.push("final".into());
    }
    parts.join(" · ")
}

fn update_row(g: &Value) -> Value {
    let mut row = serde_json::json!({"id": g["id"], "title": g["title"]});
    if let (Some(row), Some(v)) = (row.as_object_mut(), g["version"].as_object()) {
        row.extend(v.clone());
    }
    row
}

/// A Switch title version as the update it counts: the count sits above 16 bits.
fn switch_update(n: &str) -> Option<String> {
    let n: u64 = n.parse().ok()?;
    Some(match n {
        0 => "base game".into(),
        n if n % 65536 == 0 => format!("update {}", n / 65536),
        n => format!("v{n}"),
    })
}

fn update_table<'a>(games: impl IntoIterator<Item = &'a Value>) -> Table {
    let mut t = table(&["Id", "Title", "Version", "Latest", "Status", "How"]);
    for g in games {
        let v = &g["version"];
        let by_switch = s(v, "channel") == "switch" && s(v, "store").is_empty();
        let mut version = s(v, "installed");
        if by_switch {
            let (number, assumed) = if s(v, "build").is_empty() { (s(v, "seen"), ", assumed") } else { (s(v, "build"), "") };
            if let Some(update) = switch_update(&number) {
                version = if version.is_empty() { format!("{update}{assumed}") } else { format!("{version} ({update}{assumed})") };
            }
        }
        let mut latest = match s(v, "latest") {
            l if l.is_empty() => String::new(),
            l if by_switch => switch_update(&l).unwrap_or(l),
            l if s(v, "channel") == "pc" && s(v, "store").is_empty() => format!("build {l}"),
            l => l,
        };
        if !latest.is_empty() && !s(v, "latest_date").is_empty() {
            latest = format!("{latest} ({})", s(v, "latest_date"));
        }
        let mut status = match s(v, "status").as_str() {
            "untracked" => "not tracked".to_string(),
            other => other.to_string(),
        };
        let reason = s(v, "reason").replace('-', " ");
        if !reason.is_empty() {
            status = format!("{status} ({reason})");
        } else if s(v, "status") == "final" && v["newer"].as_u64().unwrap_or(0) > 0 {
            status = format!("final ({} newer)", v["newer"]);
        }
        let how = match s(v, "how").as_str() {
            "apply" => s(v, "store"),
            "manual" if s(v, "status") == "update" => "by hand".into(),
            _ => String::new(),
        };
        let dash = |x: String| Cell::new(if x.is_empty() { "-".to_string() } else { x });
        let title = if g["hidden"].as_bool() == Some(true) { Cell::new(s(g, "title")).add_attribute(Attribute::Dim) } else { Cell::new(s(g, "title")) };
        t.add_row(vec![Cell::new(s(g, "id")), title, dash(version), dash(latest), dash(status), Cell::new(how)]);
    }
    t
}

fn hours(v: &Value) -> String {
    let h = v["stats"]["hours"].as_f64().unwrap_or(0.0);
    if h == 0.0 {
        String::new()
    } else {
        format!("{h:.1}")
    }
}

fn local(ts: &str) -> Option<chrono::DateTime<chrono::Local>> {
    let ts = ts.trim();
    if let Ok(t) = chrono::DateTime::parse_from_rfc3339(ts) {
        return Some(t.with_timezone(&chrono::Local));
    }
    let d = chrono::NaiveDate::parse_from_str(ts, "%Y-%m-%d").ok()?;
    d.and_hms_opt(0, 0, 0)?.and_local_timezone(chrono::Local).single()
}

fn day(ts: &str, loc: &Locale) -> String {
    local(ts).map(|t| loc.date(&t)).unwrap_or_else(|| ts.get(0..10).unwrap_or("").to_string())
}

/// The row's `end`, the exit code behind a crash.
fn fmt_end(r: &Value) -> String {
    match s(r, "end").as_str() {
        "crashed" if r["exit"].as_i64() == Some(0) => "crashed".into(),
        "crashed" => format!("crashed ({})", r["exit"].as_i64().unwrap_or(-1)),
        other => other.to_string(),
    }
}

fn when(ts: &str, loc: &Locale) -> String {
    local(ts).map(|t| loc.datetime(&t)).unwrap_or_else(|| ts.to_string())
}

/// A list as the text arms read it: `Value` rows, whatever the core's type.
fn rows(v: &impl serde::Serialize) -> Vec<Value> {
    serde_json::to_value(v).ok().and_then(|v| v.as_array().cloned()).unwrap_or_default()
}

fn print_sources(list: &[Value], json: bool) -> anyhow::Result<()> {
    if json {
        return print_json(&list);
    }
    let mut t = table(&["Id", "Name", "Version", "Enabled", "Available", "Missing", "Library (cached)", "Games dir"]);
    for m in list {
        t.add_row(vec![
            s(m, "id"),
            s(m, "name"),
            s(m, "version"),
            flag(&m["enabled"]),
            flag(&m["available"]),
            missing(m),
            m["library_cached"].to_string(),
            s(m, "games_dir"),
        ]);
    }
    println!("{t}");
    Ok(())
}

fn steam_change(c: crate::steam_shortcut::Change) -> &'static str {
    use crate::steam_shortcut::Change;
    match c {
        Change::Added => "added to the library",
        Change::Updated => "updated",
        Change::Current => "already in the library",
        Change::Removed => "removed from the library",
        Change::Absent => "not in the library",
    }
}

fn steam_shortcut(remove: bool, restart: bool, json: bool) -> anyhow::Result<()> {
    let out = crate::steam_shortcut::sync(remove, restart);
    if !json {
        for u in &out.users {
            println!("Steam user {}: {}", u.user, steam_change(u.change));
        }
        for note in &out.notes {
            println!("{note}");
        }
    }
    let message = if json { out.notes.join("; ") } else { String::new() };
    outcome(json, out.ok, message, &out)
}

fn print_json(v: &impl serde::Serialize) -> anyhow::Result<()> {
    println!("{}", serde_json::to_string_pretty(v)?);
    Ok(())
}

fn ask(prompt: &str) -> String {
    use std::io::Write;
    print!("{prompt} ");
    let _ = anstream::stdout().flush();
    let mut s = String::new();
    let _ = std::io::stdin().read_line(&mut s);
    s.trim().to_string()
}

fn confirm(prompt: &str) -> bool {
    ask(&format!("{prompt} [y/N]")).to_lowercase().starts_with('y')
}

fn progress_printer(json: bool) -> impl FnMut(u64, u64, &str) {
    move |done, total, message| {
        if !json {
            let pct = if total > 0 { format!("{:3.0}%", done as f64 * 100.0 / total as f64) } else { "    ".into() };
            eprintln!("  {pct} {message}");
        }
    }
}

/// The art of games just brought in, the network asked once they are all there.
async fn fetch_art(core: &Core, json: bool, ids: &[String]) {
    if ids.is_empty() {
        return;
    }
    let mut p = progress_printer(json);
    if let Err(e) = core.media_refresh_many(ids, false, Some(&mut p)).await {
        eprintln!("media: {e}");
    }
}

/// How a command ends short of done; `failed` turns each into its exit status.
#[derive(Debug, thiserror::Error)]
enum Stop {
    /// The command line cannot run as given: exit 2.
    #[error("usage: {0}")]
    Usage(String),
    /// Part of what was asked failed and the output already says what: exit 1.
    #[error("part of it failed")]
    Reported,
}

/// A failed command's end: `universe: <kind>: <message>` on stderr, under --json its result object on stdout too; the exit status.
pub fn failed(json: bool, e: &anyhow::Error) -> i32 {
    let (kind, message, status) = match (e.downcast_ref::<Stop>(), e.chain().find_map(|c| c.downcast_ref::<crate::Error>())) {
        (Some(Stop::Reported), _) => return 1,
        (Some(Stop::Usage(m)), _) => ("usage", m.clone(), 2),
        (_, Some(err)) => (err.kind(), err.message().to_string(), 1),
        _ => ("failed", format!("{e:#}"), 1),
    };
    eprintln!("universe: {e:#}");
    if json {
        let _ = print_json(&serde_json::json!({"ok": false, "error": kind, "message": message, "result": null}));
    }
    status
}

/// Whether a failure prints its object on stdout under --json: never into a watch's stream, whose lines are its own events.
pub fn prints_failures(cli: &Cli) -> bool {
    let watch = matches!(
        &cli.cmd,
        Some(
            Cmd::Controller { action: ControllerCmd::Watch { .. } }
                | Cmd::Network { action: Some(NetworkCmd::Watch { .. }) }
                | Cmd::Bluetooth { action: Some(BluetoothCmd::Watch { .. }) }
                | Cmd::Lock { action: LockCmd::Watch { .. } }
        )
    );
    cli.json && !watch
}

/// A command that changed something: its line, or under --json the one object every such command prints (docs/api.md, CLI).
fn done(json: bool, message: impl std::fmt::Display, result: impl serde::Serialize) -> anyhow::Result<()> {
    outcome(json, true, message, result)
}

/// `ok` false: part of what was asked failed, as `result` tells; the command exits 1 once printed.
fn outcome(json: bool, ok: bool, message: impl std::fmt::Display, result: impl serde::Serialize) -> anyhow::Result<()> {
    let message = message.to_string();
    if json {
        print_json(&serde_json::json!({"ok": ok, "error": if ok { None } else { Some("partial") }, "message": message, "result": result}))?;
    } else if !message.is_empty() {
        println!("{message}");
    }
    if ok {
        Ok(())
    } else {
        Err(Stop::Reported.into())
    }
}

/// Whether to go ahead with what `question` asks: --yes says yes and a terminal is asked; without one, or under --json, it is usage.
fn confirmed(json: bool, yes: bool, question: &str) -> anyhow::Result<bool> {
    if yes {
        return Ok(true);
    }
    if json {
        return Err(Stop::Usage(format!("--json asks nothing, and this asks \"{question}\": pass --yes to go ahead")).into());
    }
    if !std::io::IsTerminal::is_terminal(&std::io::stdin()) {
        return Err(Stop::Usage(format!("no terminal to ask \"{question}\" on: pass --yes to go ahead")).into());
    }
    Ok(confirm(question))
}

fn declined() -> anyhow::Result<()> {
    println!("{}", "nothing done".dimmed());
    Ok(())
}

fn print_doctor(list: &[crate::doctor::Check], json: bool) -> anyhow::Result<()> {
    if json {
        print_json(&list)?;
        return if list.iter().all(|c| c.ok) { Ok(()) } else { Err(Stop::Reported.into()) };
    }
    let width = list.iter().map(|c| c.label.chars().count()).max().unwrap_or(0);
    for c in list {
        if c.ok {
            println!("{} {:<width$}  {}  {}", "✓".green(), c.label, format!("{:<10}", c.module).dimmed(), c.detail);
        } else {
            println!("{} {}  {}", "✗".red(), format!("{:<width$}", c.label).bold(), format!("{:<10}  {}", c.module, c.check).dimmed());
            println!("    {}", c.detail);
            if !c.fix.is_empty() {
                println!("    {} {}", "fix:".yellow(), c.fix);
            }
        }
    }
    let bad = list.iter().filter(|c| !c.ok).count();
    if bad > 0 {
        println!("{} checks pass, {}", list.len() - bad, format!("{bad} need{} attention", if bad == 1 { "s" } else { "" }).red());
        return Err(Stop::Reported.into());
    }
    println!("{}", format!("all {} checks pass", list.len()).green());
    Ok(())
}

/// One item of a command over several: its line on a terminal; under --json the result object lists them all.
fn item(json: bool, ok: bool, message: &str) {
    if json {
        return;
    }
    if ok {
        println!("{} {message}", "done".green());
    } else {
        println!("{} {message}", "failed".red());
    }
}

// --json, for `pick`, which asks nothing under it.
static JSON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();

pub async fn run(cli: Cli) -> anyhow::Result<()> {
    let json = cli.json;
    let _ = JSON.set(json);
    let cmd = cli.cmd.unwrap_or(Cmd::Ls { all: false, removed: false });
    let loc = Locale::from_env();
    // Shell helpers stay off Core::open: a Tab must not reconcile a session or probe logins.
    match &cmd {
        Cmd::Complete { what } => return complete(what),
        Cmd::Generate { dir, markdown: true } => return generate_markdown(dir),
        Cmd::Generate { dir, markdown: false } => return generate(dir),
        Cmd::LaunchKeys => return launch_keys(json),
        Cmd::RenderNode => {
            println!("{}", crate::gpu::render_node().ok_or_else(|| anyhow::anyhow!("no GPU with a render node"))?);
            return Ok(());
        }
        Cmd::Splash { image, cmd } => std::process::exit(crate::splash::run(image.as_deref(), cmd)),
        Cmd::KeepAwake { reason } => return keep_awake(reason).await,
        Cmd::FillScreen { unit, setting } => return fill_screen(unit, *setting).await,
        Cmd::NestShot { path, overlays } => return nest_shot(path, *overlays),
        Cmd::DesktopShot { path, screen, window, cursor } => {
            if let Some(dir) = path.parent().filter(|d| !d.as_os_str().is_empty()) {
                std::fs::create_dir_all(dir)?;
            }
            crate::desktop::screenshot(desktop_profile(), path, screen, *window, *cursor, || println!("{}", crate::screenshots::GRABBED))
                .await
                .map_err(|e| anyhow::anyhow!("{e}"))?;
            println!("{}", path.display());
            return Ok(());
        }
        Cmd::Osd { icon, label, level } => return crate::desktop::show_osd(desktop_profile(), icon, label, *level).await.map_err(|e| anyhow::anyhow!("{e}")),
        Cmd::Steam { action } => {
            let (remove, restart) = match action {
                SteamCmd::Add { restart } => (false, *restart),
                SteamCmd::Remove { restart } => (true, *restart),
            };
            return steam_shortcut(remove, restart, json);
        }
        Cmd::Network { action } => return network(action.as_ref().unwrap_or(&NetworkCmd::Ls), json).await,
        Cmd::Bluetooth { action } => return bluetooth(action.as_ref().unwrap_or(&BluetoothCmd::Ls), json).await,
        Cmd::Lock { action } => return lock(action, json).await,
        _ => {}
    }
    if matches!(cmd, Cmd::Doctor) && crate::config::Config::load().is_err() {
        let mut checks = Core::on_defaults().doctor().await;
        for c in checks.iter_mut().filter(|c| c.check == "config") {
            c.fix.push_str(". These checks ran on the default settings");
        }
        return print_doctor(&checks, json);
    }
    let core = Core::open().await?;
    match cmd {
        Cmd::SessionEnd { id, session } => {
            let exit = match std::env::var("EXIT_CODE").as_deref() {
                Ok("exited") => std::env::var("EXIT_STATUS").ok().and_then(|s| s.parse().ok()),
                _ => None,
            };
            core.session_end(&id, &session, exit, None).await?;
        }
        Cmd::WithdrawnRefresh => core.extension_refresh(true).await,
        Cmd::RecordingFile { session, path, timeline } => {
            let timeline = timeline
                .map(|p| std::fs::read_to_string(&p).map_err(crate::Error::from).and_then(|s| serde_json::from_str(&s).map_err(Into::into)))
                .transpose()?;
            println!("{}", core.file_recording(&session, &path, timeline.as_ref()).await?)
        }
        Cmd::JournalAdd { session, entry } => core.add_entry(&session, serde_json::from_str(&entry).map_err(crate::Error::from)?).await?,
        Cmd::AchievementUnlocked { id, achievement } => {
            println!("{}", core.achievement_unlocked(&id, serde_json::from_str(&achievement).map_err(crate::Error::from)?).await?)
        }
        Cmd::SessionWindow { wait, restore, left } => {
            // `--restore` is a window recording asking: refused before the wait, so it takes the screen from the start.
            if restore.is_some() {
                crate::desktop::window_recording(core.desktop().await).map_err(|why| crate::Error::Unavailable(why.into()))?;
            }
            let window = match wait {
                Some(secs) => {
                    let c = core.current().await.ok_or_else(|| crate::Error::NotFound("no session running".into()))?;
                    let timeout = std::time::Duration::from_secs(secs);
                    if let Some(window) = left {
                        let left = core.wait_window_left(&c.session_id, &window, timeout, std::time::Duration::from_secs(2)).await?;
                        if json {
                            return print_json(&left);
                        }
                        println!("{left}");
                        return Ok(());
                    }
                    match restore {
                        Some(_) => core.wait_recorded_window(&c.session_id, timeout, std::time::Duration::from_secs(30)).await?,
                        None => core.wait_session_window(&c.session_id, timeout).await?,
                    }
                }
                None => core.session_window().await?,
            };
            if let (Some(w), Some(token)) = (&window, &restore) {
                if let Err(e) = crate::desktop::keep_window_choice(core.desktop().await, token, &w.id).await {
                    tracing::warn!("{}: {e}", token.display());
                }
            }
            if json {
                let mut said = serde_json::to_value(&window)?;
                if let (true, Some(w)) = (restore.is_some(), said.as_object_mut()) {
                    w.insert("asks".into(), (!crate::desktop::moves_recording(core.desktop().await)).into());
                }
                return print_json(&said);
            }
            match window {
                Some(w) => println!("{}", w.title.unwrap_or_default()),
                None => println!("{}", "no window".dimmed()),
            }
        }
        Cmd::ScreenMode { screen } => {
            let mode = core.screen_mode(&screen).await;
            if json {
                return print_json(&mode);
            }
            println!("{} {}×{} @ {} Hz", s(&mode, "screen"), mode["width"], mode["height"], mode["refresh"]);
        }
        Cmd::Ls { all, removed } => {
            let list = if removed { core.removed().await } else { core.list().await };
            if json {
                return print_json(&list);
            }
            if removed && list.is_empty() {
                println!("{}", "no removed game to restore".dimmed());
                return Ok(());
            }
            let all = all || removed;
            let mut t = table(&["Title", "Runner", "Source", "Hours", if removed { "Removed" } else { "Last played" }]);
            for i in 1..=4 {
                t.column_mut(i).unwrap().set_constraint(ColumnConstraint::ContentWidth);
            }
            for g in list {
                if !all && g["hidden"].as_bool() == Some(true) {
                    continue;
                }
                let title = if g["favorite"].as_bool() == Some(true) { format!("★ {}", s(&g, "title")) } else { s(&g, "title") };
                let title = if g["hidden"].as_bool() == Some(true) { Cell::new(title).add_attribute(Attribute::Dim) } else { Cell::new(title) };
                t.add_row(vec![
                    title,
                    Cell::new(s(&g["effective"], "runner")),
                    Cell::new(s(&g["source"], "kind")),
                    Cell::new(hours(&g)),
                    Cell::new(day(&if removed { s(&g, "removed_at") } else { s(&g["stats"], "last_played") }, &loc)),
                ]);
            }
            println!("{t}");
        }
        Cmd::Play { name, screen, no_wait } => {
            let id = pick(&core, &name).await?;
            // The game is bound to this process's scope: it goes down with us, cleanly on Ctrl-C.
            if !no_wait {
                core.adopt_scope().await?;
            }
            use tokio::signal::unix::{signal, SignalKind};
            let (mut int, mut term) = (signal(SignalKind::interrupt())?, signal(SignalKind::terminate())?);
            // SAFETY: tcgetpgrp and getpgrp only read; ignoring SIGTTOU lets this process take the terminal back from a hook.
            if unsafe { libc::tcgetpgrp(0) == libc::getpgrp() && libc::signal(libc::SIGTTOU, libc::SIG_IGN) != libc::SIG_ERR } {
                crate::modules::LEND_TERMINAL.store(true, std::sync::atomic::Ordering::Relaxed);
            }
            let launch = core.launch(&id, &screen, "");
            tokio::pin!(launch);
            let mut stopping = false;
            let sid = loop {
                tokio::select! {
                    sid = &mut launch => break sid?,
                    _ = int.recv() => {}
                    _ = term.recv() => {}
                }
                if stopping {
                    std::process::exit(130);
                }
                stopping = true;
                if !json {
                    eprintln!("calling off {id}…");
                }
                core.cancel_launch();
            };
            if stopping {
                // Past its preparation when the signal came: made, then stopped at once.
                match core.stop(&sid).await {
                    Ok(()) | Err(crate::Error::NotFound(_)) => {}
                    Err(e) => eprintln!("universe: {e}"),
                }
                if no_wait {
                    std::process::exit(130);
                }
            } else {
                done(json, format!("launched {id} · session {sid}"), serde_json::json!({"session": sid, "id": id}))?;
            }
            if no_wait {
                core.extension_refresh_apart(&sid).await;
                say_withdrawn(&core, json);
                return Ok(());
            }
            let unit = format!("{}.service", launcher::unit_name(&id, &sid));
            let refresh = core.extension_refresh(true);
            tokio::pin!(refresh);
            let mut refreshed = false;
            while core.host.units.is_active(&unit).await {
                let signalled = tokio::select! {
                    () = &mut refresh, if !refreshed => {
                        refreshed = true;
                        say_withdrawn(&core, json);
                        false
                    }
                    _ = tokio::time::sleep(std::time::Duration::from_secs(1)) => false,
                    _ = int.recv() => true,
                    _ = term.recv() => true,
                };
                if signalled && stopping {
                    // A second signal: the scope takes the game down with us, ExecStopPost still closes the session.
                    std::process::exit(130);
                }
                if signalled {
                    stopping = true;
                    if !json {
                        eprintln!("stopping {id}…");
                    }
                    match core.stop("").await {
                        Ok(()) | Err(crate::Error::NotFound(_)) => {}
                        Err(e) => eprintln!("universe: {e}"),
                    }
                }
            }
            for _ in 0..30 {
                if let Some(s) = core.closed_row(&id, &sid).await {
                    if !json {
                        let end = match sessions::end_of(&s) {
                            "crashed" if s.exit == 0 => "crashed".red().to_string(),
                            "crashed" => format!("crashed ({})", s.exit).red().to_string(),
                            other => other.yellow().to_string(),
                        };
                        println!("{end} after {}", fmt_duration(s.duration_s));
                    }
                    return Ok(());
                }
                tokio::time::sleep(std::time::Duration::from_secs(1)).await;
            }
            anyhow::bail!("session {sid} ended but was not closed; see `universe logs {id} {sid}` or `journalctl --user -u {unit}`");
        }
        Cmd::Ask { name, history: true, .. } => {
            let turns = core.ask_history(&core.resolve_one(&name).await?).await?;
            if json {
                println!("{}", serde_json::to_string_pretty(&turns)?);
            } else {
                let blocks: Vec<String> = turns.iter().map(|t| format!("> {}\n\n{}\n", t.question, t.answer)).collect();
                print!("{}", blocks.join("\n"));
            }
        }
        Cmd::Ask { name, question, picture, no_picture, dry_run, history: false } => {
            let picture = match picture {
                Some(path) => Some(path.canonicalize().map_err(|e| anyhow::anyhow!("{}: {e}", path.display()))?.to_string_lossy().into_owned()),
                None => no_picture.then(String::new),
            };
            let id = core.resolve_one(&name).await?;
            put_question(&core, &id, crate::ask::Ask { question: question.unwrap_or_default(), picture, dry_run, number: 0 }, json).await?;
        }
        Cmd::Stop => {
            core.stop("").await?;
            done(json, "stopped", Value::Null)?;
        }
        Cmd::Status => {
            let cur = core.current().await;
            let pending = core.pending_journals().await;
            let mut recent = rows(&core.sessions("").await?);
            recent.truncate(10);
            if json {
                return print_json(&serde_json::json!({"current": cur, "recent": recent, "pending_journals": pending}));
            }
            match cur {
                None => println!("{}", "no session running".dimmed()),
                Some(c) => println!("{} {} · session {} · {} · since {}", "running".green(), c.title, c.session_id, c.unit, when(&c.started_at, &loc)),
            }
            for p in pending {
                println!("{} writing {}… (session {})", "journal:".yellow(), s(&p, "title"), s(&p, "session"));
            }
            let mut t = table(&["Session", "Game", "Duration", "End", "Source", "Recording"]);
            for r in recent {
                t.add_row(vec![
                    s(&r, "session"),
                    s(&r, "title"),
                    fmt_duration(r["duration_s"].as_u64().unwrap_or(0)),
                    fmt_end(&r),
                    s(&r, "source"),
                    if r["recording"].is_null() { String::new() } else { "✓".into() },
                ]);
            }
            println!("{t}");
        }
        Cmd::Info { name } => {
            let id = pick(&core, &name).await?;
            let g = core.get(&id).await?.to_json();
            if json {
                return print_json(&g);
            }
            println!("{}  {}", s(&g, "title").bold(), s(&g, "id").dimmed());
            println!("  source     {} {}  build {}", s(&g["source"], "kind"), s(&g["source"], "id"), s(&g["source"], "build_id"));
            println!(
                "  runner     {} ({}) · {}",
                s(&g["effective"], "runner"),
                s(&g["effective"], "runner_name"),
                if s(&g["effective"], "runner_path").is_empty() { "not found".to_string() } else { s(&g["effective"], "runner_path") }
            );
            println!("  platform   {}", s(&g, "platform"));
            println!("  version    {}", version_line(&g["version"]));
            println!("  exe        {}", s(&g["launch"], "exe"));
            if s(&g["effective"], "runner_kind") == "emulator" {
                println!("  options    {}", g["effective"]["options"]);
            } else {
                println!("  prefix     {}", s(&g["launch"], "prefix"));
                println!("  proton     {} ({})", s(&g["effective"], "proton"), s(&g["effective"], "proton_path"));
            }
            println!(
                "  esync/fsync/ntsync/mangohud  {}/{}/{}/{}",
                g["effective"]["esync"], g["effective"]["fsync"], g["effective"]["ntsync"], g["effective"]["mangohud"]
            );
            let on: Vec<&str> = ["wayland", "hdr", "dlss_upgrade", "fsr4_upgrade", "xess_upgrade", "optiscaler"]
                .into_iter()
                .filter(|k| g["effective"][k].as_bool() == Some(true))
                .collect();
            println!(
                "  switches   {}{}",
                if on.is_empty() { "no switches on".to_string() } else { on.join(" ") },
                if s(&g["launch"], "wrapper").is_empty() { String::new() } else { format!(" · wrapper {}", s(&g["launch"], "wrapper")) }
            );
            println!("  gamescope  {} {}", g["effective"]["gamescope"], s(&g["effective"], "gamescope_args"));
            println!("  fps limit  {}", s(&g["effective"], "fps_limit"));
            println!("  env        {}", g["effective"]["env"]);
            println!("  hours      {}  plays {}  last {}", hours(&g), g["stats"]["play_count"], when(&s(&g["stats"], "last_played"), &loc));
            println!("  media      {}", g["media"]);
            println!("  modules    {}", g["effective"]["modules"]);
            println!("  journal    {} entries · recordings {}", g["journal_count"], g["recording_count"]);
        }
        Cmd::Search { query, source } => {
            let source = enabled_source(&core, source).await?;
            let list = core.source_search(&source, &query).await?;
            if json {
                return print_json(&list);
            }
            let mut t = table(&["Id", "Title", "Owned", "Installed"]);
            for g in list {
                t.add_row(vec![s(&g, "id"), s(&g, "title"), flag(&g["owned"]), flag(&g["installed"])]);
            }
            println!("{t}");
        }
        Cmd::Install { id, source } => {
            let source = enabled_source(&core, source).await?;
            if !json {
                println!("installing {id} from {source}");
            }
            let mut p = progress_printer(json);
            let game = core.source_install(&source, &id, Some(&mut p)).await?;
            if !game.is_empty() {
                fetch_art(&core, json, std::slice::from_ref(&game)).await;
            }
            done(json, format!("installed {id} from {source}"), serde_json::json!({"source": source, "store_id": id, "id": game}))?;
        }
        Cmd::Update { name: Some(n), mark_current: Some(build), .. } => {
            let id = pick(&core, &n).await?;
            let seen = core.mark_current(&id, &build).await?;
            done(json, format!("{id} is current at build {seen}"), serde_json::json!({"id": id, "build": seen}))?;
        }
        Cmd::Update { name: Some(n), .. } => {
            let id = pick(&core, &n).await?;
            core.check_versions(&id).await?;
            let g = core.get(&id).await?.to_json();
            let v = &g["version"];
            if s(v, "how") == "apply" {
                let mut p = progress_printer(json);
                core.source_update(&s(v, "store"), &s(v, "store_id"), Some(&mut p)).await?;
                return done(json, format!("updated {id}"), serde_json::json!({"updated": [id], "failed": [], "by_hand": []}));
            }
            if json {
                return print_json(&update_row(&g));
            }
            println!("{}", update_table([&g]));
            if s(v, "how") == "manual" && s(v, "status") == "update" {
                if v["markable"] == true {
                    anyhow::bail!("update it by hand, then: universe update {id} --mark-current");
                }
                anyhow::bail!("update it by hand");
            }
        }
        Cmd::Update { name: None, all, yes, .. } => {
            core.check_versions("").await?;
            let mut games = core.list().await;
            games.sort_by_cached_key(|g| s(g, "title").to_lowercase());
            let pending = |g: &Value| g["hidden"] != true && g["version"]["status"] == "update";
            let shown: Vec<&Value> = games.iter().filter(|g| all || pending(g)).collect();
            if json && (all || !yes) {
                return print_json(&shown.iter().map(|g| update_row(g)).collect::<Vec<_>>());
            }
            if !json && shown.is_empty() {
                println!("everything is current");
                return Ok(());
            }
            if !json {
                println!("{}", update_table(shown.iter().copied()));
            }
            if all {
                return Ok(());
            }
            let apply: Vec<&&Value> = shown.iter().filter(|g| g["version"]["how"] == "apply" && g["version"]["status"] == "update").collect();
            let asked = format!("update {} through {}?", apply.len(), if apply.len() == 1 { "its store" } else { "their stores" });
            if !apply.is_empty() && !confirmed(json, yes, &asked)? {
                return declined();
            }
            let (mut updated, mut failures) = (Vec::new(), Vec::new());
            let mut p = progress_printer(json);
            for g in apply {
                let v = &g["version"];
                match core.source_update(&s(v, "store"), &s(v, "store_id"), Some(&mut p)).await {
                    Ok(_) => {
                        item(json, true, &s(g, "title"));
                        updated.push(s(g, "id"));
                    }
                    Err(e) => {
                        item(json, false, &format!("{}: {e}", s(g, "title")));
                        failures.push(serde_json::json!({"id": s(g, "id"), "error": e.kind(), "message": e.message()}));
                    }
                }
            }
            let by_hand: Vec<&Value> = shown.iter().filter(|g| g["version"]["how"] == "manual").copied().collect();
            let hand = if by_hand.iter().any(|g| g["version"]["markable"] == true) {
                "update the others by hand, then: universe update <game> --mark-current"
            } else if !by_hand.is_empty() {
                "update the others by hand"
            } else {
                ""
            };
            let message = match (failures.len(), updated.len()) {
                (0, _) if !json => hand.to_string(),
                (0, n) => format!("{n} updated"),
                (f, n) => format!("{f} of {} updates failed{}", f + n, if hand.is_empty() { String::new() } else { format!("; {hand}") }),
            };
            let by_hand: Vec<String> = by_hand.iter().map(|g| s(g, "id")).collect();
            outcome(json, failures.is_empty(), message, serde_json::json!({"updated": updated, "failed": failures, "by_hand": by_hand}))?;
        }
        Cmd::Rm { name, yes, purge } => {
            let id = pick(&core, &name).await?;
            if !confirmed(json, yes, &format!("remove {id}{}?", if purge { " and trash its prefix" } else { "" }))? {
                return declined();
            }
            core.remove(&id, purge).await?;
            done(json, format!("removed {id}"), serde_json::json!({"id": id, "purged": purge}))?;
        }
        Cmd::Restore { name } => {
            let id = pick(&core, &name).await?;
            let kept = core.restore(&id).await?;
            for k in &kept {
                eprintln!("{} stays archived: a file of that name is back in place", k.display());
            }
            done(json, format!("restored {id}"), serde_json::json!({"id": id, "kept_archived": kept}))?;
        }
        Cmd::Uninstall { name, yes, source: Some(source) } => {
            if !confirmed(json, yes, &format!("trash {source}'s install or stopped download of {name}?"))? {
                return declined();
            }
            let trashed = core.source_trash(&source, &name).await?;
            done(json, format!("trashed {trashed}"), serde_json::json!({"source": source, "store_id": name, "trashed": trashed}))?;
        }
        Cmd::Uninstall { name, yes, source: None } => {
            let id = pick(&core, &name).await?;
            if !confirmed(json, yes, &format!("uninstall {id} and remove its files?"))? {
                return declined();
            }
            core.uninstall(&id).await?;
            done(json, format!("uninstalled {id}"), serde_json::json!({"id": id}))?;
        }
        Cmd::Data { name, action } => {
            let id = pick(&core, &name).await?;
            match action {
                None => {
                    let data = core.game_data(&id).await?;
                    if json {
                        return print_json(&data);
                    }
                    print_data(&data);
                }
                Some(DataCmd::MovePrefix { yes }) => {
                    let (game, config) = (core.get(&id).await?.game, core.config.read().await.clone());
                    let from = launcher::prefix_of(&game, &config);
                    let keeps = keeps_old_path(crate::data::prefix_owner(&from, &game, &config), &from.to_string_lossy());
                    let asked = format!("move {id}'s prefix into prefixes_root?{}", keeps.as_ref().map(|k| format!(" {k}")).unwrap_or_default());
                    if !confirmed(json, yes, &asked)? {
                        return declined();
                    }
                    let moved = core.move_prefix(&id).await?;
                    done(json, format!("moved {} → {}", s(&moved, "from"), s(&moved, "to")), &moved)?;
                    if !json {
                        if let Some(keeps) = &keeps {
                            println!("{}", keeps.yellow());
                        }
                        if !moved["left"].is_null() {
                            println!("{}", format!("{} could not go to the trash: it is still there", s(&moved, "left")).yellow());
                        }
                    }
                }
                Some(DataCmd::ResetPrefix { yes }) => {
                    if !confirmed(json, yes, &format!("back {id}'s saves up and trash its prefix?"))? {
                        return declined();
                    }
                    let reset = core.reset_prefix(&id).await?;
                    done(json, format!("trashed {}", s(&reset, "trashed")), &reset)?;
                }
                Some(tool) => {
                    let (tool, args) = match tool {
                        DataCmd::Winecfg => ("winecfg", vec![]),
                        DataCmd::Winetricks { verbs } => ("winetricks", verbs),
                        DataCmd::Run { exe, args } => ("run", std::iter::once(exe.to_string_lossy().into_owned()).chain(args).collect()),
                        _ => ("kill", vec![]),
                    };
                    let said = |done: Value| match done["stopped"].as_u64() {
                        Some(0) => format!("nothing was running in {id}'s prefix"),
                        Some(_) => format!("{id}'s prefix stopped"),
                        None => format!("{tool} started as {}", s(&done, "unit")),
                    };
                    let ran = core.prefix_tool(&id, tool, &args).await?;
                    done(json, said(ran.clone()), ran)?;
                }
            }
        }
        Cmd::Storage { action } => match action {
            None => {
                let storage = core.storage().await?;
                if json {
                    return print_json(&storage);
                }
                print_storage(&storage);
            }
            Some(StorageCmd::Trash { path, yes }) => {
                if !confirmed(json, yes, &format!("trash {path}?"))? {
                    return declined();
                }
                core.trash_leftover(&path).await?;
                done(json, format!("trashed {path}"), serde_json::json!({"path": path}))?;
            }
        },
        Cmd::Saves { action } => match action {
            SavesCmd::List { name } => {
                let id = pick(&core, &name).await?;
                let data = core.game_data(&id).await?;
                if json {
                    return print_json(&data["saves"]);
                }
                print_saves(&data["saves"], &loc);
            }
            SavesCmd::Backup { name, auto } => {
                let id = pick(&core, &name).await?;
                let backup = if auto { core.saves_backup_after_session(&id).await } else { core.saves_backup(&id).await };
                match backup {
                    Ok(backed) => done(json, format!("{id}: {}", backup_text(&backed)), &backed)?,
                    Err(e @ (crate::Error::NotFound(_) | crate::Error::Unavailable(_))) if auto => tracing::info!("{id}: no backup: {e}"),
                    Err(e) => return Err(e.into()),
                }
            }
            SavesCmd::Restore { name, backup, yes } => {
                let id = pick(&core, &name).await?;
                let which = backup.clone().unwrap_or_default();
                let what = if which.is_empty() { "the latest backup".to_string() } else { which.clone() };
                if !confirmed(json, yes, &format!("put {id}'s saves back from {what}? the saves there now are replaced"))? {
                    return declined();
                }
                let restored = core.saves_restore(&id, &which).await?;
                done(json, format!("{id}: {} restored ({})", files_text(restored.files.len()), human_size(restored.bytes)), &restored)?;
            }
            SavesCmd::Export { name, to } => {
                let id = pick(&core, &name).await?;
                let zip = core.saves_export(&id, &to).await?;
                done(json, zip.display(), serde_json::json!({"id": id, "zip": zip}))?;
            }
            SavesCmd::Cloud { name, download, upload, keep_local, keep_cloud, yes } => {
                let id = pick(&core, &name).await?;
                let action = [(download, "download"), (upload, "upload"), (keep_local, "keep-local"), (keep_cloud, "keep-cloud")]
                    .into_iter()
                    .find_map(|(on, action)| on.then_some(action))
                    .unwrap_or("status");
                let replaced = match action {
                    "keep-local" => Some("the cloud's saves are replaced by the ones on this device"),
                    "keep-cloud" => Some("the saves on this device are backed up, then replaced by the cloud's"),
                    _ => None,
                };
                if let Some(what) = replaced {
                    if !confirmed(json, yes, &format!("{id}: {what}?"))? {
                        return declined();
                    }
                }
                let cloud = core.saves_cloud(&id, action).await?;
                if action == "status" && json {
                    return print_json(&cloud);
                }
                done(json, format!("{id}: {}", cloud_text(&cloud)), &cloud)?;
            }
        },
        Cmd::Add { file, runner, title, platform, media } => {
            let payload = serde_json::json!({"title": title, "runner": runner, "exe": file.to_string_lossy(), "platform": platform});
            let id = core.add_game(&payload).await?;
            let g = core.get(&id).await?;
            let art = match media {
                true => core.media_refresh(&id, false, Some(&mut progress_printer(json))).await.err(),
                false => None,
            };
            let mut message = format!("added {id} · {} · {}", g.effective.runner_name, g.effective.platform);
            if let Some(e) = &art {
                message.push_str(&format!("; its artwork failed: {e}"));
            }
            let added = outcome(json, art.is_none(), message, core.get(&id).await?.to_json());
            if !json && g.effective.runner_path.is_empty() && g.effective.runner_kind != "linux" {
                let offer = crate::components::cached(&crate::config::Config::load().unwrap_or_default())
                    .components
                    .get(&g.effective.runner)
                    .and_then(|e| e.latest())
                    .map(|b| format!("`universe component install {}` ({}), or ", g.effective.runner, b.version))
                    .unwrap_or_default();
                println!(
                    "{}",
                    format!("{} was not found: {offer}install it, or `universe runner set {} exe=…`", g.effective.runner_name, g.effective.runner).yellow()
                );
            }
            added?;
        }
        Cmd::Runner { action } => return runner(core, action, json).await,
        Cmd::Component { action } => return component(core, action, json).await,
        Cmd::Listen { name, input, inputs: false } => return listen(core, name, input.unwrap_or_default(), json).await,
        Cmd::Listen { inputs: true, .. } => {
            let list = core.listen_inputs().await?;
            if json {
                return print_json(&list);
            }
            let mut t = table(&["Id", "Name", ""]);
            for i in list {
                t.add_row(vec![i.id, i.label, if i.current { "current".into() } else { String::new() }]);
            }
            println!("{t}");
        }
        Cmd::Extension { action } => return extension(core, action, json).await,
        Cmd::Set { name, pairs } => {
            let id = pick(&core, &name).await?;
            let mut set = serde_json::Map::new();
            for p in pairs {
                let (k, v) = p.split_once('=').ok_or_else(|| Stop::Usage(format!("expected key=value, got {p}")))?;
                let k = match k {
                    "hide_cursor" => "desktop.hide_cursor".into(),
                    _ if crate::launch_keys::find(k.split('.').next().unwrap_or(k)).is_some() => format!("launch.{k}"),
                    _ => k.to_string(),
                };
                core.set(&id, &k, v).await?;
                set.insert(k, v.into());
            }
            let lines: Vec<String> = set.iter().map(|(k, v)| format!("{id}: {k} = {}", v.as_str().unwrap_or_default())).collect();
            done(json, lines.join("\n"), serde_json::json!({"id": id, "set": set}))?;
        }
        Cmd::Sessions { name } => {
            let id = pick(&core, &name).await?;
            let list = core.sessions(&id).await?;
            if json {
                return print_json(&list);
            }
            let mut t = table(&["Session", "Started", "Duration", "End", "Source", "Journal", "Recording"]);
            for r in rows(&list) {
                t.add_row(vec![
                    s(&r, "session"),
                    when(&s(&r, "started_at"), &loc),
                    fmt_duration(r["duration_s"].as_u64().unwrap_or(0)),
                    fmt_end(&r),
                    s(&r, "source"),
                    s(&r["journal"], "state"),
                    s(&r["recording"], "path"),
                ]);
            }
            println!("{t}");
        }
        Cmd::Stats { week: _, month, year, all, at, name } => {
            let period = [(month, "month"), (year, "year"), (all, "all")].into_iter().find(|(on, _)| *on).map_or("week", |(_, p)| p);
            let id = match &name {
                Some(n) => pick(&core, n).await?,
                None => String::new(),
            };
            let recap = core.stats(period, at.as_deref().unwrap_or_default(), &id).await?;
            if json {
                return print_json(&recap);
            }
            print_recap(&recap, !id.is_empty(), &loc);
        }
        Cmd::Logs { name, session, lines, follow } => {
            let id = pick(&core, &name).await?;
            let session = session.unwrap_or_default();
            let log = core.session_log(&id, &session, lines).await?;
            if json {
                return print_json(&log);
            }
            for l in &log {
                let clock = local(&l.time).map(|t| t.format("%H:%M:%S").to_string()).unwrap_or_default();
                let source = format!("{}:", l.source);
                let source = if l.priority <= 3 { source.red().to_string() } else { source.cyan().to_string() };
                println!("{} {source} {}", clock.dimmed(), l.message);
            }
            if follow {
                let Some(c) = core.current().await.filter(|c| c.id == id && (session.is_empty() || c.session_id == session)) else {
                    anyhow::bail!("{id} is not running; --follow needs the running session");
                };
                let mut child = crate::dies_with_parent(&mut tokio::process::Command::new("journalctl"))
                    .args(["--user", "-u", &c.unit, "-f", "-n", "0", "-o", "short", "-q"])
                    .spawn()?;
                let unit = c.unit.clone();
                loop {
                    tokio::select! {
                        _ = child.wait() => break,
                        _ = tokio::time::sleep(std::time::Duration::from_secs(1)) => {
                            if !core.host.units.is_active(&unit).await {
                                child.start_kill()?;
                                break;
                            }
                        }
                    }
                }
            }
        }
        Cmd::Journal { name, remove, write, force, retry, yes } => {
            if retry {
                let report = match &name {
                    Some(n) => core.retry_journals(&pick(&core, n).await?).await,
                    None => core.sweep_journals().await,
                };
                let said = match report["started"].as_object() {
                    Some(s) => format!("writing {} ({})", s["game"].as_str().unwrap_or(""), s["session"].as_str().unwrap_or("")),
                    None => report["held"].as_str().or(report["error"].as_str()).unwrap_or("nothing waiting").to_string(),
                };
                let started = report["error"].is_null();
                if json {
                    return outcome(json, started, said, &report);
                }
                item(json, started, &said);
                let due = report["due"].as_u64().unwrap_or(0);
                if due > 0 {
                    println!("{due} more waiting; they go one at a time");
                }
                if let Some(next) = report["next"].as_str().filter(|s| !s.is_empty()) {
                    println!("next try {}", when(next, &loc).dimmed());
                }
                return outcome(json, started, "", Value::Null);
            }
            let name = name.ok_or_else(|| Stop::Usage("which game? (universe journal <name>)".into()))?;
            let id = pick(&core, &name).await?;
            if let Some(session) = write {
                let unit = core.journal_write(&id, &session, force).await?;
                return done(json, format!("writing {session} ({unit})"), serde_json::json!({"id": id, "session": session, "unit": unit}));
            }
            if let Some(session) = remove {
                if !confirmed(json, yes, &format!("trash the journal entry {session} of {id}?"))? {
                    return declined();
                }
                core.remove_journal_entry(&id, &session).await?;
                return done(json, format!("removed {session}"), serde_json::json!({"id": id, "session": session}));
            }
            let list = core.journal(&id).await?;
            if json {
                return print_json(&list);
            }
            for e in rows(&list) {
                let state = s(&e, "state");
                let tag = match state.as_str() {
                    "pending" => "writing…".yellow().to_string(),
                    "deferred" => format!("waiting · another try {}", when(&s(&e, "retry_at"), &loc)).yellow().to_string(),
                    "failed" => "failed".red().to_string(),
                    _ => format!("[{}]", s(&e, "lang")).dimmed().to_string(),
                };
                let duration = e["duration_s"].as_u64().filter(|d| *d > 0).map(|d| fmt_duration(d).dimmed().to_string()).unwrap_or_default();
                println!("{} {} {} {}", s(&e, "session").dimmed(), s(&e, "title").bold(), tag, duration);
                for p in e["paragraphs"].as_array().cloned().unwrap_or_default() {
                    println!("  {}", p.as_str().unwrap_or(""));
                }
                if !s(&e, "next_up").is_empty() {
                    println!("  {} {}", "next:".yellow(), s(&e, "next_up"));
                }
                println!();
            }
        }
        Cmd::Recordings { name, remove, yes } => {
            let id = pick(&core, &name).await?;
            if let Some(session) = remove {
                if !confirmed(json, yes, &format!("trash the recording {session} of {id}?"))? {
                    return declined();
                }
                core.remove_recording(&id, &session).await?;
                return done(json, format!("removed {session}"), serde_json::json!({"id": id, "session": session}));
            }
            let list: Vec<_> = core.sessions(&id).await?.into_iter().filter(|r| r.recording.is_some()).collect();
            if json {
                return print_json(&list);
            }
            let mut t = table(&["Session", "Duration", "Size", "Path"]);
            for r in rows(&list) {
                let rec = &r["recording"];
                let duration = rec["duration_s"].as_u64().filter(|d| *d > 0).or(r["duration_s"].as_u64()).unwrap_or(0);
                t.add_row(vec![s(&r, "session"), fmt_duration(duration), format!("{:.1} G", rec["size"].as_u64().unwrap_or(0) as f64 / 1e9), s(rec, "path")]);
            }
            println!("{t}");
        }
        Cmd::Media { name, action } => {
            let id = if name == "all" && matches!(action, MediaCmd::Refresh { .. } | MediaCmd::Status) { String::new() } else { pick(&core, &name).await? };
            match action {
                MediaCmd::Refresh { force } => {
                    let mut p = progress_printer(json);
                    let (changed, total) = core.media_refresh(&id, force, Some(&mut p)).await?;
                    done(json, format!("{changed}/{total} updated"), serde_json::json!({"changed": changed, "total": total}))?;
                }
                MediaCmd::Status => {
                    let list = core.media_status(&id).await?;
                    if json {
                        return print_json(&list);
                    }
                    let mut t = table(&["Game", "Entry", "Slot", "Kind", "Origin", "Shows", "Default"]);
                    for g in rows(&list) {
                        let e = &g["entry"];
                        let entry = match (s(e, "name"), e["id"].as_u64().unwrap_or(0)) {
                            (_, 0) => String::new(),
                            (name, id) if !name.is_empty() => format!("{name} ({} {id})", s(e, "provider")),
                            (_, id) => format!("{} {id}", s(e, "provider")),
                        };
                        for slot in g["slots"].as_array().cloned().unwrap_or_default() {
                            t.add_row(vec![
                                s(&g, "id"),
                                entry.clone(),
                                s(&slot, "slot"),
                                s(&slot, "kind"),
                                s(&slot, "origin"),
                                s(&slot, "path"),
                                if s(&slot, "override").is_empty() { String::new() } else { s(&slot, "default") },
                            ]);
                        }
                    }
                    println!("{t}");
                }
                MediaCmd::Set { slot, source } => {
                    let placed = if source.starts_with("http://") || source.starts_with("https://") {
                        core.media_set_url(&id, &slot, &source).await?
                    } else {
                        let path = std::fs::canonicalize(&source)?;
                        core.media_set_slot(&id, &slot, &path.to_string_lossy()).await?
                    };
                    done(json, format!("{id}: {slot} → {placed}"), serde_json::json!({"id": id, "slot": slot, "path": placed}))?;
                }
                MediaCmd::Unset { slot } => {
                    let gone = core.media_unset(&id, &slot).await?;
                    let said = if gone { format!("{id}: {slot} override removed") } else { format!("{id}: {slot} had no override") };
                    done(json, said, serde_json::json!({"id": id, "slot": slot, "removed": gone}))?;
                }
                MediaCmd::Candidates { slot, page } => {
                    print_json(&core.media_candidates(&id, &slot, page).await?)?;
                }
                MediaCmd::Search { query } => {
                    let hits = core.media_search(&id, &query.join(" ")).await?;
                    if json {
                        return print_json(&hits);
                    }
                    let mut t = table(&["Id", "Name", "Year", "", ""]);
                    for h in rows(&hits) {
                        let year = h["year"].as_u64().filter(|y| *y > 0).map(|y| y.to_string()).unwrap_or_default();
                        t.add_row(vec![
                            h["id"].to_string(),
                            s(&h, "name"),
                            year,
                            if h["verified"].as_bool().unwrap_or(false) { "verified".into() } else { String::new() },
                            if h["current"].as_bool().unwrap_or(false) { "current".into() } else { String::new() },
                        ]);
                    }
                    println!("{t}");
                }
                MediaCmd::Pin { provider, id: pid } => {
                    core.media_pin(&id, &provider, &pid).await?;
                    done(json, format!("{id}: pinned to {provider} {pid}"), serde_json::json!({"id": id, "provider": provider, "provider_id": pid}))?;
                }
            }
        }
        Cmd::Module { action } => match action {
            ModuleCmd::Ls => {
                let list = core.modules().await;
                if json {
                    return print_json(&list);
                }
                let mut t = table(&["Id", "Name", "Version", "Enabled", "Available", "Missing", "Hooks"]);
                for m in list {
                    let hooks: Vec<String> = m["hooks"].as_object().map(|o| o.keys().cloned().collect()).unwrap_or_default();
                    t.add_row(vec![s(&m, "id"), s(&m, "name"), s(&m, "version"), flag(&m["enabled"]), flag(&m["available"]), missing(&m), hooks.join(",")]);
                }
                println!("{t}");
            }
            ModuleCmd::Enable { id } => {
                core.enable_module(&id, true).await?;
                done(json, format!("{id} enabled"), serde_json::json!({"id": id, "enabled": true}))?;
            }
            ModuleCmd::Disable { id } => {
                core.enable_module(&id, false).await?;
                done(json, format!("{id} disabled"), serde_json::json!({"id": id, "enabled": false}))?;
            }
            ModuleCmd::Settings { id, game } => {
                let gid = match game {
                    Some(g) => pick(&core, &g).await?,
                    None => String::new(),
                };
                print_json(&core.module_settings(&id, &gid).await?)?;
            }
            ModuleCmd::Set { id, pairs, game } => {
                let gid = match game {
                    Some(g) => pick(&core, &g).await?,
                    None => String::new(),
                };
                let mut set = serde_json::Map::new();
                for p in &pairs {
                    let (k, v) = p.split_once('=').ok_or_else(|| Stop::Usage(format!("expected key=value, got {p}")))?;
                    core.set_module_setting(&id, &gid, k, v).await?;
                    set.insert(k.to_string(), told(&core, &format!("modules.{id}.{k}"), v).await.into());
                }
                let at = if gid.is_empty() { String::new() } else { format!(" ({gid})") };
                let lines: Vec<String> = set.iter().map(|(k, v)| format!("{id}.{k} = {}{at}", v.as_str().unwrap_or_default())).collect();
                done(json, lines.join("\n"), serde_json::json!({"id": id, "game": gid, "set": set}))?;
            }
        },
        Cmd::Links { name, site } => {
            let id = pick(&core, &name).await?;
            let links = core.search_links(&id).await?;
            let Some(site) = site else {
                if json {
                    return print_json(&links);
                }
                for l in &links {
                    println!("{:<14} {}", s(l, "id"), s(l, "url"));
                }
                return Ok(());
            };
            let Some(link) = links.iter().find(|l| s(l, "id") == site) else {
                let known: Vec<_> = links.iter().map(|l| s(l, "id")).collect();
                return Err(crate::Error::NotFound(format!("no site '{site}': {}", known.join(", "))).into());
            };
            let url = s(link, "url");
            let result = core.open_url(&url).await?;
            let opened = result["opened"].as_bool() == Some(true);
            let said = if opened { format!("opened {url}") } else { format!("nothing here opens a link: {url}") };
            outcome(json, opened, said, result)?;
        }
        Cmd::Sources => print_sources(&core.sources().await, json)?,
        Cmd::Source { action } => match action {
            SourceCmd::Ls => print_sources(&core.sources().await, json)?,
            SourceCmd::Enable { id } => {
                core.enable_source(&id, true).await?;
                done(json, format!("{id} enabled"), serde_json::json!({"id": id, "enabled": true}))?;
            }
            SourceCmd::Disable { id } => {
                core.enable_source(&id, false).await?;
                done(json, format!("{id} disabled"), serde_json::json!({"id": id, "enabled": false}))?;
            }
            SourceCmd::Settings { id, game } => {
                let gid = match game {
                    Some(g) => pick(&core, &g).await?,
                    None => String::new(),
                };
                print_json(&core.source_settings(&id, &gid).await?)?;
            }
            SourceCmd::Set { id, pairs, game } => {
                let gid = match game {
                    Some(g) => pick(&core, &g).await?,
                    None => String::new(),
                };
                let mut set = serde_json::Map::new();
                for p in &pairs {
                    let (k, v) = p.split_once('=').ok_or_else(|| Stop::Usage(format!("expected key=value, got {p}")))?;
                    core.set_source_setting(&id, &gid, k, v).await?;
                    set.insert(k.to_string(), told(&core, &format!("sources.{id}.{k}"), v).await.into());
                }
                let at = if gid.is_empty() { String::new() } else { format!(" ({gid})") };
                let lines: Vec<String> = set.iter().map(|(k, v)| format!("{id}.{k} = {}{at}", v.as_str().unwrap_or_default())).collect();
                done(json, lines.join("\n"), serde_json::json!({"id": id, "game": gid, "set": set}))?;
            }
        },
        Cmd::Login { source, code } => {
            let entry = core.source(&source).await?.to_json();
            let login = &entry["login"];
            let word = if s(login, "kind") == "key" { "key" } else { "code" };
            let next = format!("universe login {source} <{word}>");
            let terminal = std::io::IsTerminal::is_terminal(&std::io::stdin());
            let piped = match (&code, terminal) {
                (None, false) => {
                    let mut line = String::new();
                    let _ = std::io::stdin().read_line(&mut line);
                    Some(line.trim().to_string()).filter(|l| !l.is_empty())
                }
                _ => None,
            };
            let code = match code.or(piped) {
                Some(c) => c,
                None => {
                    let url = core.source_login_url(&source).await?;
                    let hint = s(login, "hint");
                    if json || !terminal {
                        return done(
                            json,
                            format!("{hint}\n\n  {url}\n\nthen: {next}"),
                            serde_json::json!({"source": source, "url": url, "hint": hint, "next": next}),
                        );
                    }
                    println!("{hint}\n\n  {url}\n");
                    let typed = ask(&format!("{word}:"));
                    if typed.is_empty() {
                        return Err(Stop::Usage(format!("no {word} given: {next}")).into());
                    }
                    typed
                }
            };
            let again = format!("a {word} works once: `universe login {source}` gives a new link");
            let user = core.source_login(&source, &code).await.map_err(|e| hinted(e, &again))?;
            let name = entry["name"].as_str().filter(|n| !n.is_empty()).unwrap_or(&source).to_string();
            let mut then = vec![format!("`universe library {source}` lists your games")];
            if s(login, "purpose") == "install games" {
                then.push(format!("`universe install <id> --source {source}` installs one"));
            }
            then.push(format!("`universe scan {source}` adds the ones already installed"));
            let said = format!("logged in to {name}{}\n{}", if user.is_empty() { String::new() } else { format!(" as {user}") }, then.join("\n"));
            done(json, said, serde_json::json!({"source": source, "user": user, "next": then}))?;
        }
        Cmd::Library { source, refresh } => {
            let source = enabled_source(&core, source).await?;
            let list = core.source_library(&source, refresh).await?;
            if json {
                return print_json(&list);
            }
            let mut t = table(&["Id", "Title", "Installed", "Size", "Dir"]);
            for g in list {
                let installed = g["installed"].as_bool().unwrap_or(false);
                let partial = g["partial_bytes"].as_u64();
                let size = match (installed, partial, g["disk_size"].as_u64(), g["download_size"].as_u64()) {
                    (true, _, Some(d), _) => human_size(d),
                    (false, Some(p), Some(d), _) => format!("{} of {} kept", human_size(p), human_size(d)),
                    (false, Some(p), None, _) => format!("{} kept", human_size(p)),
                    (false, None, _, Some(d)) => format!("{} download", human_size(d)),
                    _ => String::new(),
                };
                t.add_row(vec![
                    s(&g, "id"),
                    s(&g, "title"),
                    if partial.is_some() && !installed { "paused".into() } else { flag(&g["installed"]) },
                    size,
                    if installed { s(&g, "dir") } else { s(&g, "partial_dir") },
                ]);
            }
            println!("{t}");
        }
        Cmd::Scan { source, only: Some(id) } => {
            let source = enabled_source(&core, source).await?;
            let mut p = progress_printer(json);
            let game = core.source_adopt(&source, &id, Some(&mut p)).await?;
            fetch_art(&core, json, std::slice::from_ref(&game)).await;
            done(json, format!("added {game}"), serde_json::json!({"source": source, "store_id": id, "id": game}))?;
        }
        Cmd::Scan { source, only: None } => {
            let mut p = progress_printer(json);
            let found = core.source_scan(source.as_deref().unwrap_or(""), Some(&mut p)).await?;
            fetch_art(&core, json, &found).await;
            done(json, format!("{} game(s)", found.len()), serde_json::json!({"found": found}))?;
            if !json {
                let active = core.active_source_ids().await;
                let mut t = table(&["Title", "Source", "Store id", "Id", "Build"]);
                for g in core.list().await {
                    let kind = s(&g["source"], "kind");
                    if source.as_ref().map_or(active.contains(&kind), |src| *src == kind) {
                        t.add_row(vec![s(&g, "title"), kind, s(&g["source"], "id"), s(&g, "id"), s(&g["source"], "build_id")]);
                    }
                }
                println!("{t}");
            }
        }
        Cmd::Migrate { apply } => {
            let imported = core.import_lutris(apply).await?;
            if apply {
                fetch_art(&core, json, &imported.imported).await;
            }
            let report = serde_json::to_value(imported)?;
            if json && apply {
                let n = report["imported"].as_array().map_or(0, |a| a.len());
                return done(json, format!("imported {n}"), &report);
            }
            if json {
                return print_json(&report);
            }
            let n = |k: &str| report[k].as_array().map(|a| a.len()).unwrap_or(0);
            println!(
                "{} imported {}, skipped (already present) {}, updated {}",
                if apply { "applied:" } else { "dry run:" },
                n("imported"),
                n("skipped"),
                n("updated")
            );
            if let Some(h) = report["hours_imported"].as_object() {
                for (k, v) in h {
                    println!("  hours {k}: {v}");
                }
            }
            for h in report["runners"].as_array().cloned().unwrap_or_default() {
                println!(
                    "  [runners.{}] {} {}{}",
                    s(&h, "runner"),
                    s(&h, "program"),
                    joined(&h["args"], " "),
                    if s(&h, "wrapped") == "true" { " (Lutris wrapper dropped)".dimmed().to_string() } else { String::new() }
                );
            }
            let mut t = table(&["Game", "Added", "Removed", "Changed"]);
            for d in report["env_diffs"].as_array().cloned().unwrap_or_default() {
                let j = |k: &str| joined(&d[k], ", ");
                if !(j("added").is_empty() && j("removed").is_empty() && j("changed").is_empty()) {
                    t.add_row(vec![s(&d, "id"), j("added"), j("removed"), j("changed")]);
                }
            }
            println!("{t}");
            if !apply {
                println!("{}", "run with --apply to write games/*/game.toml".dimmed());
            }
        }
        Cmd::Discover => {
            let report = core.discover().await;
            if json {
                return print_json(&report);
            }
            for l in rows(&report.launchers) {
                let found = l["found"].as_bool().unwrap_or(false);
                let games = l["games"].as_u64().unwrap_or(0);
                let titles = l["titles"].as_array().map(|t| t.iter().filter_map(|t| t.as_str()).collect::<Vec<_>>().join(", ")).unwrap_or_default();
                let state = if !found {
                    "not installed".dimmed().to_string()
                } else if games == 0 {
                    "no games".dimmed().to_string()
                } else if l["importable"].as_bool().unwrap_or(false) {
                    format!("{games} to import").green().to_string()
                } else {
                    format!("{games} found").yellow().to_string()
                };
                println!("{:<22} {:<14} {}", s(&l, "name"), state, if games > 0 { titles } else { s(&l, "detail") });
            }
            if !report.gog_dirs.is_empty() {
                println!("GOG installs under {} — universe source set gog scan_dirs=… then universe scan gog", report.gog_dirs.join(", "));
            }
            if report.launchers.iter().any(|l| l.id == "roms" && l.games > 0) {
                println!("Emulator folders: universe rescan adds them");
            }
        }
        Cmd::Doctor => return print_doctor(&core.doctor().await, json),
        Cmd::Setup => {
            let mut steps = Vec::new();
            if core.desktop().await == crate::desktop::Profile::Gnome {
                use crate::desktop::gnome::{self, ExtensionCopy};
                let uuid = crate::desktop::UNIVERSE_EXTENSION;
                steps.push(match gnome::install_extension() {
                    Ok(ExtensionCopy::Written(dir)) => (true, format!("installed {uuid} into {}", dir.display())),
                    Ok(ExtensionCopy::Current) => (true, format!("{uuid} is up to date")),
                    Ok(ExtensionCopy::System) => (true, format!("{uuid} comes with the system's package")),
                    Err(e) => (false, format!("{uuid}: {e}")),
                });
                match gnome::enable_extension().await {
                    Ok(true) => steps.push((true, format!("enabled {uuid}: it loads at the next login"))),
                    Ok(false) => {}
                    Err(e) => steps.push((false, format!("to enable {uuid}: {e}"))),
                }
            }
            if crate::deck::model().is_some() {
                let out = crate::steam_shortcut::sync(false, false);
                steps.extend(out.users.iter().map(|u| (true, format!("Steam user {}: {} ({})", u.user, steam_change(u.change), crate::steam_shortcut::NAME))));
                let last = out.notes.len().saturating_sub(1);
                steps.extend(out.notes.iter().enumerate().map(|(i, n)| (out.ok || (out.blocked && i == last), n.clone())));
            }
            let checks = core.doctor().await;
            let ok = steps.iter().all(|(ok, _)| *ok) && checks.iter().all(|c| c.ok);
            if json {
                let steps: Vec<Value> = steps.iter().map(|(ok, m)| serde_json::json!({"ok": ok, "message": m})).collect();
                let bad = checks.iter().filter(|c| !c.ok).count();
                return outcome(json, ok, format!("{bad} checks need attention"), serde_json::json!({"steps": steps, "checks": checks}));
            }
            for (ok, m) in &steps {
                item(json, *ok, m);
            }
            if !steps.is_empty() {
                println!();
            }
            print_doctor(&checks, json)?;
            return if ok { Ok(()) } else { Err(Stop::Reported.into()) };
        }
        Cmd::Config { action } => match action {
            ConfigCmd::Get { key } => {
                let mut v = core.settings().await;
                if let Some(key) = key {
                    for part in key.split('.') {
                        v = v.get(part).cloned().unwrap_or(Value::Null);
                    }
                }
                match v {
                    Value::String(s) => println!("{s}"),
                    other => print_json(&other)?,
                }
            }
            ConfigCmd::Set { key, value } => {
                core.set_setting(&key, &value).await?;
                let value = told(&core, &key, &value).await;
                done(json, format!("{key} = {value}"), serde_json::json!({"key": key, "value": value}))?;
            }
        },
        Cmd::Output { id: Some(id) } => {
            let level = core.set_output(&id).await?;
            done(json, format!("playing through {}", s(&level, "output")), &level)?;
        }
        Cmd::Output { id: None } => {
            let list = core.outputs().await?;
            if json {
                return print_json(&list);
            }
            let mut t = table(&["Output", "Device", "Id", ""]);
            for o in list {
                t.add_row(vec![o.label, o.device, o.id, if o.current { "current".into() } else { String::new() }]);
            }
            println!("{t}");
        }
        Cmd::Screenshot => {
            let path = core.screenshot().await?;
            done(json, &path, serde_json::json!({"path": path}))?;
        }
        Cmd::Screenshots { name, remove, yes } => {
            let id = match &name {
                Some(n) => pick(&core, n).await?,
                None => String::new(),
            };
            if let Some(shot) = remove {
                if id.is_empty() {
                    return Err(Stop::Usage("--remove takes a game".into()).into());
                }
                if !confirmed(json, yes, &format!("trash the screenshot {shot} of {id}?"))? {
                    return declined();
                }
                core.remove_screenshot(&id, &shot).await?;
                return done(json, format!("removed {shot}"), serde_json::json!({"id": id, "shot": shot}));
            }
            let list = core.screenshots(&id).await?;
            if json {
                return print_json(&list);
            }
            let mut t = table(&["Taken", "Game", "Session", "Path"]);
            for r in rows(&list) {
                t.add_row(vec![when(&s(&r, "taken_at"), &loc), s(&r, "title"), s(&r, "session"), s(&r, "path")]);
            }
            println!("{t}");
        }
        Cmd::Achievements { name, replay: true, count, .. } => {
            let id = pick(&core, &name).await?;
            let keys = core.achievements_replay(&id, count).await?;
            done(json, format!("replaying {}: {}", keys.len(), keys.join(", ")), serde_json::json!({"id": id, "keys": keys}))?;
        }
        Cmd::Achievements { name, refresh, .. } => {
            let id = pick(&core, &name).await?;
            let list = core.achievements(&id, refresh).await?;
            if json {
                return print_json(&list);
            }
            if let Some(note) = list["note"].as_str().filter(|n| !n.is_empty() && list["total"] == 0) {
                println!("{note}");
                return Ok(());
            }
            println!("{} of {} unlocked", list["unlocked"], list["total"]);
            let mut t = table(&["Unlocked", "Achievement", "Description"]);
            for r in list["items"].as_array().into_iter().flatten() {
                let at = s(r, "unlocked_at");
                let (name, what) = if at.is_empty() && r["hidden"].as_bool().unwrap_or(false) {
                    ("Hidden".to_string(), String::new())
                } else {
                    (s(r, "name"), s(r, "description"))
                };
                t.add_row(vec![if at.is_empty() { "—".into() } else { when(&at, &loc) }, name, what]);
            }
            println!("{t}");
        }
        Cmd::Controller { action } => return controller(core, action, json).await,
        Cmd::Overlay { display } => std::sync::Arc::new(core).run_overlay(display).await?,
        Cmd::Rescan => {
            let report = core.rescan().await?;
            let added: Vec<String> = report.imported.iter().map(|f| f.id.clone()).collect();
            fetch_art(&core, json, &added).await;
            let n = report.imported.len();
            done(json, format!("rescanned, {n} game{} from the emulators' folders", if n == 1 { "" } else { "s" }), &report)?;
            if json {
                return Ok(());
            }
            for f in &report.imported {
                println!("  {} {} {}", f.id, f.runner.dimmed(), f.path.dimmed());
            }
            for k in &report.skipped {
                println!("  {} {}", k.path.dimmed(), k.reason);
            }
        }
        Cmd::Complete { .. }
        | Cmd::Generate { .. }
        | Cmd::Splash { .. }
        | Cmd::LaunchKeys
        | Cmd::RenderNode
        | Cmd::KeepAwake { .. }
        | Cmd::FillScreen { .. }
        | Cmd::NestShot { .. }
        | Cmd::DesktopShot { .. }
        | Cmd::Network { .. }
        | Cmd::Bluetooth { .. }
        | Cmd::Lock { .. }
        | Cmd::Steam { .. }
        | Cmd::Osd { .. } => unreachable!(),
    }
    Ok(())
}

async fn controller(core: Core, action: ControllerCmd, json: bool) -> anyhow::Result<()> {
    use crate::controller;
    match action {
        ControllerCmd::Watch { json: as_json, wait } => {
            controller::watch::watch(std::sync::Arc::new(core), controller::watch::WatchOptions { json: as_json, wait }).await?;
        }
        ControllerCmd::Ls => {
            let cfg = core.config.read().await.controller.clone();
            let mut state = controller::state_json(&cfg);
            state["devices"] = Value::Array(controller::watch::enumerate_json(&cfg));
            if json {
                return print_json(&state);
            }
            let devices = state["devices"].as_array().cloned().unwrap_or_default();
            if devices.is_empty() {
                println!("{}", "no pad connected".dimmed());
            }
            for d in &devices {
                println!("{} {} · {} · {}", s(d, "id").dimmed(), s(d, "name").bold(), s(d, "family_name"), s(d, "bus"));
                if d["light"].is_object() {
                    println!(
                        "light #{} at {}%{}",
                        s(&d["light"], "color"),
                        d["light"]["brightness"],
                        if d["light"]["writable"] == true { "" } else { " (read only: see universe doctor)" }
                    );
                }
                let family = s(d, "family");
                let mut t = table(&["Button", "Code", "Press", "Hold"]);
                let fam = controller::family_by_id(&family);
                let order: Vec<String> = fam.map(|f| f.slots().map(|s| s.id.to_string()).collect()).unwrap_or_default();
                for slot in order {
                    let entry = &d["slots"][&slot];
                    let label = fam.and_then(|f| f.slots().find(|s| s.id == slot)).map(|s| s.label).unwrap_or(&slot);
                    let macros = cfg.macros_for(&family, &slot);
                    let of = |t: &str| {
                        macros
                            .iter()
                            .find(|m| m.trigger == t)
                            .map(|m| if m.keys.is_empty() && m.command.is_empty() { m.action.clone() } else { format!("{} {}{}", m.action, m.keys, m.command) })
                            .unwrap_or_default()
                    };
                    let code = if entry["bound"] == true { s(entry, "code") } else { "unbound".to_string() };
                    t.add_row(vec![
                        Cell::new(label),
                        if entry["bound"] == true { Cell::new(code) } else { Cell::new(code).add_attribute(Attribute::Dim) },
                        Cell::new(of("press")),
                        Cell::new(of("hold")),
                    ]);
                }
                println!("{t}");
            }
            println!("{} enabled {} · hold {} ms · volume step {}%", "engine".bold(), cfg.enabled, cfg.hold_ms, cfg.volume_step);
            let mut t = table(&["Family", "Button", "Trigger", "Action", "Keys / command"]);
            for m in cfg.macros() {
                t.add_row(vec![m.family, m.button, m.trigger, m.action, format!("{}{}", m.keys, m.command)]);
            }
            println!("{t}");
        }
        ControllerCmd::Bind { family, button, trigger, action, keys, command } => {
            let m = controller::Macro { family, button, trigger, action, keys, command };
            let said = format!("{} {} {}: {}", m.family, m.button, m.trigger, m.action);
            let bound = serde_json::to_value(&m)?;
            core.set_controller_macro(m).await?;
            done(json, format!("bound {said}"), bound)?;
        }
        ControllerCmd::Unbind { family, button, trigger } => {
            core.remove_controller_macro(&family, &button, trigger.as_deref().unwrap_or("")).await?;
            done(json, format!("unbound {family} {button}"), serde_json::json!({"family": family, "button": button, "trigger": trigger}))?;
        }
        ControllerCmd::Learn { family, slot } => {
            let fam = controller::family_by_id(&family).ok_or_else(|| anyhow::anyhow!("unknown family {family}"))?;
            if !fam.slots().any(|s| s.id == slot) {
                anyhow::bail!("{} has no button {slot}", fam.name);
            }
            if !json {
                eprintln!("press the button for {} on the {}…", slot, fam.name);
            }
            let cfg = core.config.read().await.controller.clone();
            let (code, from) = controller::watch::learn_once(&cfg, fam, &slot).await?;
            core.reload_settings().await?;
            let said = format!("{slot} = {code}{}", from.as_ref().map(|f| format!(" (taken from {f})")).unwrap_or_default());
            done(json, said, serde_json::json!({"family": family, "slot": slot, "code": code, "from": from}))?;
        }
        ControllerCmd::Forget { family, slot } => {
            core.set_controller_button(&family, &slot, None).await?;
            done(json, format!("forgot {family} {slot}"), serde_json::json!({"family": family, "slot": slot}))?;
        }
        ControllerCmd::Dump { id, walk } => {
            let mut pads = core.controller_record(id.as_deref().unwrap_or("")).await?;
            if walk {
                if pads.len() > 1 {
                    anyhow::bail!("{} pads connected: name the one to walk (controller ls)", pads.len());
                }
                let path = std::path::Path::new("/dev/input").join(s(&pads[0], "id"));
                let ask = |step: &str, what: &str| {
                    if json {
                        eprintln!("{}", serde_json::json!({"walk": step, "label": what}));
                    } else {
                        eprintln!("{what} ({step}), or wait 10 s to skip…");
                    }
                };
                let (buttons, axes) = controller::watch::walk(&path, ask).await?;
                pads[0]["buttons"] = buttons;
                pads[0]["axes"] = axes;
                pads[0]["source"]["buttons"] = pads[0]["source"]["evdev"].clone();
            }
            if json {
                return print_json(&if id.is_some() { pads.remove(0) } else { Value::Array(pads) });
            }
            for p in &pads {
                let views: Vec<&str> = ["hid", "sdl", "buttons"].into_iter().filter(|k| !p[*k].is_null()).collect();
                println!("{} {} · {} · {} · {}", s(p, "id").dimmed(), s(&p["evdev"], "name").bold(), s(p, "family"), s(p, "driver"), views.join(" "));
            }
        }
        ControllerCmd::Light { id, colour, brightness } => {
            let light = match colour.as_str() {
                "default" => None,
                c => Some(controller::light::Light {
                    color: controller::light::parse_color(c).ok_or_else(|| anyhow::anyhow!("no colour '{c}': a palette name or #rrggbb"))?,
                    percent: brightness,
                }),
            };
            core.set_controller_light(&id, light).await?;
            let said = match light {
                Some(l) => format!("{id}: #{} at {}%", l.hex(), l.percent),
                None => format!("{id}: back to the pad's own colour at its next connect"),
            };
            outcome(json, true, said, serde_json::json!({"id": id, "color": light.map(|l| l.hex()), "brightness": light.map(|l| l.percent)}))?;
        }
        ControllerCmd::Reconnect { id } => {
            let outcomes = core.controller_reconnect(&id).await?;
            let ok = !outcomes.iter().any(|o| o["outcome"] == "failed");
            if json {
                return outcome(json, ok, format!("{} pad(s)", outcomes.len()), &outcomes);
            }
            if outcomes.is_empty() {
                println!("{}", "no pad connected".dimmed());
            }
            for o in &outcomes {
                let what = match s(o, "outcome").as_str() {
                    "back" => "back".green().to_string(),
                    "asleep" => "switched itself off: press its PS or HOME button".yellow().to_string(),
                    "cable" => "on a cable: pull it out and plug it back in".to_string(),
                    _ => "BlueZ could not reconnect it".red().to_string(),
                };
                println!("{} {} · {what}", s(o, "id").dimmed(), s(o, "name").bold());
            }
            outcome(json, ok, "", &outcomes)?;
        }
    }
    Ok(())
}

/// A watch's commands: stdin's lines, until it closes. A terminal's watch outlives a closed stdin (`< /dev/null`) to keep printing.
fn stdin_lines(json: bool) -> futures_util::stream::BoxStream<'static, String> {
    use futures_util::StreamExt;
    use tokio::io::AsyncBufReadExt;
    let lines = tokio::io::BufReader::new(tokio::io::stdin()).lines();
    let read = futures_util::stream::unfold(lines, |mut lines| async move { lines.next_line().await.ok().flatten().map(|l| (l, lines)) });
    if json {
        read.boxed()
    } else {
        read.chain(futures_util::stream::pending()).boxed()
    }
}

/// A watch's lines: JSON on stdout for the launcher; on a terminal without --json, to stderr as logged. False once stdout is gone.
fn watch_out(json: bool) -> impl FnMut(Value) -> bool {
    move |v| {
        if json {
            use std::io::Write;
            let mut o = std::io::stdout().lock();
            writeln!(o, "{v}").and_then(|()| o.flush()).is_ok()
        } else {
            eprintln!("{v}");
            true
        }
    }
}

// The terminal as a password prompt found it, for a signal arriving mid-prompt to put back.
static ECHOING: std::sync::OnceLock<libc::termios> = std::sync::OnceLock::new();
const ENDING: [libc::c_int; 3] = [libc::SIGINT, libc::SIGTERM, libc::SIGHUP];

extern "C" fn echo_back_and_end(sig: libc::c_int) {
    // SAFETY: tcsetattr, signal and raise are async-signal-safe, and ECHOING is set before this handler is.
    unsafe {
        if let Some(saved) = ECHOING.get() {
            libc::tcsetattr(libc::STDIN_FILENO, libc::TCSANOW, saved);
        }
        libc::signal(sig, libc::SIG_DFL);
        libc::raise(sig);
    }
}

/// The echo of `fd` off until dropped (an error, a panic). With `signals`, on stdin, Ctrl-C and the like put it back too.
struct NoEcho {
    fd: libc::c_int,
    saved: libc::termios,
    handlers: Option<[libc::sighandler_t; 3]>,
}

impl NoEcho {
    fn on(fd: libc::c_int, signals: bool) -> Option<NoEcho> {
        // SAFETY: an all-zero termios is a valid value for tcgetattr to fill.
        let mut saved: libc::termios = unsafe { std::mem::zeroed() };
        // SAFETY: tcgetattr writes `saved` or fails on a fd that is no terminal.
        if unsafe { libc::tcgetattr(fd, &mut saved) } != 0 {
            return None;
        }
        let handlers = signals.then(|| {
            let _ = ECHOING.set(saved);
            // SAFETY: the handler only calls async-signal-safe functions.
            ENDING.map(|sig| unsafe { libc::signal(sig, echo_back_and_end as extern "C" fn(libc::c_int) as libc::sighandler_t) })
        });
        let mut quiet = saved;
        quiet.c_lflag &= !libc::ECHO;
        // SAFETY: `quiet` is the terminal's own settings, one flag off.
        unsafe { libc::tcsetattr(fd, libc::TCSANOW, &quiet) };
        Some(NoEcho { fd, saved, handlers })
    }
}

impl Drop for NoEcho {
    fn drop(&mut self) {
        // SAFETY: the settings and handlers put back are the ones `on` found.
        unsafe {
            libc::tcsetattr(self.fd, libc::TCSANOW, &self.saved);
            if let Some(handlers) = self.handlers {
                for (sig, handler) in ENDING.into_iter().zip(handlers) {
                    libc::signal(sig, handler);
                }
            }
        }
    }
}

/// A value just set, as the answer repeats it.
async fn told(core: &Core, key: &str, value: &str) -> String {
    if !value.is_empty() && core.is_secret(key).await {
        "(secret)".into()
    } else {
        value.into()
    }
}

/// A secret read from the terminal without echo, else a line of stdin.
fn secret(prompt: &str) -> String {
    use std::io::IsTerminal;
    let stdin = std::io::stdin();
    if !stdin.is_terminal() {
        let mut s = String::new();
        let _ = stdin.read_line(&mut s);
        return s.trim_end_matches(['\n', '\r']).to_string();
    }
    eprint!("{prompt} ");
    let quiet = NoEcho::on(libc::STDIN_FILENO, true);
    let mut s = String::new();
    let _ = stdin.read_line(&mut s);
    drop(quiet);
    eprintln!();
    s.trim_end_matches(['\n', '\r']).to_string()
}

fn bars(strength: u8) -> &'static str {
    match strength {
        60.. => "▂▄▆",
        35.. => "▂▄ ",
        _ => "▂  ",
    }
}

async fn network(action: &NetworkCmd, json: bool) -> anyhow::Result<()> {
    use crate::network as nm;
    let failed = |f: nm::Failure| anyhow::Error::from(crate::Error::from(f));
    if let NetworkCmd::Ls = action {
        let state = nm::state().await;
        if json {
            return print_json(&state);
        }
        if !state.available {
            anyhow::bail!(crate::Error::Unavailable("NetworkManager is not running".into()));
        }
        let link = match state.link.as_str() {
            "wired" => "on a cable".to_string(),
            "wifi" => format!("on {} {}", state.ssid, bars(state.strength)),
            _ => "offline".to_string(),
        };
        println!("{} · Wi-Fi {} · internet {}", link.bold(), if state.enabled { "on" } else { "off" }, state.connectivity);
        if state.device.is_empty() {
            println!("{}", "no Wi-Fi device".dimmed());
            return Ok(());
        }
        let mut t = table(&["Network", "Signal", "Security", ""]);
        for w in &state.networks {
            let tag = if w.active {
                "connected"
            } else if w.saved {
                "saved"
            } else {
                ""
            };
            t.add_row(vec![w.ssid.clone(), format!("{} {}%", bars(w.strength), w.strength), w.security.clone(), tag.into()]);
        }
        println!("{t}");
        return Ok(());
    }
    let conn = nm::system().await?;
    match action {
        NetworkCmd::Ls => unreachable!(),
        NetworkCmd::Scan => {
            nm::scan(&conn).await.map_err(failed)?;
            done(json, "scanning", Value::Null)?;
        }
        NetworkCmd::Connect { ssid } => {
            let state = nm::read(&conn).await;
            let known = state.networks.iter().find(|w| &w.ssid == ssid);
            let needs = known.is_some_and(|w| !w.saved && matches!(w.security.as_str(), "psk" | "sae"));
            let mut password = needs.then(|| secret(&format!("password for {ssid}:")));
            if !json {
                eprintln!("joining {ssid}…");
            }
            let mut joined = nm::connect(&conn, ssid, password.as_deref()).await;
            if matches!(&joined, Err(f) if f.reason == "password") && password.is_none() && known.is_some_and(|w| w.saved) {
                password = Some(secret(&format!("{ssid} wants its password again:")));
                joined = nm::connect(&conn, ssid, password.as_deref()).await;
            }
            joined.map_err(failed)?;
            let connectivity = nm::check(&conn).await.unwrap_or_else(|_| "unknown".into());
            done(json, format!("on {ssid} · internet {connectivity}"), serde_json::json!({"ssid": ssid, "connectivity": connectivity}))?;
        }
        NetworkCmd::Forget { ssid } => {
            nm::forget(&conn, ssid).await.map_err(failed)?;
            done(json, format!("forgot {ssid}"), serde_json::json!({"ssid": ssid}))?;
        }
        NetworkCmd::Wifi { state } => {
            nm::set_enabled(&conn, state == "on").await.map_err(failed)?;
            done(json, format!("Wi-Fi {state}"), serde_json::json!({"wifi": state}))?;
        }
        NetworkCmd::Check => {
            let connectivity = nm::check(&conn).await.map_err(failed)?;
            if json {
                return print_json(&serde_json::json!({"connectivity": connectivity}));
            }
            println!("internet {connectivity}");
        }
        NetworkCmd::Watch { json: as_json } => nm::watch(conn, stdin_lines(*as_json), watch_out(*as_json)).await?,
    }
    Ok(())
}

async fn bluetooth(action: &BluetoothCmd, json: bool) -> anyhow::Result<()> {
    use crate::bluetooth as bt;
    let list = |state: &bt::Bluetooth| -> anyhow::Result<()> {
        if json {
            return print_json(state);
        }
        if !state.available {
            anyhow::bail!(crate::Error::Unavailable("no Bluetooth adapter, or BlueZ is not running".into()));
        }
        println!(
            "{} · {}",
            if state.powered { "on".bold().to_string() } else { "off".bold().to_string() },
            if state.discovering { "scanning" } else { "not scanning" }
        );
        let mut t = table(&["Address", "Name", "Kind", "State", "Battery"]);
        for d in &state.devices {
            let what = if d.connected {
                "connected"
            } else if d.paired {
                "paired"
            } else {
                "found"
            };
            t.add_row(vec![d.address.clone(), d.name.clone(), d.kind.clone(), what.into(), d.battery.map(|b| format!("{b}%")).unwrap_or_default()]);
        }
        println!("{t}");
        Ok(())
    };
    if let BluetoothCmd::Ls = action {
        return list(&bt::state().await);
    }
    let conn = bt::system().await?;
    match action {
        BluetoothCmd::Ls => unreachable!(),
        BluetoothCmd::Scan { seconds } => {
            bt::discover(&conn, true).await?;
            tokio::time::sleep(std::time::Duration::from_secs(*seconds)).await;
            let state = bt::read(&conn).await;
            let _ = bt::discover(&conn, false).await;
            list(&state)?;
        }
        BluetoothCmd::Pair { address } => {
            let mut asks = bt::agent(&conn, false).await?;
            let pairing = bt::pair(&conn, address);
            tokio::pin!(pairing);
            let connected = loop {
                tokio::select! {
                    done = &mut pairing => break done?,
                    Some(question) = asks.recv() => match question {
                        bt::Ask::Confirm { passkey, reply, .. } => { let _ = reply.send(if confirm(&format!("does the device show {passkey:06}?")) { bt::Answer::Yes } else { bt::Answer::No }); }
                        bt::Ask::Authorize { reply, .. } => { let _ = reply.send(if confirm("let it pair?") { bt::Answer::Yes } else { bt::Answer::No }); }
                        bt::Ask::Passkey { reply, .. } | bt::Ask::Pin { reply, .. } => { let _ = reply.send(bt::Answer::Text(ask("the code the device shows:"))); }
                        bt::Ask::Display { code, entered: 0, .. } => eprintln!("type {code} on the device, then Enter"),
                        bt::Ask::Display { .. } | bt::Ask::Cancel => {}
                    },
                }
            };
            done(json, if connected { "paired and connected" } else { "paired" }, serde_json::json!({"address": address, "connected": connected}))?;
        }
        BluetoothCmd::Connect { address } => {
            bt::connect(&conn, address).await?;
            done(json, format!("connected {address}"), serde_json::json!({"address": address}))?;
        }
        BluetoothCmd::Disconnect { address } => {
            bt::disconnect(&conn, address).await?;
            done(json, format!("disconnected {address}"), serde_json::json!({"address": address}))?;
        }
        BluetoothCmd::Remove { address } => {
            bt::remove(&conn, address).await?;
            done(json, format!("removed {address}"), serde_json::json!({"address": address}))?;
        }
        BluetoothCmd::Power { state } => {
            bt::set_powered(&conn, state == "on").await?;
            done(json, format!("Bluetooth {state}"), serde_json::json!({"power": state}))?;
        }
        BluetoothCmd::Watch { json: as_json } => bt::watch(conn, crate::nest::session(), stdin_lines(*as_json), watch_out(*as_json)).await?,
    }
    Ok(())
}

async fn lock(action: &LockCmd, json: bool) -> anyhow::Result<()> {
    match action {
        LockCmd::Status => {
            let status = crate::lock::status();
            if json {
                return print_json(&status);
            }
            match (status.pin, status.wait_s) {
                (false, _) => println!("no PIN set"),
                (true, 0) => println!("a PIN is set"),
                (true, wait) => println!("a PIN is set; the next try waits {wait} s"),
            }
        }
        LockCmd::Forget => {
            crate::lock::forget()?;
            done(json, "PIN removed", serde_json::json!({"pin": false}))?;
        }
        LockCmd::Watch { json: as_json } => {
            crate::lock::watch(crate::network::system().await?, stdin_lines(*as_json), watch_out(*as_json)).await?;
        }
    }
    Ok(())
}

async fn runner(core: Core, action: RunnerCmd, json: bool) -> anyhow::Result<()> {
    match action {
        RunnerCmd::Ls => {
            let list = core.runners().await;
            if json {
                return print_json(&list);
            }
            let mut t = table(&["Id", "Name", "Platforms", "Program", "Found"]);
            for r in list {
                let program = if s(&r, "path").is_empty() {
                    if s(&r, "kind") == "linux" {
                        "the game itself".to_string()
                    } else {
                        "not found".to_string()
                    }
                } else {
                    s(&r, "path")
                };
                let program = if r["available"].as_bool() == Some(true) { Cell::new(program) } else { Cell::new(program).add_attribute(Attribute::Dim) };
                t.add_row(vec![
                    Cell::new(s(&r, "id")),
                    Cell::new(s(&r, "name")),
                    Cell::new(joined(&r["platforms"], ", ")),
                    program,
                    Cell::new(s(&r, "source")),
                ]);
            }
            println!("{t}");
        }
        RunnerCmd::Options { id } => {
            let Some(r) = core.runners().await.into_iter().find(|r| s(r, "id") == crate::runners::canonical(&id)) else {
                return Err(crate::Error::NotFound(format!("unknown runner {id}")).into());
            };
            if json {
                return print_json(&r);
            }
            println!("{}  {}", s(&r, "name").bold(), s(&r, "id").dimmed());
            println!("  exe   {}", if s(&r, "exe").is_empty() { format!("{} (detected)", s(&r, "path")).dimmed().to_string() } else { s(&r, "exe") });
            println!("  args  {}", s(&r, "args"));
            let mut t = table(&["Option", "Type", "Value", "Label"]);
            for o in r["options"].as_array().cloned().unwrap_or_default() {
                t.add_row(vec![s(&o, "key"), s(&o, "type"), o["value"].to_string().trim_matches('"').to_string(), s(&o, "label")]);
            }
            println!("{t}");
        }
        RunnerCmd::Set { id, pairs } => {
            if pairs.is_empty() {
                return Err(Stop::Usage("nothing to set: key=value…".into()).into());
            }
            let mut set = serde_json::Map::new();
            for p in &pairs {
                let (k, v) = p.split_once('=').ok_or_else(|| Stop::Usage(format!("expected key=value, got {p}")))?;
                core.set_runner_setting(&id, k, v).await?;
                set.insert(k.to_string(), v.into());
            }
            let runner = crate::runners::canonical(&id);
            let lines: Vec<String> = set.iter().map(|(k, v)| format!("runners.{runner}.{k} = {}", v.as_str().unwrap_or_default())).collect();
            done(json, lines.join("\n"), serde_json::json!({"id": runner, "set": set}))?;
        }
    }
    Ok(())
}

/// The voice model fetched when missing, then one question: under --json each event on its line.
async fn listen(core: Core, name: Option<String>, input: String, json: bool) -> anyhow::Result<()> {
    use crate::voice::{Failure, Heard};
    use tokio::signal::unix::{signal, SignalKind};
    let game = match name {
        Some(name) => pick(&core, &name).await?,
        None => String::new(),
    };
    let tell = move |event: &Heard| match event {
        _ if json => println!("{}", serde_json::to_string(event).unwrap_or_default()),
        Heard::Listening { input } => eprintln!("Listening to {input} · Enter ends the question"),
        Heard::Transcribing => eprintln!("Reading…"),
        Heard::Done { text } => println!("{text}"),
        Heard::Error { message, .. } => eprintln!("universe: {message}"),
        Heard::Level { .. } => {}
    };
    let (mut int, mut term) = (signal(SignalKind::interrupt())?, signal(SignalKind::terminate())?);

    let ready = core.listen_ready().await;
    // Nothing is fetched for a system that lacks something: `listen` says what.
    if !ready.ready && ready.missing.is_empty() {
        let mut text = progress_printer(json);
        let mut progress = |done: u64, total: u64, message: &str| {
            if json {
                println!("{}", serde_json::json!({"event": "fetch", "done": done, "total": total, "message": message}));
            } else {
                text(done, total, message);
            }
        };
        let called_off = || {
            tell(&Heard::Error { kind: Failure::Cancelled, message: "cancelled".into() });
            std::process::exit(130)
        };
        let fetched = tokio::select! {
            fetched = core.listen_install(Some(&mut progress)) => fetched,
            _ = int.recv() => called_off(),
            _ = term.recv() => called_off(),
        };
        if let Err(e) = fetched {
            tell(&Heard::Error { kind: Failure::NoModel, message: e.to_string() });
            return Err(Stop::Reported.into());
        }
    }

    let (ended, mut line) = tokio::sync::mpsc::channel(1);
    std::thread::spawn(move || {
        if std::io::stdin().read_line(&mut String::new()).is_ok_and(|n| n > 0) {
            let _ = ended.blocking_send(());
        }
    });
    // The recorder runs in a group of its own: Ctrl-Z would stop this command and leave the microphone open.
    let mut suspend = signal(SignalKind::from_raw(libc::SIGTSTP))?;
    let mut suspended = false;
    let listening = core.listen(&input, &game, tell);
    tokio::pin!(listening);
    let mut stopped = false;
    let last = loop {
        tokio::select! {
            biased;
            last = &mut listening => break last?,
            Some(()) = line.recv() => stopped = core.listen_stop(),
            _ = int.recv() => {
                if std::mem::replace(&mut stopped, true) {
                    core.listen_cancel();
                } else {
                    core.listen_stop();
                }
            }
            _ = term.recv() => {
                core.listen_cancel();
            }
            _ = suspend.recv() => suspended = core.listen_cancel(),
        }
    };
    if suspended {
        // SAFETY: raise(2) stops this process, the microphone closed.
        unsafe { libc::raise(libc::SIGSTOP) };
    }
    match last {
        Heard::Error { kind: Failure::Cancelled, .. } => std::process::exit(130),
        Heard::Error { .. } => Err(Stop::Reported.into()),
        _ => Ok(()),
    }
}

async fn component(core: Core, action: ComponentCmd, json: bool) -> anyhow::Result<()> {
    match action {
        ComponentCmd::Ls { refresh } => {
            let v = core.components(refresh).await?;
            if json {
                return print_json(&v);
            }
            let error = s(&v["catalogue"], "error");
            if !error.is_empty() {
                eprintln!("{}", format!("catalogue: {error}").yellow());
            }
            let mut t = table(&["Id", "Name", "Kind", "In use", "Latest", ""]);
            for c in v["components"].as_array().cloned().unwrap_or_default() {
                let used = &c["in_use"];
                let in_use = if used.is_null() {
                    "—".to_string()
                } else {
                    let version = s(used, "version");
                    format!("{} · {}", if version.is_empty() { "?".into() } else { version }, s(used, "origin"))
                };
                let note = match (s(&c, "update"), s(&c, "proposal").as_str()) {
                    (update, _) if !update.is_empty() => format!("update {update}"),
                    (_, "install") => "missing: install it".into(),
                    (_, "newer") => "a newer build".into(),
                    _ => String::new(),
                };
                t.add_row(vec![s(&c, "id"), s(&c, "name"), s(&c, "kind"), in_use, s(&c["latest"], "version"), note]);
            }
            println!("{t}");
        }
        ComponentCmd::Install { id, version, yes } => {
            let config = core.config.read().await.clone();
            let loaded = crate::components::load(&config, false).await;
            let accepted = yes
                || match loaded.catalogue.components.get(&id).filter(|e| !e.notice.is_empty()) {
                    None => false,
                    Some(e) if json || !std::io::IsTerminal::is_terminal(&std::io::stdin()) => {
                        return Err(Stop::Usage(format!("{}: {}\npass --yes to accept it and install", e.name, e.notice)).into());
                    }
                    Some(e) => {
                        eprintln!("{}", e.notice.yellow());
                        if !confirm(&format!("install {}?", e.name)) {
                            return declined();
                        }
                        true
                    }
                };
            let mut p = progress_printer(json);
            let installed = core.component_install(&id, version.as_deref().unwrap_or(""), accepted, Some(&mut p)).await?;
            done(json, format!("{id} {installed} installed"), serde_json::json!({"id": id, "version": installed}))?;
        }
        ComponentCmd::Remove { id, version } => {
            core.component_remove(&id, &version).await?;
            done(json, format!("{id} {version} removed"), serde_json::json!({"id": id, "version": version}))?;
        }
        ComponentCmd::Uninstall { id } => {
            let gone = core.component_uninstall(&id).await?;
            done(json, format!("{id} uninstalled: {} removed", gone.join(", ")), serde_json::json!({"id": id, "removed": gone}))?;
        }
        ComponentCmd::Update { id } => {
            let mut p = progress_printer(json);
            let list = core.component_update(id.as_deref().unwrap_or(""), Some(&mut p)).await?;
            updated(json, &list)?;
        }
        ComponentCmd::Rollback { id } => {
            let now = core.component_rollback(&id).await?;
            let said = if now.is_empty() { format!("{id}: back on the system's build") } else { format!("{id}: back on {now}") };
            done(json, said, serde_json::json!({"id": id, "version": now}))?;
        }
        ComponentCmd::Use { id, build } => {
            core.component_use(&id, &build).await?;
            done(json, format!("{id}: {build}"), serde_json::json!({"id": id, "build": build}))?;
        }
    }
    Ok(())
}

/// On a terminal alone: elsewhere nobody reads it, and the next app says it.
fn say_withdrawn(core: &Core, json: bool) {
    if json || !std::io::IsTerminal::is_terminal(&std::io::stderr()) {
        return;
    }
    let rows = core.extension_untold();
    for i in &rows {
        eprintln!("{}", format!("{} was withdrawn from the registry and turned off: {}", s(i, "name"), s(i, "reason")).yellow());
    }
    core.extension_told(&rows.iter().map(|i| s(i, "id")).collect::<Vec<_>>());
}

async fn extension(core: Core, action: ExtensionCmd, json: bool) -> anyhow::Result<()> {
    match action {
        ExtensionCmd::Ls => {
            let v = core.extensions().await?;
            if json {
                return print_json(&v);
            }
            let error = s(&v["index"], "error");
            if !error.is_empty() {
                let stale = if v["index"]["stale"] == true { " (the list below is the last one seen)" } else { "" };
                eprintln!("{}", format!("index: {error}{stale}").yellow());
            }
            let mut t = table(&["Id", "Kind", "Name", "Version", ""]);
            for e in v["extensions"].as_array().cloned().unwrap_or_default() {
                let state = match (e["installed"].as_bool() == Some(true), s(&e, "update"), s(&e, "incompatible")) {
                    _ if !s(&e, "withdrawn").is_empty() => format!("withdrawn: {}", s(&e, "withdrawn")),
                    (true, update, _) if !update.is_empty() => format!("installed {} · update {update}", s(&e, "installed_version")),
                    (true, _, _) if s(&e, "origin") == "local" => format!("installed {} · local", s(&e, "installed_version")),
                    (true, _, _) if s(&e, "origin") == "unlisted" => format!("installed {} · unlisted", s(&e, "installed_version")),
                    (true, _, _) => format!("installed {}", s(&e, "installed_version")),
                    (false, _, why) if !why.is_empty() => why,
                    _ => String::new(),
                };
                t.add_row(vec![s(&e, "id"), s(&e, "kind"), s(&e, "name"), s(&e, "version"), state]);
            }
            println!("{t}");
            say_withdrawn(&core, json);
        }
        ExtensionCmd::Install { what, yes } => {
            let config = core.config.read().await.clone();
            let mut p = progress_printer(json);
            let origin = crate::extensions::resolve(&config, &what).await?;
            let staged = crate::extensions::prepare(origin, Some(&mut p), &std::sync::atomic::AtomicBool::new(false)).await?;
            let asks = !json && std::io::IsTerminal::is_terminal(&std::io::stdin());
            if !yes && !asks {
                return Err(Stop::Usage(format!("{}\npass --yes to accept it and install", staged.warning())).into());
            }
            eprintln!("{}", staged.warning().yellow());
            if !yes && !confirm(&format!("install {}?", staged.name)) {
                return declined();
            }
            let placed = core.extension_place(staged).await?;
            let (kind, id) = (s(&placed, "kind"), s(&placed, "id"));
            let on = if kind == "theme" { "Settings › Appearance picks it".into() } else { format!("universe {kind} enable {id} turns it on") };
            done(json, format!("{kind} {id} {} installed: {on}", s(&placed, "version")), &placed)?;
        }
        ExtensionCmd::Update { id, yes } => {
            let mut p = progress_printer(json);
            let asks = !json && std::io::IsTerminal::is_terminal(&std::io::stdin());
            let named = id.as_deref().unwrap_or("");
            let (mut done, mut waiting) = (Vec::new(), Vec::new());
            for update in core.extension_updates(named, Some(&mut p)).await? {
                let placed = match update.staged {
                    Err(e) => Err(e),
                    Ok(staged) => {
                        eprintln!("{}", staged.warning().yellow());
                        let was = &update.was;
                        if update.asks && !yes && !(asks && confirm(&format!("replace {} {} with {}?", was.name, was.version, staged.version))) {
                            waiting.push(crate::extensions::waiting(&staged));
                            continue;
                        }
                        core.extension_place(staged).await
                    }
                };
                match placed {
                    Ok(row) => done.push(row),
                    Err(e) if !named.is_empty() => return Err(e.into()),
                    Err(e) => done.push(crate::extensions::failed(&update.was, &e)),
                }
            }
            if waiting.is_empty() {
                updated(json, &done)?;
            } else {
                for u in &done {
                    item(json, s(u, "error").is_empty(), &format!("{} {}", s(u, "name"), s(u, "version")));
                }
                let failed = done.iter().any(|u| !s(u, "error").is_empty());
                let message = format!("{} left as installed: --yes accepts what changed", waiting.len());
                done.extend(waiting);
                outcome(json, !failed, message, &done)?;
            }
        }
        ExtensionCmd::Pack { folder, out, url, no_open } => {
            let packed = crate::extensions::pack(&folder, out.as_deref(), url.as_deref())?;
            if json {
                return print_json(&serde_json::to_value(&packed)?);
            }
            println!("{} {} {} packed:", packed.kind, packed.id, packed.version);
            packed.files.iter().for_each(|f| println!("   {}", f.display()));
            if !packed.left_out.is_empty() {
                println!("left out, hidden:");
                packed.left_out.iter().for_each(|f| println!("   {}", f.display()));
            }
            println!("\n1. Attach to a release tagged v{}:\n   {}", packed.version, packed.file.display());
            if !packed.screenshot.as_os_str().is_empty() {
                println!("   {}", packed.screenshot.display());
            }
            println!("2. Propose its entry ({}), after checking the address of the archive:\n   {}", packed.entry_file.display(), packed.submit_url);
            if !no_open && std::io::IsTerminal::is_terminal(&std::io::stdin()) {
                core.open_url(&packed.submit_url).await?;
            }
        }
        ExtensionCmd::Remove { id } => {
            core.extension_remove(&id).await?;
            done(json, format!("{id} removed"), serde_json::json!({"id": id}))?;
        }
    }
    Ok(())
}

/// `component update` and `extension update`: a line per build, then exit 1 when one of them failed.
fn updated(json: bool, list: &[Value]) -> anyhow::Result<()> {
    let failures = list.iter().filter(|u| !s(u, "error").is_empty()).count();
    for u in list {
        let error = s(u, "error");
        let tail = if error.is_empty() { String::new() } else { format!(": {error}") };
        item(json, error.is_empty(), &format!("{} {}{tail}", s(u, "name"), s(u, "version")));
    }
    let message = match (list.len(), failures) {
        (0, _) => "everything is current".to_string(),
        (_, 0) if !json => String::new(),
        (n, 0) => format!("{n} updated"),
        (n, f) => format!("{f} of {n} updates failed"),
    };
    outcome(json, failures == 0, message, list)
}

/// The answer on stdout as it comes; what the model is doing, and why it failed, on stderr.
async fn put_question(core: &Core, id: &str, ask: crate::ask::Ask, json: bool) -> anyhow::Result<()> {
    use std::io::Write;
    use tokio::signal::unix::{signal, SignalKind};
    let (mut int, mut term) = (signal(SignalKind::interrupt())?, signal(SignalKind::terminate())?);
    let tells = std::io::IsTerminal::is_terminal(&std::io::stderr());
    let mut show = |e: &serde_json::Value| {
        let text = |k: &str| e[k].as_str().unwrap_or_default();
        let mut out = std::io::stdout().lock();
        let _ = match text("event") {
            _ if json => writeln!(out, "{e}"),
            "delta" => write!(out, "{}", text("text")),
            "status" if tells => {
                eprintln!("{}", format!("{} {}", text("doing"), text("detail")).trim().dimmed());
                Ok(())
            }
            "sources" => {
                let _ = writeln!(out, "\n");
                e["sources"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .try_for_each(|s| writeln!(out, "- {}: {}", s["title"].as_str().unwrap_or_default(), s["url"].as_str().unwrap_or_default()))
            }
            "prompt" => {
                let picture = if text("picture").is_empty() { "none" } else { text("picture") };
                let web = if e["web_search"] == true { "on" } else { "off" };
                writeln!(
                    out,
                    "provider: {}\nmodel: {}\neffort: {}\nweb search: {web}\npicture: {picture}\n\n--- instructions ---\n{}\n\n--- text ---\n{}",
                    text("provider"),
                    text("model"),
                    text("effort"),
                    text("system"),
                    text("text")
                )
            }
            "done" if !ask.dry_run => writeln!(out),
            _ => Ok(()),
        };
        let _ = out.flush();
    };
    let last = {
        let answered = core.ask(id, &ask, &mut show);
        tokio::pin!(answered);
        loop {
            tokio::select! {
                // The question first: a signal has nothing to call off before it is put.
                biased;
                last = &mut answered => break last?,
                _ = int.recv() => {}
                _ = term.recv() => {}
            }
            core.ask_cancel(0);
        }
    };
    if last["event"] == "error" {
        let kind = last["kind"].as_str().unwrap_or_default();
        if !json {
            eprintln!("universe: {}", last["message"].as_str().unwrap_or(kind));
        }
        std::process::exit(if kind == "cancelled" { 130 } else { 1 });
    }
    Ok(())
}

async fn fill_screen(unit: &str, setting: bool) -> anyhow::Result<()> {
    let host = crate::host::Host::live(&crate::config::Config::load().unwrap_or_default());
    let cgroup = host.units.cgroup(unit).await.ok_or_else(|| anyhow::anyhow!("{unit} is not running"))?;
    crate::desktop::fill_screen(desktop_profile(), &cgroup, setting).await.map_err(|e| anyhow::anyhow!("{e}"))
}

async fn keep_awake(reason: &str) -> anyhow::Result<()> {
    let inhibitor = crate::desktop::inhibit_idle(reason).await.map_err(|e| anyhow::anyhow!("{e}"))?;
    tracing::info!("holding {}", inhibitor.held().join(", "));
    use tokio::signal::unix::{signal, SignalKind};
    let (mut int, mut term) = (signal(SignalKind::interrupt())?, signal(SignalKind::terminate())?);
    tokio::select! {
        _ = int.recv() => {}
        _ = term.recv() => {}
    }
    inhibitor.release().await;
    Ok(())
}

fn desktop_profile() -> crate::desktop::Profile {
    crate::desktop::detect(&crate::config::Config::load().unwrap_or_default())
}

fn nest_shot(path: &std::path::Path, overlays: bool) -> anyhow::Result<()> {
    const WAIT: std::time::Duration = std::time::Duration::from_secs(10);
    let nest = crate::nest::Nest::open()?;
    if let Some(dir) = path.parent().filter(|d| !d.as_os_str().is_empty()) {
        std::fs::create_dir_all(dir)?;
    }
    let shot = if overlays { crate::nest::Shot::AllRealLayers } else { crate::nest::Shot::BasePlane };
    let Some(saved) = nest.frame(path, shot, WAIT, || println!("{}", crate::screenshots::GRABBED))? else {
        anyhow::bail!("gamescope wrote no screenshot within {} s", WAIT.as_secs())
    };
    if !std::fs::metadata(&saved).is_ok_and(|m| m.len() > 0) {
        anyhow::bail!("gamescope wrote an empty screenshot");
    }
    println!("{}", saved.display());
    Ok(())
}

/// One candidate per line, `value<TAB>description`: Fish shows the description.
fn complete(what: &str) -> anyhow::Result<()> {
    match what {
        "runners" => {
            for r in crate::runners::RUNNERS {
                println!("{}\t{}", r.id, r.name);
            }
        }
        "games" => {
            let Ok(rd) = std::fs::read_dir(crate::paths::games_dir()) else { return Ok(()) };
            let mut games: Vec<(String, String)> = rd
                .flatten()
                .filter_map(|e| crate::game::Game::load(&e.path().join("game.toml")).ok())
                .filter(|g| g.removed_at.is_empty())
                .map(|g| (g.id, g.title))
                .collect();
            games.sort();
            for (id, title) in games {
                println!("{id}\t{title}");
            }
        }
        "families" => {
            for f in crate::controller::families() {
                println!("{}\t{}", f.id, f.name);
            }
            println!("*\tevery pad");
        }
        "buttons" => {
            let mut seen = std::collections::BTreeSet::new();
            for f in crate::controller::families() {
                for s in f.slots() {
                    if seen.insert(s.id) {
                        println!("{}\t{}", s.id, s.label);
                    }
                }
            }
        }
        "modules" | "sources" => {
            let config = crate::config::Config::load()?;
            let rows: Vec<(String, String)> = if what == "modules" {
                crate::modules::discover(&config).into_iter().map(|m| (m.id().into(), m.manifest.name)).collect()
            } else {
                crate::sources::discover(&config).into_iter().map(|m| (m.id().into(), m.name().into())).collect()
            };
            for (id, name) in rows {
                println!("{id}\t{name}");
            }
        }
        "outputs" => {
            for o in crate::sound::outputs().unwrap_or_default() {
                println!("{}\t{} · {}", o.id, o.label, o.device);
            }
        }
        other => anyhow::bail!("unknown completion set {other}"),
    }
    Ok(())
}

/// `--json` is `rows(Both, None)`, what `ui/universe_ui/fixtures/launch_keys.json` copies; the table lists the maps too.
fn launch_keys(json: bool) -> anyhow::Result<()> {
    use crate::launch_keys::{Kind, Scope, LAUNCH_KEYS};
    if json {
        return print_json(&crate::launch_keys::rows(Scope::Both, None));
    }
    let mut t = table(&["Key", "Type", "Default", "Scope", "Label"]);
    for k in LAUNCH_KEYS {
        let kind = match k.kind {
            Kind::Bool => "bool".to_string(),
            Kind::Toggle => crate::config::Toggle::CHOICES.join(" | "),
            Kind::Int { max: Some(m) } => format!("0..{m}"),
            Kind::Int { max: None } => "int".into(),
            Kind::Str => "string".into(),
            Kind::Path => "path".into(),
            Kind::Words => "shell words".into(),
            Kind::Enum(choices) => choices.join(" | "),
            Kind::Resolution => "auto | WxH".into(),
            Kind::Refresh => "auto | Hz".into(),
            Kind::Fps => "auto | none | fps".into(),
            Kind::Proton => "[proton] name".into(),
            Kind::Map => format!("{}.<name>", k.key),
        };
        let scope = match k.scope {
            Scope::Game => "game",
            Scope::Global => "global",
            Scope::Both => "game, global",
        };
        t.add_row(vec![Cell::new(format!("launch.{}", k.key)), Cell::new(kind), Cell::new(k.default), Cell::new(scope), Cell::new(k.label)]);
    }
    println!("{t}");
    Ok(())
}

/// `set`'s candidates: the launch keys unprefixed (a map as `env.`), then the other game keys.
fn game_keys() -> Vec<String> {
    use crate::launch_keys::{Kind, Scope, LAUNCH_KEYS};
    let mut keys: Vec<String> = LAUNCH_KEYS
        .iter()
        .filter(|k| k.scope != Scope::Global)
        .map(|k| if k.kind == Kind::Map { format!("{}.", k.key) } else { format!("{}=", k.key) })
        .collect();
    keys.extend(
        [
            "hide_cursor=",
            "hidden=",
            "favorite=",
            "tags=",
            "sort_title=",
            "platform=",
            "metadata.sgdb_id=",
            "metadata.gamesdb_id=",
            "metadata.steam_appid=",
            "version.pin=",
            "version.probe=",
            "version.switch_title_id=",
            "version.seen=",
            "version.seen_installed=",
            "version.final=",
            "capture.cursor=",
        ]
        .map(String::from),
    );
    keys
}

fn config_keys() -> Vec<String> {
    use crate::launch_keys::{Kind, Scope, LAUNCH_KEYS};
    let mut keys: Vec<String> = ["paths.games_root", "paths.prefixes_root", "paths.recordings_root"].map(String::from).to_vec();
    keys.extend(LAUNCH_KEYS.iter().filter(|k| k.scope != Scope::Game).map(|k| {
        if k.kind == Kind::Map {
            format!("launch.{}.", k.key)
        } else {
            format!("launch.{}", k.key)
        }
    }));
    keys.extend(
        [
            "runners.",
            "desktop.profile",
            "desktop.hide_cursor",
            "desktop.cursor_extension",
            "desktop.keep_awake",
            "desktop.whats_new",
            "keys.sgdb",
            "keys.sgdb_file",
            "keys.prefer_sgdb",
            "controller.enabled",
            "controller.hold_ms",
            "controller.volume_step",
            "controller.home_summons",
        ]
        .map(String::from),
    );
    keys
}

/// `(subcommand path, position of the positional counted from that subcommand, candidates)`.
const POSITIONALS: &[(&str, usize, &str)] = &[
    ("play", 1, "games"),
    ("add", 1, "FILES"),
    ("runner options", 1, "runners"),
    ("runner set", 1, "runners"),
    ("info", 1, "games"),
    ("set", 1, "games"),
    ("rm", 1, "games"),
    ("uninstall", 1, "games"),
    ("data", 1, "games"),
    ("data run", 1, "FILES"),
    ("storage trash", 1, "FILES"),
    ("saves list", 1, "games"),
    ("saves backup", 1, "games"),
    ("saves restore", 1, "games"),
    ("saves export", 1, "games"),
    ("saves export", 2, "FILES"),
    ("saves cloud", 1, "games"),
    ("sessions", 1, "games"),
    ("stats", 1, "games"),
    ("screenshots", 1, "games"),
    ("achievements", 1, "games"),
    ("output", 1, "outputs"),
    ("journal", 1, "games"),
    ("ask", 1, "games"),
    ("recordings", 1, "games"),
    ("update", 1, "games"),
    ("media", 1, "games all"),
    ("media set", 1, "SLOTS"),
    ("media set", 2, "FILES"),
    ("media unset", 1, "SLOTS"),
    ("media candidates", 1, "SLOTS"),
    ("media pin", 1, "steam gamesdb sgdb"),
    ("module enable", 1, "modules"),
    ("module disable", 1, "modules"),
    ("module settings", 1, "modules"),
    ("module settings", 2, "games"),
    ("module set", 1, "modules"),
    ("source enable", 1, "sources"),
    ("source disable", 1, "sources"),
    ("source settings", 1, "sources"),
    ("source settings", 2, "games"),
    ("source set", 1, "sources"),
    ("login", 1, "sources"),
    ("library", 1, "sources"),
    ("scan", 1, "sources"),
    ("config get", 1, "CONFIG_KEYS"),
    ("config set", 1, "CONFIG_KEYS"),
    ("controller bind", 1, "families"),
    ("controller bind", 2, "buttons"),
    ("controller bind", 3, "press hold"),
    ("controller bind", 4, "volume_up volume_down mute screenshot mangohud stop keys command"),
    ("controller unbind", 1, "families"),
    ("controller unbind", 2, "buttons"),
    ("controller unbind", 3, "press hold"),
    ("controller learn", 1, "families"),
    ("controller learn", 2, "buttons"),
    ("controller forget", 1, "families"),
    ("controller forget", 2, "buttons"),
];

fn generate(dir: &std::path::Path) -> anyhow::Result<()> {
    use clap::CommandFactory;
    let mut cmd = Cli::command().disable_help_subcommand(true);
    cmd.build();
    let hidden: Vec<String> = cmd.get_subcommands().filter(|c| c.is_hide_set()).map(|c| format!("{}\"", c.get_name())).collect();
    fn valued_options(cmd: &clap::Command, out: &mut Vec<String>) {
        for a in cmd.get_arguments() {
            if let (Some(l), true) = (a.get_long(), a.get_action().takes_values()) {
                out.push(format!("--{l}"));
            }
        }
        cmd.get_subcommands().for_each(|c| valued_options(c, out));
    }
    let mut valued = Vec::new();
    valued_options(&cmd, &mut valued);
    valued.sort();
    valued.dedup();

    let mut buf = Vec::new();
    clap_complete::generate(clap_complete::shells::Fish, &mut cmd, "universe", &mut buf);
    let generated = String::from_utf8(buf)?;
    // clap_complete lists hidden subcommands for Fish; it also knows nothing of positionals' values.
    let mut fish: String = generated.lines().filter(|l| !hidden.iter().any(|h| l.contains(h.as_str()))).map(|l| format!("{l}\n")).collect();
    fish.push_str("\n# positionals\n");
    fish.push_str("complete -c universe -f\n");
    fish.push_str("# `__universe_at 'media set' 2`: the cursor is on the 2nd positional after `media <name> set` (`2+`: the 2nd or later); options and their values are skipped\n");
    fish.push_str(&format!(
        concat!(
            "function __universe_at\n",
            "    set -l want (string split ' ' -- $argv[1])\n",
            "    set -l n (string trim -r -c + -- $argv[2])\n",
            "    set -l seen 0\n",
            "    set -l pos 0\n",
            "    set -l skip 0\n",
            "    for t in (commandline -opc)[2..]\n",
            "        if test $skip = 1; set skip 0; continue; end\n",
            "        if string match -q -- '-*' $t\n",
            "            contains -- $t {valued}; and set skip 1\n",
            "            continue\n",
            "        end\n",
            "        set -l next (math $seen + 1)\n",
            "        if test $seen -lt (count $want); and test \"$t\" = \"$want[$next]\"\n",
            "            set seen $next\n",
            "            set pos 0\n",
            "        else if test $seen = 0\n",
            "            return 1\n",
            "        else\n",
            "            set pos (math $pos + 1)\n",
            "        end\n",
            "    end\n",
            "    test $seen = (count $want); or return 1\n",
            "    if string match -q '*+' -- $argv[2]; test $pos -ge (math $n - 1); else; test $pos = (math $n - 1); end\n",
            "end\n",
        ),
        valued = valued.join(" ")
    ));
    for (path, n, what) in POSITIONALS {
        let cond = format!("__universe_at '{path}' {n}");
        match *what {
            "FILES" => fish.push_str(&format!("complete -c universe -n \"{cond}\" -F\n")),
            "CONFIG_KEYS" => fish.push_str(&format!("complete -c universe -n \"{cond}\" -f -a \"{}\"\n", config_keys().join(" "))),
            "SLOTS" => fish.push_str(&format!("complete -c universe -n \"{cond}\" -f -a \"{}\"\n", MEDIA_SLOTS.join(" "))),
            "games" | "sources" | "modules" | "families" | "buttons" | "runners" => {
                fish.push_str(&format!("complete -c universe -n \"{cond}\" -f -a \"(universe __complete {what})\"\n"))
            }
            "games all" => fish.push_str(&format!("complete -c universe -n \"{cond}\" -f -a \"(universe __complete games) all\"\n")),
            literal => fish.push_str(&format!("complete -c universe -n \"{cond}\" -f -a \"{literal}\"\n")),
        }
    }
    fish.push_str(&format!("complete -c universe -n \"__universe_at set 2+\" -f -a \"{}\"\n", game_keys().join(" ")));
    fish.push_str("complete -c universe -n \"__fish_seen_subcommand_from search install\" -l source -x -a \"(universe __complete sources)\"\n");
    fish.push_str("complete -c universe -n \"__fish_seen_subcommand_from add\" -s r -l runner -x -a \"(universe __complete runners)\"\n");
    fish.push_str("complete -c universe -n \"__fish_seen_subcommand_from module\" -l game -x -a \"(universe __complete games)\"\n");
    std::fs::create_dir_all(dir)?;
    std::fs::write(dir.join("universe.fish"), fish)?;
    for (shell, file) in [(clap_complete::Shell::Bash, "universe.bash"), (clap_complete::Shell::Zsh, "_universe")] {
        let mut buf = Vec::new();
        clap_complete::generate(shell, &mut cmd, "universe", &mut buf);
        std::fs::write(dir.join(file), buf)?;
    }

    let man = dir.join("man");
    std::fs::create_dir_all(&man)?;
    clap_mangen::generate_to(cmd, &man)?;
    Ok(())
}

fn generate_markdown(dir: &std::path::Path) -> anyhow::Result<()> {
    use clap::CommandFactory;
    let mut cmd = Cli::command().disable_help_subcommand(true);
    cmd.build();
    std::fs::create_dir_all(dir)?;
    let mut top = String::new();
    markdown_command(&cmd, 1, true, &mut top);
    std::fs::write(dir.join("universe.md"), top)?;
    for sub in cmd.get_subcommands().filter(|c| !c.is_hide_set()) {
        let mut page = String::new();
        markdown_command(sub, 1, false, &mut page);
        std::fs::write(dir.join(format!("{}.md", sub.get_name())), page)?;
    }
    Ok(())
}

fn markdown_command(cmd: &clap::Command, level: usize, top: bool, out: &mut String) {
    let path = cmd.get_bin_name().unwrap_or(cmd.get_name());
    out.push_str(&format!("{} {path}\n\n", "#".repeat(level)));
    if let Some(about) = cmd.get_long_about().or(cmd.get_about()) {
        out.push_str(&format!("{}\n\n", markdown_escape(&about.to_string())));
    }
    let aliases: Vec<&str> = cmd.get_visible_aliases().collect();
    if !aliases.is_empty() {
        out.push_str(&format!("Also `{}`.\n\n", aliases.join("`, `")));
    }
    out.push_str(&format!("```text\n{}\n```\n\n", cmd.clone().render_usage().to_string().trim()));
    let args: Vec<&clap::Arg> =
        cmd.get_arguments().filter(|a| !a.is_hide_set() && !matches!(a.get_id().as_str(), "help" | "version") && (top || !a.is_global_set())).collect();
    let mut list = |title: &str, args: Vec<&&clap::Arg>| {
        if args.is_empty() {
            return;
        }
        out.push_str(&format!("{} {title}\n\n", "#".repeat(level + 1)));
        for a in args {
            let mut said: Vec<String> = a.get_long_help().or(a.get_help()).map(|h| markdown_escape(h.to_string().trim_end_matches('.'))).into_iter().collect();
            if a.get_action().takes_values() {
                let values: Vec<String> = a.get_possible_values().iter().filter(|v| !v.is_hide_set()).map(|v| v.get_name().to_string()).collect();
                if !values.is_empty() {
                    said.push(format!("One of `{}`", values.join("`, `")));
                }
                let defaults: Vec<String> = a.get_default_values().iter().map(|v| v.to_string_lossy().into_owned()).filter(|v| !v.is_empty()).collect();
                if !defaults.is_empty() {
                    said.push(format!("Default `{}`", defaults.join(" ")));
                }
            }
            out.push_str(&format!("- `{}`", markdown_arg(a)));
            if !said.is_empty() {
                out.push_str(&format!(": {}.", said.join(". ")));
            }
            out.push('\n');
        }
        out.push('\n');
    };
    list("Arguments", args.iter().filter(|a| a.is_positional()).collect());
    list("Options", args.iter().filter(|a| !a.is_positional()).collect());
    if top {
        out.push_str(&format!("{} Commands\n\n", "#".repeat(level + 1)));
        for sub in cmd.get_subcommands().filter(|c| !c.is_hide_set()) {
            let about = sub.get_about().map(|a| markdown_escape(&a.to_string())).unwrap_or_default();
            out.push_str(&format!("- `{}`: {about}\n", sub.get_name()));
        }
        out.push('\n');
    }
    if let Some(after) = cmd.get_after_long_help().or(cmd.get_after_help()) {
        out.push_str(&format!("```text\n{}\n```\n\n", after.to_string().trim()));
    }
    if !top {
        for sub in cmd.get_subcommands().filter(|c| !c.is_hide_set()) {
            markdown_command(sub, level + 1, false, out);
        }
    }
}

fn markdown_arg(a: &clap::Arg) -> String {
    let names = a.get_value_names().map(|n| n.iter().map(|n| n.to_string()).collect::<Vec<_>>()).unwrap_or_else(|| vec![a.get_id().as_str().to_uppercase()]);
    let many = if matches!(a.get_action(), clap::ArgAction::Append) || a.get_num_args().is_some_and(|n| n.max_values() > 1) { "..." } else { "" };
    if a.is_positional() {
        let name = names.join(" ");
        return if a.is_required_set() { format!("<{name}>{many}") } else { format!("[{name}]{many}") };
    }
    let value = format!("{}{many}", names.iter().map(|n| format!("<{n}>")).collect::<Vec<_>>().join(" "));
    let flag = match (a.get_short(), a.get_long()) {
        (Some(s), Some(l)) => format!("-{s}, --{l}"),
        (Some(s), None) => format!("-{s}"),
        (None, Some(l)) => format!("--{l}"),
        (None, None) => a.get_id().to_string(),
    };
    if a.get_action().takes_values() {
        format!("{flag} {value}")
    } else {
        flag
    }
}

// Backtick spans stay as they are; elsewhere `<id>` would read as an HTML tag and `*` or `_` as emphasis.
fn markdown_escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for (i, part) in text.split('`').enumerate() {
        if i > 0 {
            out.push('`');
        }
        if i % 2 == 1 {
            out.push_str(part);
            continue;
        }
        for c in part.chars() {
            if matches!(c, '\\' | '*' | '_' | '[' | ']' | '<' | '>' | '|') {
                out.push('\\');
            }
            out.push(c);
        }
    }
    out
}

fn keeps_old_path(owner: &str, from: &str) -> Option<String> {
    let who = match owner {
        "lutris" => "Lutris",
        "elsewhere" => "Any other launcher using it",
        _ => return None,
    };
    Some(format!("{who} keeps pointing at the old path, {from}."))
}

fn files_text(n: usize) -> String {
    if n == 1 {
        "1 file".into()
    } else {
        format!("{n} files")
    }
}

fn cloud_text(cloud: &Value) -> String {
    let s = |k: &str| cloud[k].as_str().unwrap_or_default().to_string();
    let state = match s("state").as_str() {
        "" => "never synced".to_string(),
        "synced" => format!("synced {}", s("at")),
        other => other.to_string(),
    };
    let off = if cloud["enabled"].as_bool() == Some(true) { "" } else { " (off: sessions do not sync)" };
    let message = if s("message").is_empty() { String::new() } else { format!(": {}", s("message")) };
    format!("{state}{off}{message}")
}

fn backup_text(done: &crate::saves::Outcome) -> String {
    match done.change.as_str() {
        "same" => "unchanged since the last backup".into(),
        "none" => "no saves found".into(),
        _ => format!("backed up, {} ({})", files_text(done.files.len()), human_size(done.bytes)),
    }
}

fn size_of(v: &Value) -> String {
    human_size(v["bytes"].as_u64().unwrap_or(0))
}

fn print_data(d: &Value) {
    println!("{}  {}  {}", s(d, "title").bold(), s(d, "id").dimmed(), format!("total {}", human_size(d["total"].as_u64().unwrap_or(0))).dimmed());
    let line = |label: &str, v: &Value, extra: String| {
        if v.is_null() {
            return;
        }
        let missing = if v["exists"] == false { " (missing)".dimmed().to_string() } else { String::new() };
        println!("  {label:<11} {:>8}  {}{missing}{extra}", size_of(v), s(v, "path"));
    };
    line("install", &d["install"], format!("  {}", s(&d["install"], "owner").dimmed()));
    let p = &d["prefix"];
    let shared = joined(&p["shared_with"], ", ");
    let shared = if shared.is_empty() { String::new() } else { format!(" · shared with {shared}") };
    line("prefix", p, format!("  {}", format!("{}{shared}", s(p, "owner")).dimmed()));
    let saves = &d["saves"];
    let backups = saves["backups"].as_array().map(Vec::len).unwrap_or(0);
    let engine = match s(saves, "engine").as_str() {
        "" => format!("every game's saves: {}", s(saves, "folder")),
        _ if !s(saves, "error").is_empty() => s(saves, "error"),
        _ => format!("{} · {}", files_text(saves["files"].as_array().map(Vec::len).unwrap_or(0)), size_of(saves)),
    };
    println!(
        "  {:<11} {:>8}  {}  {}",
        "saves",
        human_size(saves["backups_bytes"].as_u64().unwrap_or(0)),
        s(saves, "dir"),
        format!("{backups} backups · {engine}").dimmed()
    );
    let parts = &d["universe"]["parts"];
    let parts: Vec<String> =
        ["media", "screenshots", "journal", "sessions"].iter().map(|k| format!("{k} {}", human_size(parts[k].as_u64().unwrap_or(0)))).collect();
    line("universe", &d["universe"], format!("  {}", parts.join(" · ").dimmed()));
    line("recordings", &d["recordings"], if d["recordings"]["archived"] == true { format!("  {}", "archived".dimmed()) } else { String::new() });
    line("logs", &d["logs"], String::new());
}

fn print_saves(saves: &Value, loc: &Locale) {
    if !s(saves, "error").is_empty() {
        println!("{}", s(saves, "error").yellow());
    }
    if s(saves, "engine").is_empty() {
        println!("every game's saves are in {}: no backup of this one alone", s(saves, "folder"));
    }
    if !s(saves, "name").is_empty() {
        println!("ludusavi knows it as {}", s(saves, "name").bold());
    }
    let mut t = table(&["Save", "Size"]);
    for f in saves["files"].as_array().into_iter().flatten() {
        t.add_row(vec![s(f, "path"), size_of(f)]);
    }
    println!("{t}");
    let mut t = table(&["Backup", "When", "Size"]);
    for b in saves["backups"].as_array().into_iter().flatten() {
        t.add_row(vec![s(b, "id"), when(&s(b, "when"), loc), size_of(b)]);
    }
    println!("{t}");
    println!("{}", format!("kept in {} · the last {} · after each session: {}", s(saves, "dir"), saves["keep"], flag(&saves["auto"])).dimmed());
    if saves["cloud"].is_object() {
        println!("cloud saves: {}", cloud_text(&saves["cloud"]));
    }
}

fn print_storage(st: &Value) {
    let mut t = table(&["Folder", "Path", "Used", "Free"]);
    for r in st["roots"].as_array().into_iter().flatten() {
        let free = r["free"].as_u64().unwrap_or(0);
        t.add_row(vec![s(r, "id"), s(r, "path"), size_of(r), if free > 0 { human_size(free) } else { String::new() }]);
    }
    println!("{t}");
    let mut t = table(&["Game", "Total", "Install", "Prefix", "Saves", "Universe", "Recordings"]);
    for g in st["games"].as_array().into_iter().flatten() {
        let part = |k: &str| human_size(g[k].as_u64().unwrap_or(0));
        t.add_row(vec![s(g, "id"), size_of(g), part("install"), part("prefix"), part("saves"), part("universe"), part("recordings")]);
    }
    println!("{t}");
    let leftovers = st["leftovers"].as_array().cloned().unwrap_or_default();
    if leftovers.is_empty() {
        println!("no leftovers");
        return;
    }
    let mut t = table(&["Leftover", "Path", "Size", "Game"]);
    for l in &leftovers {
        t.add_row(vec![s(l, "kind"), s(l, "path"), size_of(l), s(l, "title")]);
    }
    println!("{t}");
    println!(
        "{}",
        format!("{} in leftovers: `universe storage trash <path>` puts one in the trash", human_size(st["leftover_bytes"].as_u64().unwrap_or(0))).dimmed()
    );
}

fn human_size(bytes: u64) -> String {
    match bytes {
        b if b >= 1_000_000_000 => format!("{:.1} GB", b as f64 / 1e9),
        b if b >= 1_000_000 => format!("{:.0} MB", b as f64 / 1e6),
        b => format!("{:.0} kB", b as f64 / 1e3),
    }
}

fn flag(v: &Value) -> String {
    match v.as_bool() {
        Some(true) => "✓".into(),
        Some(false) => "".into(),
        None => "?".into(),
    }
}

fn print_recap(r: &crate::stats::Recap, one: bool, loc: &Locale) {
    let mut head = format!("{} to {}: {}", r.start, r.end, fmt_duration(r.total_s));
    if r.undated_s > 0 {
        head += &format!(" ({} with no date)", fmt_duration(r.undated_s));
    }
    head += &format!(", {} days, {} sessions", r.days_played, r.sessions);
    if !one {
        head += &format!(", {} games", r.games_played);
    }
    println!("{}", head.bold());
    let most = r.buckets.iter().map(|b| b.seconds).max().unwrap_or(0).max(1);
    let monthly = matches!(r.period.as_str(), "year" | "all");
    for b in &r.buckets {
        let label = chrono::NaiveDate::parse_from_str(&b.start, "%Y-%m-%d")
            .map(|d| d.format(if monthly { "%Y-%m" } else { "%a %d" }).to_string())
            .unwrap_or_else(|_| b.start.clone());
        let bar = "█".repeat((b.seconds * 30).div_ceil(most) as usize);
        println!("  {label:<7} {bar:<30} {}", if b.seconds > 0 { fmt_duration(b.seconds) } else { String::new() });
    }
    if one {
        if let Some(g) = r.games.first() {
            let rec = &g.record;
            let date = |t: &Option<String>| t.as_deref().map(|t| when(t, loc)).unwrap_or_else(|| "-".into());
            println!("{}", g.title.bold());
            for (k, v) in [
                ("Total", fmt_duration(rec.total_s)),
                ("Sessions", rec.sessions.to_string()),
                ("Average", fmt_duration(rec.average_s)),
                ("Longest", fmt_duration(rec.longest_s)),
                ("First played", date(&rec.first_played)),
                ("Last played", date(&rec.last_played)),
            ] {
                println!("  {k:<13} {v}");
            }
        }
        return;
    }
    let mut t = table(&["#", "Game", "Time", "Sessions", "Days"]);
    for (i, g) in r.games.iter().enumerate() {
        t.add_row(vec![(i + 1).to_string(), g.title.clone(), fmt_duration(g.seconds), g.sessions.to_string(), g.days_played.to_string()]);
    }
    println!("{t}");
}

fn fmt_duration(secs: u64) -> String {
    let (h, m) = (secs / 3600, (secs % 3600) / 60);
    if h > 0 {
        format!("{h}h{m:02}")
    } else if m > 0 {
        format!("{m}m")
    } else {
        format!("{secs}s")
    }
}

/// The same failure with a way out added to its words.
fn hinted(e: crate::Error, hint: &str) -> crate::Error {
    use crate::Error::*;
    let m = format!("{}; {hint}", e.message());
    match e {
        NotFound(_) => NotFound(m),
        Ambiguous(_) => Ambiguous(m),
        Busy(_) => Busy(m),
        Invalid(_) => Invalid(m),
        Unavailable(_) => Unavailable(m),
        Io(_) => Io(m),
    }
}

async fn enabled_source(core: &Core, source: Option<String>) -> anyhow::Result<String> {
    if let Some(s) = source {
        return Ok(s);
    }
    let active = core.active_source_ids().await;
    match active.as_slice() {
        [only] => Ok(only.clone()),
        [] => Err(crate::Error::Unavailable("no source is enabled (universe source enable <id>)".into()).into()),
        _ => Err(crate::Error::Ambiguous(format!("{} are enabled: name the source", active.join(", "))).into()),
    }
}

async fn pick(core: &Core, name: &str) -> anyhow::Result<String> {
    let ids = core.resolve(name).await;
    match ids.len() {
        0 => Err(crate::Error::NotFound(format!("no game matches '{name}'")).into()),
        1 => Ok(ids[0].clone()),
        _ => {
            if JSON.get() == Some(&true) || !std::io::IsTerminal::is_terminal(&std::io::stdin()) {
                return Err(crate::Error::Ambiguous(format!("'{name}' is ambiguous: {}", ids.join(", "))).into());
            }
            for (i, id) in ids.iter().enumerate() {
                println!("  {} {id}", i + 1);
            }
            let n: usize = ask(&format!("which one? [1-{}]", ids.len())).parse().unwrap_or(0);
            ids.get(n.wrapping_sub(1)).cloned().ok_or_else(|| anyhow::anyhow!("no choice"))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::NoEcho;

    fn echoes(fd: libc::c_int) -> bool {
        // SAFETY: an all-zero termios is a valid value for tcgetattr to fill.
        let mut t: libc::termios = unsafe { std::mem::zeroed() };
        // SAFETY: `fd` is an open terminal.
        assert_eq!(unsafe { libc::tcgetattr(fd, &mut t) }, 0);
        t.c_lflag & libc::ECHO != 0
    }

    #[test]
    fn a_password_prompt_puts_the_echo_back_when_it_ends_early() {
        let (mut primary, mut terminal) = (0, 0);
        // SAFETY: openpty fills both descriptors; no name, settings or size is asked for.
        assert_eq!(unsafe { libc::openpty(&mut primary, &mut terminal, std::ptr::null_mut(), std::ptr::null(), std::ptr::null()) }, 0);
        assert!(echoes(terminal));
        let quiet = NoEcho::on(terminal, false).expect("a pty is a terminal");
        assert!(!echoes(terminal));
        drop(quiet);
        assert!(echoes(terminal), "an error or a panic drops the guard on its way out");
        assert!(NoEcho::on(-1, false).is_none());
        // SAFETY: both descriptors are this test's.
        unsafe {
            libc::close(primary);
            libc::close(terminal);
        }
    }
}
