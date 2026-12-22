//! The ear: a question recorded through PipeWire while the player speaks, then read whole by one `parakeet-cli` run, so
//! the model is in memory only for it. Speech stays on the machine.

use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

use serde::Serialize;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::process::{Child, Command};
use unicode_normalization::UnicodeNormalization;

use crate::core::{Core, Progress};
use crate::{components, paths, runners, sound, Error, Result};

const ENGINE: &str = "parakeet";
const MODEL: &str = "parakeet-model";
const PROGRAM: &str = "parakeet-cli";
const RATE: u32 = 16_000;
/// Samples per level told: 50 ms.
const WINDOW: usize = RATE as usize / 20;
const LONGEST: Duration = Duration::from_secs(30);
const NO_AUDIO: Duration = Duration::from_secs(3);
const DRAIN: Duration = Duration::from_secs(1);
const READING: Duration = Duration::from_secs(60);
/// RMS of the loudest window under which nobody spoke: -50 dBFS.
const SPOKEN: f64 = 0.0032 * 32768.0;

/// What `listen` tells, in order; `Done` or `Error` ends every call, once.
#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(tag = "event", rename_all = "snake_case")]
pub enum Heard {
    /// The microphone's audio is coming in.
    Listening {
        input: String,
    },
    Level {
        level: f64,
    },
    Transcribing,
    Done {
        text: String,
    },
    Error {
        kind: Failure,
        message: String,
    },
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Failure {
    NoModel,
    NoMicrophone,
    MicrophoneLost,
    Silence,
    Cancelled,
    Failed,
}

#[derive(Debug, Clone, Serialize)]
pub struct Ready {
    pub ready: bool,
    /// Bytes still to download.
    pub size: u64,
}

/// The `listen` under way, for the calls that end it.
#[derive(Default)]
pub(crate) struct Ear {
    stop: tokio::sync::Notify,
    cancel: AtomicBool,
}

struct Fail(Failure, String);

fn failed(e: impl std::fmt::Display) -> Fail {
    Fail(Failure::Failed, e.to_string())
}

fn cancelled() -> Fail {
    Fail(Failure::Cancelled, "cancelled".into())
}

/// A child in a process group of its own, the whole group killed with it: the engine can sit behind a wrapper.
struct Group(Child);

impl Group {
    fn spawn(command: &mut Command) -> std::io::Result<Group> {
        command.stdout(Stdio::piped()).stderr(Stdio::piped()).process_group(0).kill_on_drop(true).spawn().map(Group)
    }

