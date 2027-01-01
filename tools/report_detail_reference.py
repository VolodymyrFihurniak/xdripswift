#!/usr/bin/env python3
"""Python port of the pure parts of the longer PDF report (`GlucoseReportPage.plan` and
`GlucoseReportDetail`, ReportModels.swift), used to compute the numbers in `GlucoseReportDetailTests`
(xDrip Tests/GMIStatisticsTests.swift)."""

import math
from datetime import datetime, timedelta
from zoneinfo import ZoneInfo

ZONE = ZoneInfo("Europe/Kyiv")
# Monday 2026-12-07 00:00 in Kyiv.
MONDAY = datetime(2026, 12, 7, tzinfo=ZONE)

VERY_LOW, LOW, HIGH, VERY_HIGH = 54.0, 70.0, 180.0, 250.0
MINIMUM_DURATION, MERGE_WINDOW, MAXIMUM_GAP, DEFAULT_CADENCE = 15 * 60, 15 * 60, 30 * 60, 5 * 60
MINIMUM_TRACE_GAP = 25 * 60
MAXIMUM_CHART_DAYS = 90


def at(minutes):
    """Seconds since the epoch, `minutes` after Monday midnight."""
    return (MONDAY + timedelta(minutes=minutes)).timestamp()


def series(start, values, step=5):
    return [(at(start + index * step), value) for index, value in enumerate(values)]


