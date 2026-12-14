//! "Search on…": the sites a game's title can be looked up on, and how a link opens on this session.
use std::path::PathBuf;
use std::time::Duration;

use serde_json::{json, Value};

use crate::{Error, Result};

pub struct Site {
    pub id: &'static str,
    pub label: &'static str,
    search: &'static str,
}

pub const SITES: [Site; 6] = [
    Site { id: "igdb", label: "IGDB", search: "https://www.igdb.com/search?type=1&q=" },
    Site { id: "steamgriddb", label: "SteamGridDB", search: "https://www.steamgriddb.com/search/grids?term=" },
    Site { id: "protondb", label: "ProtonDB", search: "https://www.protondb.com/search?q=" },
    Site { id: "pcgamingwiki", label: "PCGamingWiki", search: "https://www.pcgamingwiki.com/w/index.php?search=" },
    Site { id: "lutris", label: "Lutris", search: "https://lutris.net/games?q=" },
    Site { id: "howlongtobeat", label: "HowLongToBeat", search: "https://howlongtobeat.com/?q=" },
];

const URL_COMPONENT: &percent_encoding::AsciiSet = &percent_encoding::NON_ALPHANUMERIC.remove(b'-').remove(b'_').remove(b'.').remove(b'~');

/// How long an opener may run before it counts as having handed the link over: a browser's first start keeps `xdg-open` waiting.
const HANDOVER: Duration = Duration::from_millis(1500);

impl Site {
    pub fn url(&self, title: &str) -> String {
        format!("{}{}", self.search, percent_encoding::utf8_percent_encode(title, URL_COMPONENT))
    }
}

/// Every site with the search for `title` already in its link.
pub fn search_links(title: &str) -> Vec<Value> {
    SITES.iter().map(|s| json!({"id": s.id, "label": s.label, "url": s.url(title)})).collect()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Opener {
    /// Steam's own browser, through `steam://openurl/`.
    Steam,
    /// The desktop's default browser, through `xdg-open`.
    Browser,
    /// No browser to show it in: the UI shows the link as a QR code.
    None,
}

impl Opener {
    pub fn via(self) -> &'static str {
        match self {
            Opener::Steam => "steam",
            Opener::Browser => "browser",
            Opener::None => "none",
        }
    }
}

/// What the session offers: Steam hosts a gamescope it drives, Universe's own gamescope session and any other gamescope have no browser, a desktop has one.
pub fn pick(steam: bool, own_session: bool, gamescope: bool, display: bool) -> Opener {
    match (steam, own_session || gamescope, display) {
        (true, _, _) => Opener::Steam,
        (false, true, _) | (false, false, false) => Opener::None,
        (false, false, true) => Opener::Browser,
    }
}

fn set(var: &str) -> bool {
    std::env::var_os(var).is_some_and(|v| !v.is_empty())
}

/// `steam`: the core's own reading of the gamescope it sits in; Steam's `SteamGameId` under a gamescope is the same fact where that cannot be read.
pub fn opener(steam: bool) -> Opener {
    let own = crate::nest::own();
    let gamescope = crate::nest::inside();
    let steam = steam || (gamescope && own.is_none() && set("SteamGameId"));
    let own_session = own == Some(crate::nest::Own::Drm);
    pick(steam, own_session, gamescope, set("WAYLAND_DISPLAY") || set("DISPLAY"))
}

fn on_path(program: &str) -> Option<PathBuf> {
    std::env::split_paths(&std::env::var_os("PATH")?).map(|d| d.join(program)).find(|p| p.is_file())
}

/// Hands `url` to the session's opener: `opened` false, `via` "none", when there is none or it failed, and the UI shows the link instead.
pub async fn open(url: &str, steam: bool) -> Result<Value> {
    if !(url.starts_with("https://") || url.starts_with("http://")) {
        return Err(Error::Invalid(format!("{url} is not a web link")));
    }
    let (program, arg, via) = match opener(steam) {
        Opener::Steam => ("steam", format!("steam://openurl/{url}"), Opener::Steam),
        Opener::Browser => ("xdg-open", url.to_string(), Opener::Browser),
        Opener::None => return Ok(json!({"opened": false, "via": "none", "url": url})),
    };
    let Some(bin) = on_path(program) else { return Ok(json!({"opened": false, "via": "none", "url": url})) };
    let mut child = tokio::process::Command::new(bin)
        .arg(arg)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
        .map_err(|e| Error::Io(format!("{program}: {e}")))?;
    let opened = match tokio::time::timeout(HANDOVER, child.wait()).await {
        Ok(status) => status.is_ok_and(|s| s.success()),
        Err(_) => {
            tokio::spawn(async move {
                let _ = child.wait().await;
            });
            true
        }
    };
    Ok(json!({"opened": opened, "via": if opened { via.via() } else { "none" }, "url": url}))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_title_is_encoded_into_every_sites_search() {
        let links = search_links("Hades II: A & B");
        let ids: Vec<_> = links.iter().map(|l| l["id"].as_str().unwrap()).collect();
        assert_eq!(ids, ["igdb", "steamgriddb", "protondb", "pcgamingwiki", "lutris", "howlongtobeat"]);
        assert_eq!(links[2]["url"], "https://www.protondb.com/search?q=Hades%20II%3A%20A%20%26%20B");
    }

    #[test]
    fn the_session_decides_who_opens_a_link() {
        assert_eq!(pick(true, false, true, true), Opener::Steam, "Steam hosts the gamescope");
        assert_eq!(pick(false, true, true, true), Opener::None, "Universe's own gamescope session has no browser");
        assert_eq!(pick(false, false, true, true), Opener::None, "another gamescope neither");
        assert_eq!(pick(false, false, false, false), Opener::None, "no screen");
        assert_eq!(pick(false, false, false, true), Opener::Browser);
    }
}