    fn signal(&self, signal: libc::c_int) {
        if let Some(pid) = self.0.id() {
            // SAFETY: kill(2) on the process group of a child not yet reaped.
            unsafe { libc::kill(-(pid as libc::pid_t), signal) };
        }
    }
}

impl Drop for Group {
    fn drop(&mut self) {
        self.signal(libc::SIGKILL);
    }
}

fn engine() -> Option<PathBuf> {
    runners::on_path(PROGRAM)
}

fn model() -> Option<PathBuf> {
    let build = components::find_build(MODEL, "")?;
    let path = build.program_path();
    // The model is the download itself: one cut short is none.
    std::fs::metadata(&path).is_ok_and(|m| m.is_file() && (build.size == 0 || m.len() == build.size)).then_some(path)
}

/// Whether the model's bytes are no longer the ones downloaded.
fn damaged(build: &components::Installed) -> bool {
    use sha2::Digest;
    let mut hasher = sha2::Sha256::new();
    let read = std::fs::File::open(build.program_path()).and_then(|mut file| {
        let mut chunk = vec![0; 1 << 20];
        loop {
            match std::io::Read::read(&mut file, &mut chunk)? {
                0 => return Ok(()),
                n => hasher.update(&chunk[..n]),
            }
        }
    });
    let digest: String = hasher.finalize().iter().map(|b| format!("{b:02x}")).collect();
    read.is_err() || !digest.eq_ignore_ascii_case(build.sha256.trim())
}

/// Where the samples of a `pw-record -` stream start and whether they are big-endian: it writes AU, WAV or nothing
/// ahead of them, as its PipeWire was built. `None` while the header is incomplete.
fn samples_start(bytes: &[u8]) -> Option<(usize, bool)> {
    match bytes.get(..4)? {
        b".snd" => Some((u32::from_be_bytes(bytes.get(4..8)?.try_into().ok()?) as usize, true)),
        b"dns." => Some((u32::from_le_bytes(bytes.get(4..8)?.try_into().ok()?) as usize, false)),
        b"RIFF" => bytes.windows(4).position(|w| w == b"data").map(|i| (i + 8, false)),
        _ => Some((0, false)),
    }
}

fn samples(bytes: &[u8], big_endian: bool) -> Vec<i16> {
    let read = if big_endian { i16::from_be_bytes } else { i16::from_le_bytes };
    bytes.as_chunks::<2>().0.iter().map(|b| read(*b)).collect()
}

fn rms(window: &[i16]) -> f64 {
    (window.iter().map(|&s| f64::from(s) * f64::from(s)).sum::<f64>() / window.len().max(1) as f64).sqrt()
}

/// 0 at -60 dBFS and under, 1 at full scale.
fn level(rms: f64) -> f64 {
    ((20.0 * (rms / 32768.0).max(1e-6).log10() + 60.0) / 60.0).clamp(0.0, 1.0)
}

fn wav(samples: &[i16]) -> Vec<u8> {
    let data = samples.len() as u32 * 2;
    let mut out = Vec::with_capacity(44 + data as usize);
    out.extend(b"RIFF");
    out.extend((36 + data).to_le_bytes());
    out.extend(b"WAVEfmt ");
    out.extend(16u32.to_le_bytes());
    out.extend(1u16.to_le_bytes());
    out.extend(1u16.to_le_bytes());
    out.extend(RATE.to_le_bytes());
    out.extend((RATE * 2).to_le_bytes());
    out.extend(2u16.to_le_bytes());
    out.extend(16u16.to_le_bytes());
    out.extend(b"data");
    out.extend(data.to_le_bytes());
    out.extend(samples.iter().flat_map(|s| s.to_le_bytes()));
    out
}

fn last_line(bytes: &[u8]) -> String {
    String::from_utf8_lossy(bytes).lines().rev().map(str::trim).find(|l| !l.is_empty()).unwrap_or_default().to_owned()
}

/// The loader's words for a library or a glibc the downloaded engine lacks.
fn engine_failure(said: &str) -> String {
    let line = last_line(said.as_bytes());
    match said.contains("error while loading shared libraries") || said.contains("GLIBC") {
        true => format!("the speech engine cannot run here, it needs libgomp, libstdc++ and glibc 2.34: {line}"),
        false => format!("the speech engine failed: {line}"),
    }
}

async fn record(ear: &Ear, mic: &sound::Input, on_event: &mut (dyn FnMut(&Heard) + Send)) -> std::result::Result<Vec<i16>, Fail> {
    let mut command = Command::new("pw-record");
    command.args(["--rate", &RATE.to_string(), "--channels", "1", "--format", "s16", "-"]).stdin(Stdio::null());
    // PipeWire 0.3.48 (Ubuntu 22.04) has no -P and no --target by name. Without dont-reconnect, a gone source is swapped for another.
    let name = serde_json::Value::from(mic.id.as_str());
    command.env("PIPEWIRE_PROPS", format!("{{ node.target = {name} target.object = {name} node.dont-reconnect = true }}"));
    let mut recorder = Group::spawn(&mut command).map_err(|e| failed(format!("pw-record: {e}")))?;
    let mut out = recorder.0.stdout.take().ok_or_else(|| failed("pw-record: no output"))?;

    let (mut bytes, mut chunk) = (Vec::new(), [0u8; 4096]);
    let (mut start, mut told, mut stopped) = (None, 0usize, false);
    let longest = tokio::time::sleep(LONGEST);
    let quiet = tokio::time::sleep(NO_AUDIO);
    tokio::pin!(longest, quiet);
    loop {
        let stop = tokio::select! {
            biased;
            () = crate::called_off(&ear.cancel) => return Err(cancelled()),
            () = ear.stop.notified(), if !stopped => true,
            () = &mut longest, if !stopped => true,
            n = out.read(&mut chunk) => {
                let n = n.map_err(|e| failed(format!("pw-record: {e}")))?;
                if n == 0 {
                    break;
                }
                bytes.extend_from_slice(&chunk[..n]);
                if !stopped {
                    quiet.as_mut().reset(tokio::time::Instant::now() + NO_AUDIO);
                }
                false
            }
            () = &mut quiet => break,
        };
        if stop {
            stopped = true;
            recorder.signal(libc::SIGINT);
            quiet.as_mut().reset(tokio::time::Instant::now() + DRAIN);
        }
        if start.is_none() {
            start = samples_start(&bytes).filter(|(at, _)| bytes.len() >= at + 2);
            if start.is_some() {
                on_event(&Heard::Listening { input: mic.label.clone() });
            }
        }
        if let Some((at, big_endian)) = start {
            while bytes.len() >= at + (told + WINDOW) * 2 {
                let window = samples(&bytes[at + told * 2..at + (told + WINDOW) * 2], big_endian);
                on_event(&Heard::Level { level: (level(rms(&window)) * 1000.0).round() / 1000.0 });
                told += WINDOW;
            }
        }
    }
    let heard = start.map_or_else(Vec::new, |(at, big_endian)| samples(&bytes[at..], big_endian));
    if !stopped {
        recorder.signal(libc::SIGKILL);
        let mut said = Vec::new();
        if let Some(mut err) = recorder.0.stderr.take() {
            let _ = tokio::time::timeout(DRAIN, err.read_to_end(&mut said)).await;
        }
        let why = Some(last_line(&said)).filter(|s| !s.is_empty()).unwrap_or_else(|| "no audio came".into());
        return Err(match heard.is_empty() {
            true => Fail(Failure::NoMicrophone, format!("{} could not be recorded: {why}", mic.label)),
            false => Fail(Failure::MicrophoneLost, format!("{} stopped while recording: {why}", mic.label)),
        });
    }
    Ok(heard)
}

async fn read(ear: &Ear, mut engine: Group, speech: &[i16]) -> std::result::Result<String, Fail> {
    let (Some(mut stdin), Some(mut stdout), Some(mut stderr)) = (engine.0.stdin.take(), engine.0.stdout.take(), engine.0.stderr.take()) else {
        return Err(failed("parakeet-cli: no pipes"));
    };
    let audio = wav(speech);
    let run = async {
        let (mut text, mut said) = (Vec::new(), Vec::new());
        // An engine that died reads nothing: its status tells.
        let feed = async move {
            let _ = stdin.write_all(&audio).await;
        };
        let (_, a, b) = tokio::join!(feed, stdout.read_to_end(&mut text), stderr.read_to_end(&mut said));
        a.and(b)?;
        Ok::<_, std::io::Error>((engine.0.wait().await?, text, said))
    };
    tokio::select! {
        biased;
        () = crate::called_off(&ear.cancel) => Err(cancelled()),
        done = tokio::time::timeout(READING, run) => {
            let (status, text, said) = done.map_err(|_| failed("the speech engine took too long"))?.map_err(failed)?;
            if !status.success() {
                return Err(Fail(Failure::Failed, engine_failure(&String::from_utf8_lossy(&said))));
            }
            Ok(String::from_utf8_lossy(&text).split_whitespace().collect::<Vec<_>>().join(" "))
        }
    }
}

/// Lowercase, accents and punctuation gone.
fn fold(s: &str) -> Vec<char> {
    s.to_lowercase().nfd().filter(|c| c.is_alphanumeric() && !unicode_normalization::char::is_combining_mark(*c)).collect()
}

fn distance(a: &[char], b: &[char]) -> usize {
    let mut row: Vec<usize> = (0..=b.len()).collect();
    for (i, x) in a.iter().enumerate() {
        let mut diagonal = std::mem::replace(&mut row[0], i + 1);
        for (j, y) in b.iter().enumerate() {
            let next = (row[j + 1] + 1).min(row[j] + 1).min(diagonal + usize::from(x != y));
            diagonal = std::mem::replace(&mut row[j + 1], next);
        }
    }
    row[b.len()]
}

/// `text` with each run of words close to one of `names` written as that name. Close is an edit distance of a quarter of
/// the name at most, from the same first letter: looser, everyday words turn into names.
fn correct(text: &str, names: &[Name]) -> String {
    let words: Vec<&str> = text.split_whitespace().collect();
    let mut found: Vec<(usize, usize, usize, usize, &str)> = Vec::new();
    for Name { text: name, loose } in names {
        let target = fold(name);
        if target.len() < 5 {
            continue;
        }
        for start in 0..words.len() {
            for end in start + 1..=words.len().min(start + name.split_whitespace().count() + 1) {
                let got = fold(&words[start..end].concat());
                let off = distance(&got, &target);
                if off <= target.len() / 4 && (off == 0 || target.len() >= *loose) && got.first() == target.first() {
                    // Closest first, then the longest name.
                    found.push((off * 1000 / target.len(), usize::MAX - target.len(), start, end, name));
                }
            }
        }
    }
    found.sort();
    let mut out: Vec<Option<String>> = words.iter().map(|w| Some((*w).to_owned())).collect();
    let mut taken = vec![false; words.len()];
    for (_, _, start, end, name) in found {
        if taken[start..end].iter().any(|&t| t) {
            continue;
        }
        taken[start..end].fill(true);
        let head: String = words[start].chars().take_while(|c| !c.is_alphanumeric()).collect();
        let mut tail: Vec<char> = words[end - 1].chars().rev().take_while(|c| !c.is_alphanumeric()).collect();
        tail.reverse();
        out[start] = Some(format!("{head}{name}{}", tail.into_iter().collect::<String>()));
        out[start + 1..end].fill(None);
    }
    out.into_iter().flatten().collect::<Vec<_>>().join(" ")
}

struct Name {
    text: String,
    /// Folded length from which a word with other letters is read as this name.
    loose: usize,
}

/// The names a question about the game may hold: its title and the parts of it, then those the journal's memory keeps,
/// each capitalised word of a long one on its own too, as a player says « Genichiro » for « Genichiro Ashina ».
fn names(title: &str, memory: &Path) -> Vec<Name> {
    let name = |text: &str, loose| Name { text: text.trim().to_owned(), loose };
    // Under six letters a title is one letter from everyday words: « hates » is not « Hades ».
    let mut out: Vec<Name> = std::iter::once(title).chain(title.split([':', '–'])).map(|s| name(s, 6)).collect();
    let memory: serde_json::Value = std::fs::read_to_string(memory).ok().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
    for kind in ["characters", "places", "bosses"] {
        for entity in memory["entities"][kind].as_array().into_iter().flatten().filter_map(|n| n.as_str()) {
            // The memory holds hundreds: under seven letters, "place" would be read as "Palace".
            out.push(name(entity, 7));
            if entity.contains(' ') {
                out.extend(entity.split_whitespace().filter(|w| w.starts_with(char::is_uppercase) && w.chars().count() >= 5).map(|w| name(w, 7)));
            }
        }
    }
    out.retain(|n| !n.text.is_empty());
    out.sort_by(|a, b| (&a.text, a.loose).cmp(&(&b.text, b.loose)));
    out.dedup_by(|a, b| a.text == b.text);
    out
}

impl Core {
    /// Records `input` (else `voice.input`, else the default) until `listen_stop`, 30 s at most, then reads it. `game`
    /// lends its names to the text: the running one when empty. A new call cancels the one under way.
    pub async fn listen(&self, input: &str, game: &str, mut on_event: impl FnMut(&Heard) + Send) -> Result<Heard> {
        let ear = Arc::new(Ear::default());
        if let Some(old) = self.ear.lock().unwrap().replace(ear.clone()) {
            old.cancel.store(true, Ordering::Relaxed);
        }
        let heard = self.hear(&ear, input, game, &mut on_event).await;
        let mut current = self.ear.lock().unwrap();
        if current.as_ref().is_some_and(|c| Arc::ptr_eq(c, &ear)) {
            *current = None;
        }
        drop(current);
        let last = match heard? {
            Ok(text) => Heard::Done { text },
            Err(Fail(kind, message)) => Heard::Error { kind, message },
        };
        on_event(&last);
        Ok(last)
    }

