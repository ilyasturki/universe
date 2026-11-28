use std::collections::{BTreeMap, BTreeSet};

use chrono::{DateTime, Datelike, Duration, FixedOffset, Months, NaiveDate, NaiveDateTime, SecondsFormat};
use serde::Serialize;

use crate::sessions::Session;
use crate::{Error, Result};

pub const PERIODS: [&str; 4] = ["week", "month", "year", "all"];

/// A play day runs from 06:00 to 06:00 on the wall clock the session was recorded in.
const DAY_STARTS_AT: Duration = Duration::hours(6);

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct Recap {
    pub period: String,
    /// The first and last play day of the period, both counted; for `all`, the first day played to today.
    pub start: String,
    pub end: String,
    /// An anchor in the period before, `None` when nothing was played before this one; after, `None` past today.
    pub previous: Option<String>,
    pub next: Option<String>,
    pub total_s: u64,
    /// The part of `total_s` with no date (Lutris's hours): counted in `all` alone, 0 otherwise.
    pub undated_s: u64,
    pub days_played: u64,
    pub games_played: u64,
    pub sessions: u64,
    /// Each play day of a week or month, each month of a year or of `all`, empty ones included.
    pub buckets: Vec<Bucket>,
    /// The games played in the period by time, most first.
    pub games: Vec<Ranked>,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct Bucket {
    pub start: String,
    pub seconds: u64,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct Ranked {
    pub id: String,
    pub title: String,
    pub seconds: u64,
    pub sessions: u64,
    pub days_played: u64,
    pub record: Record,
}

/// A game across all time; undated hours count in `total_s` alone.
#[derive(Debug, Clone, Serialize, PartialEq, Default)]
pub struct Record {
    pub total_s: u64,
    pub undated_s: u64,
    pub sessions: u64,
    pub average_s: u64,
    pub longest_s: u64,
    pub first_played: Option<String>,
    pub last_played: Option<String>,
}

pub struct Played<'a> {
    pub id: &'a str,
    pub title: &'a str,
    pub sessions: &'a [Session],
}

pub fn play_day(t: NaiveDateTime) -> NaiveDate {
    (t - DAY_STARTS_AT).date()
}

pub fn today() -> NaiveDate {
    play_day(chrono::Local::now().naive_local())
}

fn start_of(s: &Session) -> Option<DateTime<FixedOffset>> {
    DateTime::parse_from_rfc3339(&s.started_at).ok()
}

/// The session's seconds on each play day it reaches, from its start for `duration_s`.
fn pieces(start: DateTime<FixedOffset>, duration_s: u64) -> Vec<(NaiveDate, u64)> {
    let mut at = start.naive_local();
    let mut left = duration_s as i64;
    let mut out = Vec::new();
    while left > 0 {
        let day = play_day(at);
        let next = (day + Duration::days(1)).and_time(chrono::NaiveTime::MIN) + DAY_STARTS_AT;
        let piece = left.min((next - at).num_seconds());
        out.push((day, piece as u64));
        left -= piece;
        at = next;
    }
    out
}

fn month_start(d: NaiveDate) -> NaiveDate {
    d.with_day(1).unwrap()
}

/// The period's first day, and the first day after it.
fn bounds(period: &str, anchor: NaiveDate) -> (NaiveDate, NaiveDate) {
    match period {
        "week" => {
            let start = anchor - Duration::days(anchor.weekday().num_days_from_monday() as i64);
            (start, start + Duration::days(7))
        }
        "month" => {
            let start = month_start(anchor);
            (start, start + Months::new(1))
        }
        _ => {
            let start = NaiveDate::from_ymd_opt(anchor.year(), 1, 1).unwrap();
            (start, start + Months::new(12))
        }
    }
}

fn day(d: NaiveDate) -> String {
    d.format("%Y-%m-%d").to_string()
}

pub fn record(sessions: &[Session]) -> Record {
    let mut r = Record::default();
    let mut first: Option<DateTime<FixedOffset>> = None;
    let mut last: Option<DateTime<FixedOffset>> = None;
    let mut dated_s = 0;
    for s in sessions {
        r.total_s += s.duration_s;
        let end = match start_of(s) {
            Some(start) => {
                r.sessions += 1;
                dated_s += s.duration_s;
                r.longest_s = r.longest_s.max(s.duration_s);
                first = Some(first.map_or(start, |f| f.min(start)));
                DateTime::parse_from_rfc3339(&s.ended_at).ok().or(Some(start + Duration::seconds(s.duration_s as i64)))
            }
            None => {
                r.undated_s += s.duration_s;
                DateTime::parse_from_rfc3339(&s.ended_at).ok().filter(|_| s.duration_s > 0)
            }
        };
        if let Some(end) = end {
            last = Some(last.map_or(end, |l| l.max(end)));
        }
    }
    r.average_s = if r.sessions > 0 { (dated_s as f64 / r.sessions as f64).round() as u64 } else { 0 };
    let stamp = |t: DateTime<FixedOffset>| t.to_rfc3339_opts(SecondsFormat::Secs, false);
    (r.first_played, r.last_played) = (first.map(stamp), last.map(stamp));
    r
}

/// `anchor` is any play day of the period (ignored for `all`), `today` the one the clock is in.
pub fn recap(games: &[Played], period: &str, anchor: NaiveDate, today: NaiveDate) -> Result<Recap> {
    if !PERIODS.contains(&period) {
        return Err(Error::Invalid(format!("period '{period}': one of {}", PERIODS.join(", "))));
    }
    let all = period == "all";
    let mut by_game: Vec<(BTreeMap<NaiveDate, u64>, Vec<NaiveDate>, u64)> = Vec::new();
    let mut first_day: Option<NaiveDate> = None;
    let mut last_day = today;
    for g in games {
        let (mut days, mut starts, mut undated) = (BTreeMap::new(), Vec::new(), 0);
        for s in g.sessions {
            let Some(start) = start_of(s) else {
                undated += s.duration_s;
                continue;
            };
            let begun = play_day(start.naive_local());
            starts.push(begun);
            first_day = Some(first_day.map_or(begun, |f| f.min(begun)));
            for (d, secs) in pieces(start, s.duration_s) {
                *days.entry(d).or_insert(0) += secs;
                last_day = last_day.max(d);
            }
        }
        by_game.push((days, starts, undated));
    }
    let (start, after) = if all { (first_day.unwrap_or(today).min(today), last_day + Duration::days(1)) } else { bounds(period, anchor) };
    let inside = |d: &NaiveDate| *d >= start && *d < after;
    let mut buckets: BTreeMap<NaiveDate, u64> = BTreeMap::new();
    let mut d = start;
    while d < after {
        let key = if matches!(period, "year" | "all") { month_start(d) } else { d };
        buckets.insert(key, 0);
        d = if matches!(period, "year" | "all") { month_start(d) + Months::new(1) } else { d + Duration::days(1) };
    }
    let mut played_days = BTreeSet::new();
    let mut ranked = Vec::new();
    let (mut total_s, mut undated_s, mut sessions) = (0, 0, 0);
    for (g, (days, starts, undated)) in games.iter().zip(&by_game) {
        let mut seconds = 0;
        let mut days_played = 0;
        for (d, secs) in days.range(start..after) {
            seconds += secs;
            if *secs > 0 {
                days_played += 1;
                played_days.insert(*d);
            }
            let key = if matches!(period, "year" | "all") { month_start(*d) } else { *d };
            *buckets.entry(key).or_insert(0) += secs;
        }
        let begun = starts.iter().filter(|d| inside(d)).count() as u64;
        if all {
            seconds += undated;
            undated_s += undated;
        }
        total_s += seconds;
        sessions += begun;
        if seconds > 0 || begun > 0 {
            ranked.push(Ranked { id: g.id.into(), title: g.title.into(), seconds, sessions: begun, days_played, record: record(g.sessions) });
        }
    }
    ranked.sort_by(|a, b| b.seconds.cmp(&a.seconds).then(b.sessions.cmp(&a.sessions)).then(a.title.cmp(&b.title)));
    let (previous, next) = if all {
        (None, None)
    } else {
        let before = bounds(period, start - Duration::days(1)).0;
        (first_day.filter(|f| *f < start).map(|_| day(before)), Some(after).filter(|n| *n <= today).map(day))
    };
    Ok(Recap {
        period: period.into(),
        start: day(start),
        end: day(after - Duration::days(1)),
        previous,
        next,
        total_s,
        undated_s,
        days_played: played_days.len() as u64,
        games_played: ranked.len() as u64,
        sessions,
        buckets: buckets.into_iter().map(|(d, seconds)| Bucket { start: day(d), seconds }).collect(),
        games: ranked,
    })
}

pub fn parse_anchor(anchor: &str) -> Result<NaiveDate> {
    if anchor.is_empty() {
        return Ok(today());
    }
    NaiveDate::parse_from_str(anchor, "%Y-%m-%d").map_err(|_| Error::Invalid(format!("date '{anchor}': YYYY-MM-DD")))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(started_at: &str, duration_s: u64) -> Session {
        Session { session: started_at.into(), started_at: started_at.into(), duration_s, ..Default::default() }
    }

    fn date(s: &str) -> NaiveDate {
        NaiveDate::parse_from_str(s, "%Y-%m-%d").unwrap()
    }

    #[test]
    fn a_session_splits_at_six_on_its_own_clock_and_across_several_days() {
        let start = DateTime::parse_from_rfc3339("2026-11-02T05:00:00+01:00").unwrap();
        let split = pieces(start, 3600 * 26);
        assert_eq!(split, vec![(date("2026-11-01"), 3600), (date("2026-11-02"), 86400), (date("2026-11-03"), 3600)]);
        let late = DateTime::parse_from_rfc3339("2026-11-02T23:30:00-05:00").unwrap();
        assert_eq!(pieces(late, 3600), vec![(date("2026-11-02"), 3600)], "midnight is no boundary");
        assert_eq!(pieces(late, 0), vec![]);
    }

    #[test]
    fn a_game_with_only_lutris_hours_has_a_total_and_no_first_day() {
        let lump = Session { session: "lutris".into(), ended_at: "2026-09-10T00:47:15+02:00".into(), duration_s: 457, ..Default::default() };
        let r = record(&[lump]);
        assert_eq!((r.total_s, r.undated_s, r.sessions, r.average_s, r.longest_s), (457, 457, 0, 0, 0));
        assert_eq!((r.first_played, r.last_played.as_deref()), (None, Some("2026-09-10T00:47:15+02:00")));
        let empty = Session { session: "lutris".into(), ended_at: "2026-09-10T00:47:15+02:00".into(), ..Default::default() };
        assert_eq!(record(&[empty]).last_played, None, "an empty lump says nothing of when");
    }

    #[test]
    fn a_session_counts_in_the_period_it_began_and_its_time_where_it_fell() {
        let rows = [at("2026-11-30T05:00:00+01:00", 7200)];
        let games = [Played { id: "g", title: "G", sessions: &rows }];
        let week = |d| recap(&games, "week", date(d), date("2026-12-31")).unwrap();
        let (before, after) = (week("2026-11-29"), week("2026-11-30"));
        assert_eq!((before.start.as_str(), before.end.as_str()), ("2026-11-23", "2026-11-29"));
        assert_eq!((before.total_s, before.sessions, after.total_s, after.sessions), (3600, 1, 3600, 0));
        assert_eq!((before.next.as_deref(), after.previous.as_deref()), (Some("2026-11-30"), Some("2026-11-23")));
        assert_eq!(after.games[0].days_played, 1);
    }
}
