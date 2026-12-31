#!/usr/bin/env python3
"""Python port of the pure parts behind the Statistics episodes, days of the week and insights
(`GlucoseReportEpisodes`, `GlucoseReportWeekday`, `GlucoseReportFinding`, ReportModels.swift), used to
compute the numbers in `StatisticsEpisodeAndInsightTests` (xDrip Tests/GMIStatisticsTests.swift)."""

import math
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

ZONE = ZoneInfo("Europe/Kyiv")
# Monday 2026-12-07 00:00 in Kyiv.
MONDAY = datetime(2026, 12, 7, tzinfo=ZONE)

VERY_LOW, LOW, HIGH, VERY_HIGH = 54.0, 70.0, 180.0, 250.0
MINIMUM_DURATION, MERGE_WINDOW, MAXIMUM_GAP, DEFAULT_CADENCE = 15 * 60, 15 * 60, 30 * 60, 5 * 60


def swift_round(x):
    """Swift's `rounded()`: half away from zero."""
    return math.copysign(math.floor(abs(x) + 0.5), x)


def at(minutes):
    """Seconds since the epoch, `minutes` after Monday midnight."""
    return (MONDAY + timedelta(minutes=minutes)).timestamp()


def cadence(dates):
    if len(dates) < 3:
        return DEFAULT_CADENCE
    intervals = sorted(b - a for a, b in zip(dates, dates[1:]) if 60 <= b - a <= 15 * 60)
    return intervals[len(intervals) // 2] if intervals else DEFAULT_CADENCE


def scan(samples, is_low, interval):
    limit, severe = (LOW, VERY_LOW) if is_low else (HIGH, VERY_HIGH)
    past = (lambda v, l: v < l) if is_low else (lambda v, l: v > l)
    worse = min if is_low else max
    runs, is_open, previous = [], False, None
    for date, value in samples:
        if previous is not None and date - previous > MAXIMUM_GAP:
            is_open = False
        previous = date
        if not past(value, limit):
            is_open = False
            continue
        if is_open:
            runs[-1][1] = date
            runs[-1][2] = worse(runs[-1][2], value)
        else:
            runs.append([date, date, value])
            is_open = True
    merged = []
    for run in runs:
        if merged and run[0] - merged[-1][1] <= MERGE_WINDOW:
            merged[-1][1] = run[1]
            merged[-1][2] = worse(merged[-1][2], run[2])
        else:
            merged.append(list(run))
    episodes = []
    for start, last, extreme in merged:
        end = last + interval
        if end - start >= MINIMUM_DURATION:
            episodes.append({"kind": "low" if is_low else "high", "start": start, "end": end, "extreme": extreme,
                             "severe": past(extreme, severe), "minutes": int((end - start) / 60)})
    return episodes


def detect(samples):
    if len(samples) < 2:
        return []
    interval = cadence([d for d, _ in samples])
    return sorted(scan(samples, True, interval) + scan(samples, False, interval), key=lambda e: e["start"])


def summary(episodes, kind, days):
    matching = [e for e in episodes if e["kind"] == kind]
    if not matching:
        return None
    durations = sorted(e["minutes"] for e in matching)
    blocks = [0] * 6
    for e in matching:
        blocks[datetime.fromtimestamp(e["start"], ZONE).hour // 4] += 1
    busiest = blocks.index(max(blocks))
    return {"count": len(matching), "severe": sum(e["severe"] for e in matching),
            "median": durations[len(durations) // 2], "longest": durations[-1], "total": sum(durations),
            "perDay": len(matching) / days, "blockStart": busiest * 4, "blockCount": blocks[busiest]}


def band(value):
    if value < VERY_LOW:
        return 0
    if value < LOW:
        return 1
    if value <= HIGH:
        return 2
    return 3 if value <= VERY_HIGH else 4


def weekdays(samples):
    """Monday first, as the Kyiv calendar of the test."""
    out = []
    for offset in range(7):
        chosen = [(d, v) for d, v in samples if datetime.fromtimestamp(d, ZONE).weekday() == offset]
        bands = [sum(1 for _, v in chosen if band(v) == b) for b in range(5)]
        out.append({"weekday": (offset + 1) % 7 + 1, "bands": bands,
                    "average": sum(v for _, v in chosen) / len(chosen) if chosen else 0,
                    "days": len({datetime.fromtimestamp(d, ZONE).date() for d, _ in chosen})})
    return out


def median(values):
    values = sorted(values)
    middle = len(values) // 2
    return values[middle] if len(values) % 2 else (values[middle - 1] + values[middle]) / 2


def findings(samples, start, end, average, cv, in_range, lows_severe=0, lows_total=0, highs_longest=0, highs_count=0,
             day_percents=(), delta=None, previous_in_range=None, has_patterns=False):
    out = []
    interval = cadence([d for d, _ in samples])
    expected = max(1, max(end - start, interval) / interval)
    coverage = min(100, len(samples) / expected * 100)
    if coverage < 70:
        out.append(("sensorGaps", int(swift_round(coverage))))
    if lows_severe > 0:
        out.append(("severeLows", lows_severe, lows_total))
    if highs_longest >= 180:
        out.append(("longHighs", highs_longest, highs_count))
    hourly = [[] for _ in range(24)]
    for date, value in samples:
        hourly[datetime.fromtimestamp(date, ZONE).hour].append(value)

    def medians(hours):
        values = [median(hourly[h]) for h in hours if hourly[h]]
        return sum(values) / len(values) if values else None

    night, day = medians(range(0, 6)), medians(range(10, 19))
    drift = ("nightDrift", night, day) if night is not None and day is not None and night - day > 20 else None
    parts = []
    for name, first in (("night", 0), ("morning", 6), ("afternoon", 12), ("evening", 18)):
        values = [v for h in range(first, first + 6) for v in hourly[h]]
        if values:
            parts.append((name, sum(values) / len(values)))
    if len(parts) >= 3:
        outlier = max(parts, key=lambda p: abs(p[1] - average))  # max() keeps the first one, as Swift does
        difference = outlier[1] - average
        if abs(difference) >= 15:
            if difference > 0:
                if not (outlier[0] == "night" and drift):
                    out.append(("dayPartHigh", outlier[0], outlier[1], difference))
            else:
                out.append(("dayPartLow", outlier[0], outlier[1], -difference))
    if drift:
        out.append(drift)
    if delta is not None and abs(delta) >= 3:
        out.append(("trendUp" if delta > 0 else "trendDown", int(swift_round(abs(delta))), int(swift_round(previous_in_range))))
    if len(day_percents) >= 5 and all(p >= 70 for p in day_percents):
        out.append(("steadyDays", len(day_percents)))
    elif len(day_percents) >= 7:
        rough = sum(p < 50 for p in day_percents)
        if rough >= 2:
            out.append(("unevenDays", rough, len(day_percents)))
    if cv > 36:
        out.append(("variability", int(swift_round(cv))))
    if not out and not has_patterns and in_range >= 70 and cv <= 36:
        out.append(("onTarget", int(swift_round(in_range)), int(swift_round(cv))))
    return out[:5]


def series(start_minute, values, step=5):
    return [(at(start_minute + i * step), float(v)) for i, v in enumerate(values)]


def show(title, value):
    print(f"--- {title}")
    if isinstance(value, list):
        for item in value:
            if isinstance(item, dict):
                item = dict(item)
                for key in ("start", "end"):
                    if key in item:
                        item[key] = int((item[key] - MONDAY.timestamp()) / 60)
            print("   ", item)
    else:
        print("   ", value)


if __name__ == "__main__":
    # Runs, the 15-minute minimum, merging, a gap without readings and the severe limits.
    edges = series(0, [100, 69, 60, 69, 70, 100, 100]) + series(35, [65, 65, 100])
    show("low of 15 minutes, then a shorter one", detect(edges))
    merged = series(100, [60, 100, 100, 60]) + series(200, [60, 100, 100, 100, 60])
    show("merged at 15, not at 20 minutes", detect(series(100, [60, 100, 100, 60]) + series(300, [60, 100, 100, 100, 60])))
    show("a gap of 50 minutes splits", detect(series(400, [60, 60, 60]) + series(460, [60, 60, 60])))
    show("severe only past 54 and 250", detect(series(600, [54, 54, 54]) + series(700, [53, 60, 60]) +
                                               series(800, [181, 250, 200]) + series(900, [200, 251, 200]) +
                                               series(1000, [180, 180, 180])))
    show("one-minute sensor: 15 readings count, 14 do not", detect(series(0, [60] * 15, 1) + series(100, [60] * 14, 1)))
    show("cadence", [cadence([0, 60, 120, 180]), cadence([0]), cadence([0, 30, 60]),
                     cadence([0, 60, 120, 420, 720, 1720])])

    week = (series(60, [50, 50, 50, 100]) + series(14 * 60, [200, 200, 200, 200, 200, 200, 100]) +
            series(1440 + 2 * 60, [65, 65, 65, 65, 100]) + series(2 * 1440 + 3 * 60, [300] * 40 + [100]) +
            series(3 * 1440 + 90, [60] * 5 + [100]))
    episodes = detect(week)
    show("a week's episodes", episodes)
    show("lows", summary(episodes, "low", 7))
    show("highs", summary(episodes, "high", 7))

    two_mondays = series(0, [100, 200]) + series(7 * 1440, [50, 300]) + series(1440, [60, 110, 110]) + series(6 * 1440, [181])
    show("weekdays", weekdays(two_mondays))

    def day_values(night, rest, days=3):
        return [sample for d in range(days) for sample in
                series(d * 1440, [night if (i // 12) < 6 else rest for i in range(288)])]

    three_days = [sample for d in range(3) for sample in series(
        d * 1440, [200 if i // 12 < 6 else 120 if 10 <= i // 12 <= 18 else 130 for i in range(288)])]
    mean = sum(v for _, v in three_days) / len(three_days)
    print("three days average", mean)
    show("everything at once", findings(three_days, at(0), at(3 * 1440), mean, 40, 60, lows_severe=2, lows_total=95,
                                        highs_longest=240, highs_count=4, day_percents=[40, 45, 80, 80, 80, 80, 80],
                                        delta=-8, previous_in_range=70))
    sparse = series(0, [110] * 48) + series(6 * 60, [180] * 48) + series(12 * 60, [110] * 48)
    mean = sum(v for _, v in sparse) / len(sparse)
    print("sparse average", mean)
    show("half a day", findings(sparse, at(0), at(1440), mean, 30, 80))
    evening = [sample for d in range(3) for sample in series(d * 1440, [140 if i // 12 < 18 else 80 for i in range(288)])]
    show("low evenings", findings(evening, at(0), at(3 * 1440), 125, 25, 90))
    show("night 140 against day 120", findings(day_values(140, 120), at(0), at(3 * 1440), 125, 10, 100,
                                               day_percents=[100, 100, 100]))
    show("night 141 against day 120", findings(day_values(141, 120), at(0), at(3 * 1440), 125.25, 10, 100,
                                               day_percents=[100, 100, 100]))
    flat = day_values(110, 110, 4)
    show("on target", findings(flat, at(0), at(4 * 1440), 110, 0, 100, day_percents=[100] * 4))
    show("on target with patterns", findings(flat, at(0), at(4 * 1440), 110, 0, 100, day_percents=[100] * 4,
                                             has_patterns=True))
    show("five steady days", findings(flat, at(0), at(4 * 1440), 110, 0, 100, day_percents=[70, 80, 90, 100, 75]))
    show("small change and six days are nothing", findings(flat, at(0), at(4 * 1440), 110, 40, 60,
                                                           day_percents=[40, 40, 80, 80, 80, 80], delta=2.9,
                                                           previous_in_range=60))
    show("rise by three", findings(flat, at(0), at(4 * 1440), 110, 20, 80, delta=3.0, previous_in_range=77.0))