    /// The outer error is an unknown game; every other end is an event.
    async fn hear(&self, ear: &Ear, input: &str, game: &str, on_event: &mut (dyn FnMut(&Heard) + Send)) -> Result<std::result::Result<String, Fail>> {
        let game = if game.is_empty() { self.current().await.map(|c| c.id) } else { Some(game.to_owned()) };
        let names = match game {
            Some(id) => {
                let title = self.get(&id).await?.game.title;
                names(&title, &paths::modules_data_dir("journal").join("memory").join(format!("{id}.json")))
            }
            None => vec![],
        };
        let wanted = if input.is_empty() { self.config.read().await.voice.input.clone() } else { input.to_owned() };
        Ok(async {
            let (Some(program), Some(model)) = (engine(), model()) else {
                return Err(Fail(Failure::NoModel, "the voice model is not downloaded yet".into()));
            };
            if ["pw-record", "pw-dump"].iter().any(|bin| runners::on_path(bin).is_none()) {
                return Err(failed("voice needs pw-record and pw-dump: install PipeWire's tools (pipewire, or pipewire-utils)"));
            }
            let inputs = crate::core::blocking(|| sound::inputs().map_err(Error::Unavailable)).await;
            let mut inputs = inputs.map_err(|e| Fail(Failure::NoMicrophone, e.to_string()))?.into_iter();
            let mic = match wanted.as_str() {
                "" => inputs.find(|i| i.current).ok_or_else(|| Fail(Failure::NoMicrophone, "no microphone".into()))?,
                id => inputs.find(|i| i.id == id).ok_or_else(|| Fail(Failure::NoMicrophone, format!("the microphone {id} is not connected")))?,
            };
            let mut command = match components::fhs() {
                Some(wrapper) => {
                    let mut command = Command::new(wrapper);
                    command.arg(&program);
                    command
                }
                None => Command::new(&program),
            };
            command.args(["-t", "4", "-ng", "-np", "-m"]).arg(&model).arg("-").stdin(Stdio::piped());
            // Started ahead of the recording: it loads the model while the player speaks.
            let engine = Group::spawn(&mut command).map_err(|e| failed(format!("{}: {e}", program.display())))?;
            let speech = record(ear, &mic, on_event).await?;
            // PipeWire 0.3.48 leaves pw-record running on a microphone that is gone.
            if crate::core::blocking(|| sound::inputs().map_err(Error::Unavailable)).await.is_ok_and(|now| now.iter().all(|i| i.id != mic.id)) {
                return Err(Fail(Failure::MicrophoneLost, format!("{} stopped while recording", mic.label)));
            }
            let silent = || Fail(Failure::Silence, "nothing was heard".into());
            if !speech.chunks(WINDOW).any(|w| rms(w) >= SPOKEN) {
                return Err(silent());
            }
            on_event(&Heard::Transcribing);
            let text = match read(ear, engine, &speech).await {
                Err(Fail(Failure::Failed, why)) => return Err(self.heal_model().await.unwrap_or(Fail(Failure::Failed, why))),
                text => text?,
            };
            if text.is_empty() {
                return Err(silent());
            }
            Ok(correct(&text, &names))
        }
        .await)
    }

