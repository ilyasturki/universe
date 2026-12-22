---
title: "universe stats"
description: "Play time over a week (the default), a month, a year or all time: the totals, the time of each day (week, month) or month (year, all), the games ranked by time; with a game, that game's time and its records across all time. A day runs from 06:00 to 06:00, a session past 06:00 counts on both days; hidden and removed games count; hours with no date (Lutris's) count in --all alone"
editUrl: false
sidebar:
  label: "stats"
  order: 22
---

Play time over a week (the default), a month, a year or all time: the totals, the time of each day (week, month) or month (year, all), the games ranked by time; with a game, that game's time and its records across all time. A day runs from 06:00 to 06:00, a session past 06:00 counts on both days; hidden and removed games count; hours with no date (Lutris's) count in --all alone

```text
Usage: universe stats [OPTIONS] [NAME]
```

## Arguments

- `[NAME]`: Game: exact id, then whole word, substring or path.

## Options

- `--week`: Monday to Sunday.
- `--month`: The calendar month.
- `--year`: The calendar year.
- `--all`: From the first day played to today.
- `--at <DATE>`: Any day of the period, YYYY-MM-DD; default today.
