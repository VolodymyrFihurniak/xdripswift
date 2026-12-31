#!/usr/bin/env python3
"""Reference numbers for `HistoryImportTests` (the history file import in ImportDataView.swift).

A Python port of the parts that produce numbers: unit conversion, the epoch times of the text
forms of a date, and the planner that decides what of a file is new. Run it and compare the
printed values with the assertions in the test file.

Usage: python3 tools/history_import_reference.py
"""
from datetime import datetime, timedelta, timezone

MMOL = 18.01801801801802


def epoch(year, month, day, hour, minute, second=0, offset_hours=0.0):
    zone = timezone(timedelta(hours=offset_hours))
    return datetime(year, month, day, hour, minute, second, tzinfo=zone).timestamp()


def plan_readings(readings, times, covering, cutoff, window=30, gap=15 * 60):
    """`HistoryImportPlanner.planReadings`: returns (added, already_there, too_old)."""
    added, there, old = [], 0, 0
    next_index = next_covering = 0
    last = None
    for date in sorted(readings):
        if date < cutoff:
            old += 1
            continue
        while next_index < len(times) and times[next_index] < date:
            next_index += 1
        while next_covering < len(covering) and covering[next_covering] < date:
            next_covering += 1
        is_there = next_index > 0 and date - times[next_index - 1] <= window
        if not is_there and next_index < len(times):
            is_there = times[next_index] - date <= window
        if not is_there and last is not None:
            is_there = date - last <= window
        if not is_there and 0 < next_covering < len(covering):
            is_there = covering[next_covering] - covering[next_covering - 1] <= gap
        if is_there:
            there += 1
            continue
        added.append(date)
        last = date
    return added, there, old


def main():
    base = 1_796_731_200  # 2026-12-08 12:00:00 UTC
    print("base", datetime.fromtimestamp(base, timezone.utc).isoformat())
    print("5.9 mmol/L ->", 5.9 * MMOL)
    print("5.4 mmol/L ->", 5.4 * MMOL)
    print("6.1 mmol/L ->", 6.1 * MMOL)
    print("5.9 mmol/L (raw) ->", 5.9 * MMOL)
    print("6.2 mmol/L ->", 6.2 * MMOL)
    print("4.5 mmol/L ->", 4.5 * MMOL)
    print("5,8 mmol/L (amounts check) ->", 5.8 * MMOL)
    print("uk export 2026-12-29 07:30:00 +02:00 ->", epoch(2026, 12, 29, 7, 30, 0, 2))
    print("29.12.2026 07:30 UTC ->", epoch(2026, 12, 29, 7, 30))
    print("2026-12-29T07:30:15.123Z ->", epoch(2026, 12, 29, 7, 30, 15))
    print("2026-12-29 07:30 +0200 ->", epoch(2026, 12, 29, 7, 30, 0, 2))
    print("2026-12-29 07:30 -05:30 ->", epoch(2026, 12, 29, 7, 30, 0, -5.5))
    print("2026/12/29 07:30 UTC ->", epoch(2026, 12, 29, 7, 30))

    # Planner: the app has 5-minute readings from t+600 to t+900 (covering), and one earlier import at t+2000.
    times = [base + 600, base + 900, base + 2000]
    covering = [base + 600, base + 900]
    readings = [base - 100, base, base + 20, base + 60, base + 620, base + 700, base + 890, base + 960, base + 2010, base + 2100]
    added, there, old = plan_readings(readings, times, covering, cutoff=base - 50)
    print("planner added offsets", [d - base for d in added], "already", there, "too old", old)


if __name__ == "__main__":
    main()