    /// Removes a damaged model, so the next question fetches a whole one.
    async fn heal_model(&self) -> Option<Fail> {
        let build = components::find_build(MODEL, "")?;
        let checked = build.clone();
        if !tokio::task::spawn_blocking(move || damaged(&checked)).await.unwrap_or(false) {
            return None;
        }
        self.component_remove(MODEL, &build.version).await.ok()?;
        Some(Fail(Failure::NoModel, "the voice model was damaged: ask again to download it anew".into()))
    }

    /// Ends the recording, the text following; `false` when nothing listens.
    pub fn listen_stop(&self) -> bool {
        self.ear.lock().unwrap().as_ref().map(|e| e.stop.notify_one()).is_some()
    }

    pub fn listen_cancel(&self) -> bool {
        self.ear.lock().unwrap().as_ref().map(|e| e.cancel.store(true, Ordering::Relaxed)).is_some()
    }

    pub async fn listen_inputs(&self) -> Result<Vec<sound::Input>> {
        let chosen = self.config.read().await.voice.input.clone();
        let mut inputs = crate::core::blocking(|| sound::inputs().map_err(Error::Unavailable)).await?;
        if inputs.iter().any(|i| i.id == chosen) {
            inputs.iter_mut().for_each(|i| i.current = i.id == chosen);
        }
        Ok(inputs)
    }

