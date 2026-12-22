//! Text written by an extension's author, made one plain line before anything shows it.

use serde::{Deserialize, Deserializer};

pub const NAME: usize = 60;
pub const DESCRIPTION: usize = 300;
pub const VERSION: usize = 40;
const SETTING: usize = 600;
const URL: usize = 2000;

fn invisible(c: char) -> bool {
    c.is_control()
        || matches!(c,
            '\u{ad}' | '\u{34f}' | '\u{61c}' | '\u{115f}' | '\u{1160}' | '\u{17b4}' | '\u{17b5}' | '\u{180b}'..='\u{180f}'
            | '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2060}'..='\u{206f}' | '\u{3164}' | '\u{feff}' | '\u{ffa0}'
            | '\u{fff0}'..='\u{fffb}' | '\u{e000}'..='\u{f8ff}' | '\u{1d173}'..='\u{1d17a}' | '\u{e0000}'..='\u{10ffff}')
}

/// One line without control, bidirectional or invisible characters nor markup, cut at `max` characters.
pub fn line(text: &str, max: usize) -> String {
    // Qt reads a text holding this entity as rich.
    let text = text.replace("&lt;", "‹");
    let mut out = String::new();
    let (mut count, mut marks, mut space) = (0, 0, false);
    for c in text.chars() {
        if c.is_whitespace() || c == '\u{2800}' {
            space = true;
            continue;
        }
        if invisible(c) {
            continue;
        }
        // Stacked marks climb over the lines around them.
        marks = if unicode_normalization::char::is_combining_mark(c) { marks + 1 } else { 0 };
        if marks > 2 {
            continue;
        }
        let gap = space && !out.is_empty();
        space = false;
        if count + usize::from(gap) >= max {
            out.pop();
            out.push('…');
            break;
        }
        if gap {
            out.push(' ');
        }
        out.push(match c {
            '<' => '‹',
            '>' => '›',
            c => c,
        });
        count += 1 + usize::from(gap);
    }
    out
}

/// An https:// address safe to show and open, empty for any other.
pub fn link(url: &str) -> String {
    let url = url.trim();
    let authority = url.strip_prefix("https://").map(|rest| rest.split(['/', '?', '#']).next().unwrap_or_default());
    let safe = url.len() <= URL && url.bytes().all(|b| b.is_ascii_graphic() && !b"<>\"\\`{}|^".contains(&b));
    match authority {
        Some(host) if safe && !host.is_empty() && !host.contains('@') => url.into(),
        _ => String::new(),
    }
}

fn read<'de, D: Deserializer<'de>>(d: D, max: usize) -> Result<String, D::Error> {
    Ok(line(&String::deserialize(d)?, max))
}

pub fn name<'de, D: Deserializer<'de>>(d: D) -> Result<String, D::Error> {
    read(d, NAME)
}

pub fn version<'de, D: Deserializer<'de>>(d: D) -> Result<String, D::Error> {
    read(d, VERSION)
}

pub fn description<'de, D: Deserializer<'de>>(d: D) -> Result<String, D::Error> {
    read(d, DESCRIPTION)
}

pub fn setting<'de, D: Deserializer<'de>>(d: D) -> Result<String, D::Error> {
    read(d, SETTING)
}

pub fn labels<'de, D: Deserializer<'de>>(d: D) -> Result<std::collections::BTreeMap<String, String>, D::Error> {
    Ok(std::collections::BTreeMap::<String, String>::deserialize(d)?.into_iter().map(|(k, v)| (k, line(&v, SETTING))).collect())
}

/// Names of programs, of settings.
pub fn names<'de, D: Deserializer<'de>>(d: D) -> Result<Vec<String>, D::Error> {
    Ok(Vec::<String>::deserialize(d)?.iter().map(|n| line(n, SETTING)).collect())
}

pub fn names_by_value<'de, D: Deserializer<'de>>(d: D) -> Result<std::collections::BTreeMap<String, Vec<String>>, D::Error> {
    let by_value = std::collections::BTreeMap::<String, Vec<String>>::deserialize(d)?;
    Ok(by_value.into_iter().map(|(value, names)| (value, names.iter().map(|n| line(n, SETTING)).collect())).collect())
}

pub fn address<'de, D: Deserializer<'de>>(d: D) -> Result<String, D::Error> {
    read(d, URL)
}

pub fn https<'de, D: Deserializer<'de>>(d: D) -> Result<String, D::Error> {
    Ok(link(&String::deserialize(d)?))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_line_holds_no_markup_control_or_direction_and_stays_short() {
        assert_eq!(line("<b>Ada</b>\nSafe.<!--", 60), "‹b›Ada‹/b› Safe.‹!--");
        assert_eq!(line("\u{1b}[2K\u{1b}[1A\u{202e}evil\u{200b}\u{e0041}", 60), "[2K[1Aevil");
        assert_eq!(line("a\u{9b}8m\u{85}b\u{2028}c \t d", 60), "a8m b c d");
        assert_eq!(line(&format!("e{}", "\u{301}".repeat(40)), 60).chars().count(), 3);
        assert_eq!(line(&"x".repeat(100), 10), format!("{}…", "x".repeat(9)));
        assert_eq!(line(&"x ".repeat(100), 10).chars().count(), 9);
        assert_eq!(line("Élan · 日本語 é", 60), "Élan · 日本語 é");
        assert_eq!(line("exactly te", 10), "exactly te");
    }

    #[test]
    fn a_link_is_https_and_names_the_host_it_opens() {
        assert_eq!(link("https://github.com/a/b?c=d#e"), "https://github.com/a/b?c=d#e");
        for bad in [
            "",
            "http://a.example",
            "javascript:x",
            "https://",
            "https://github.com@evil.example/",
            "https://a.example/<b>",
            "https://а.example",
            "https://a.example/ b",
        ] {
            assert_eq!(link(bad), "", "{bad}");
        }
    }
}