def cadence(dates):
    if len(dates) < 3:
        return DEFAULT_CADENCE
    intervals = sorted(b - a for a, b in zip(dates, dates[1:]) if 60 <= b - a <= 15 * 60)
    return intervals[len(intervals) // 2] if intervals else DEFAULT_CADENCE


def excursions(samples, is_low, limit, interval):
    past = (lambda v: v < limit) if is_low else (lambda v: v > limit)
    worse = min if is_low else max
    runs, is_open, previous = [], False, None
    for date, value in samples:
        if previous is not None and date - previous > MAXIMUM_GAP:
            is_open = False
        previous = date
        if not past(value):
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
    return [(start, last + interval, extreme) for start, last, extreme in merged
            if last + interval - start >= MINIMUM_DURATION]


def percentile(values, fraction):
    values = sorted(values)
    if not values:
        return 0.0
    if len(values) == 1:
        return values[0]
    position = fraction * (len(values) - 1)
    lower = int(position)
    upper = min(lower + 1, len(values) - 1)
    weight = position - lower
    return values[lower] + (values[upper] - values[lower]) * weight


def thresholds(samples, days):
    interval = cadence([d for d, _ in samples])
    rows = []
    for limit, is_low in ((VERY_LOW, True), (LOW, True), (HIGH, False), (VERY_HIGH, False)):
        runs = excursions(samples, is_low, limit, interval)
        minutes = sum((end - start) / 60 for start, end, _ in runs)
        rows.append((limit, len(runs), len(runs) / days, minutes / 60 / days,
                     int(math.floor(minutes / len(runs) + 0.5)) if runs else 0))
    return rows


def hours(samples):
    out = []
    for hour in range(24):
        values = [v for d, v in samples if datetime.fromtimestamp(d, ZONE).hour == hour]
        in_range = sum(1 for v in values if LOW <= v <= HIGH)
        out.append((hour, len(values), percentile(values, 0.5), percentile(values, 0.1), percentile(values, 0.25),
                    percentile(values, 0.75), percentile(values, 0.9),
                    in_range / len(values) * 100 if values else 0))
    return out


def day_chart(samples):
    interval = cadence([d for d, _ in samples])
    gap = max(MINIMUM_TRACE_GAP, 3 * interval)
    segments, previous = [], None
    for date, value in samples:
        local = datetime.fromtimestamp(date, ZONE)
        point = (local.hour * 60 + local.minute, value)
        if previous is not None and date - previous <= gap:
            segments[-1].append(point)
        else:
            segments.append([point])
        previous = date
    count = len(samples)
    low = sum(1 for _, v in samples if v < LOW)
    high = sum(1 for _, v in samples if v > HIGH)
    return (segments, sum(v for _, v in samples) / count, low / count * 100, (count - low - high) / count * 100,
            high / count * 100)


def plan(sections, paper, has_readings, chart_days, log_days, insulin):
    pages = ["summary"]
    if "lastSevenDays" in sections:
        pages.append("lastSevenDays")
    if "dailySummary" in sections:
        pages.append("dailySummary")
    if "patterns" in sections and has_readings:
        pages.append("patterns")

    def chunks(name, count, size):
        return ["%s(%d..<%d)" % (name, i, min(i + size, count)) for i in range(0, count, size)]

    if "everyDay" in sections:
        # Six weeks of charts a page on both papers.
        pages += chunks("dayCharts", chart_days, 42)
    if "dataTables" in sections and has_readings:
        pages.append("hourlyTables")
        pages += chunks("dayLog", log_days, 35)
    if "insulinDelivery" in sections and insulin:
        pages.append("insulinDelivery")
    return pages


def week_ranges(days, first_weekday=0):
    """Runs of ascending dates that share a calendar week; `first_weekday` 0 is Monday."""
    ranges, current = [], None
    for index, day in enumerate(days):
        week = day - timedelta(days=(day.weekday() - first_weekday) % 7)
        if week == current:
            ranges[-1][1] = index + 1
        else:
            ranges.append([index, index + 1])
            current = week
    return ranges


def hour_state(values, interval):
    """What an hour is called in the grid of the personal page."""
    enough = max(1, round(15 * 60 / interval))
    low, very_low = sum(v < LOW for v in values), sum(v < VERY_LOW for v in values)
    high, very_high = sum(v > HIGH for v in values), sum(v > VERY_HIGH for v in values)
    if len(values) < enough:
        return "noData"
    if very_low >= enough:
        return "veryLow"
    if low >= enough:
        return "low"
    if very_high * 2 >= len(values):
        return "veryHigh"
    return "high" if high * 2 >= len(values) else "inRange"


def measured_seconds(step, count, end=86400):
    """Time covered by `count` readings every `step` minutes from midnight."""
    dates = [index * step * 60 for index in range(count)]
    gap = max(330, cadence(dates) * 1.1)
    return sum(min(after - before, gap) for before, after in zip(dates, dates[1:] + [end]))


EVERY = ["lastSevenDays", "dailySummary", "patterns", "everyDay", "dataTables", "insulinDelivery"]
STANDARD = ["lastSevenDays", "dailySummary", "patterns", "insulinDelivery"]

if __name__ == "__main__":
    print("plan standard a4", plan(STANDARD, "a4", True, 30, 30, False))
    print("plan every a4", plan(EVERY, "a4", True, 30, 30, True))
    print("plan letter", plan(["everyDay", "dataTables"], "letter", True, 30, 90, True))
    print("plan empty", plan(EVERY, "a4", False, 0, 0, False))

    # Two days, a reading every five minutes, the value given by its index.
    hourly_samples = series(0, [60 + (index * 7) % 200 for index in range(576)])
    for row in hours(hourly_samples):
        if row[0] in (0, 13, 23):
            print("hour", row)

    # A low that goes very low and a high that goes very high; two days.
    values = [100] + [65] * 3 + [50] * 3 + [65] + [100] * 4 + [200] * 3 + [260] * 3 + [200] + [100] * 3 + [66] * 2 + [100]
    for row in thresholds(series(0, values), 2):
        print("threshold", row)

    gapped = [(at(0), 100), (at(5), 65), (at(10), 200), (at(40), 150), (at(60), 150)]
    print("chart", day_chart(gapped))

    print("coverage", 720 / 1440 * 100, 360 / 720 * 100, min(100, 800 / 720 * 100))

    autumn = [datetime(2026, 10, 3) + timedelta(days=index) for index in range(90)]
    weeks = week_ranges(autumn)
    print("weeks", len(weeks), weeks[0], weeks[-1], [(part[0][0], part[-1][1]) for part in (weeks[:6], weeks[6:12], weeks[12:])])
    for values in ([100] * 10 + [65] * 2, [100] * 9 + [65] * 3, [100] * 9 + [50] * 3, [100] * 9 + [65, 65, 50],
                   [100] * 7 + [200] * 5, [100] * 6 + [200] * 6, [200] * 6 + [260] * 6, []):
        print("hour state", hour_state(values, 300))
    print("hour state, every minute", hour_state([100] * 46 + [65] * 14, 60), hour_state([65] * 15, 60))
    print("measured", measured_seconds(1, 360), measured_seconds(5, 288), measured_seconds(15, 96))