    async fn missing_voice(&self) -> Vec<(&'static str, u64)> {
        let catalogue = components::cached(&*self.config.read().await);
        [(ENGINE, engine().is_some()), (MODEL, model().is_some())]
            .into_iter()
            .filter(|(_, there)| !there)
            .map(|(id, _)| (id, catalogue.components.get(id).and_then(|e| e.latest()).and_then(|b| b.asset()).map_or(0, |a| a.size)))
            .collect()
    }

    pub async fn listen_ready(&self) -> Ready {
        let missing = self.missing_voice().await;
        Ready { ready: missing.is_empty(), size: missing.iter().map(|(_, size)| size).sum() }
    }

    /// Downloads what `listen` lacks, `progress` counting the bytes of all of it. `component_cancel` of either stops all.
    pub async fn listen_install(&self, mut progress: Option<Progress<'_, '_>>) -> Result<()> {
        if let Some(build) = components::find_build(MODEL, "").filter(|_| model().is_none()) {
            self.component_remove(MODEL, &build.version).await?;
        }
        // The model's job stands while the engine comes: a cancel names it from the start.
        let whole = self.component_job(MODEL)?;
        let cancel = whole.cancel.clone();
        let mut whole = Some(whole);
        let missing = self.missing_voice().await;
        let total: u64 = missing.iter().map(|(_, size)| size).sum();
        let mut before = 0;
        for (id, size) in missing {
            let job = match id {
                MODEL => whole.take().ok_or_else(|| Error::Busy(format!("{MODEL} is listed twice")))?,
                id => self.component_job_on(id, cancel.clone())?,
            };
            let mut one = |done: u64, of: u64, message: &str| {
                if let Some(p) = progress.as_mut() {
                    // Unpacking counts to 1: the download is whole by then.
                    p(before + if of > 1 { done } else { size }, total, message);
                }
            };
            self.component_install_as(job, "", false, Some(&mut one)).await?;
            before += size;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_name_heard_a_little_wrong_is_written_as_the_game_spells_it_and_everyday_words_are_left() {
        let memory = tempfile::NamedTempFile::new().unwrap();
        std::fs::write(
            memory.path(),
            r#"{"entities": {"characters": ["Genichiro Ashina", "Bowser", "Lugia"], "places": ["Château d'Ashina", "Shore Palace"]}}"#,
        )
        .unwrap();
        let names = names("Sekiro: Shadows Die Twice", memory.path());
        for (heard, written) in [
            ("comment je bats Genichero ?", "comment je bats Genichiro ?"),
            ("is (Sekeiro) hard", "is (Sekiro) hard"),
            ("beat genichiro ashina, then?", "beat Genichiro Ashina, then?"),
            ("le chateau d'ashina", "le Château d'Ashina"),
            ("une violette des bois en une violette", "une violette des bois en une violette"),
            ("how do I catch Luja and Jenny Cairo", "how do I catch Luja and Jenny Cairo"),
            ("a safe place near the store", "a safe place near the store"),
        ] {
            assert_eq!(correct(heard, &names), written);
        }
        let short = super::names("Hades", Path::new("/nowhere"));
        assert_eq!(correct("the one who hates hades", &short), "the one who hates Hades");
    }

    #[tokio::test]
    async fn one_cancel_stops_the_engine_and_the_model_that_would_follow_it() {
        let _env = paths::test_env();
        let base = components::tests::serve(vec![("/engine", vec![1; 1 << 20]), ("/model", vec![2; 1 << 20])]);
        let entry = |path: &str, byte: u8| {
            use sha2::Digest;
            let sha: String = sha2::Sha256::digest(vec![byte; 1 << 20]).iter().map(|b| format!("{b:02x}")).collect();
            serde_json::json!({"name": path, "kind": "tool", "builds": [{"version": "1", "assets": [
                {"arch": "any", "url": format!("{base}/{path}"), "sha256": sha, "size": 1 << 20, "format": "binary", "program": path}]}]})
        };
        let catalogue = paths::data_home().join("catalogue.json");
        std::fs::create_dir_all(paths::data_home()).unwrap();
        std::fs::write(&catalogue, serde_json::json!({"schema": 1, "components": {ENGINE: entry("engine", 1), MODEL: entry("model", 2)}}).to_string()).unwrap();
        std::env::set_var("UNIVERSE_CATALOGUE", &catalogue);
        let core = Core::open_with(crate::config::Config::load().unwrap(), crate::host::Host::memory().0).await.unwrap();
        let mut seen = Vec::new();
        let mut progress = |_: u64, _: u64, message: &str| {
            seen.push(message.to_owned());
            core.component_cancel(MODEL);
        };
        let ended = core.listen_install(Some(&mut progress)).await;
        std::env::remove_var("UNIVERSE_CATALOGUE");
        assert!(matches!(ended, Err(Error::Busy(_))), "{ended:?}");
        assert!(seen.iter().all(|m| !m.contains("model")), "the model never started: {seen:?}");
    }
}
