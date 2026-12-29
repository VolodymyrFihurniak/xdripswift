#!/usr/bin/env python3
"""Python port of the pure parts behind the Statistics date ranges, day calendar and durations,
used to compute the numbers in `StatisticsDateRangeAndCalendarTests` (xDrip Tests/GMIStatisticsTests.swift).

Ported: `GlucoseReportWindow`, `GlucoseReportDailySummary.measuredSeconds`, `GlucoseReportDayHeat`,
`GlucoseReportCalendarMonth.make`, `GlucoseReportHourRanges.minutes` and the largest-remainder
allocation of `ProportionalIntegerAllocator`."""

import math
from datetime import date, datetime, time, timedelta, timezone
from zoneinfo import ZoneInfo

ZONE = ZoneInfo("Europe/Kyiv")


def swift_round(x):
    """Swift's `rounded()`: half away from zero (the values here are never negative)."""
    return math.floor(x + 0.5)


def at(y, m, d, hh=0, mm=0):
    return datetime(y, m, d, hh, mm, tzinfo=ZONE).timestamp()


def start_of_day(ts):
    local = datetime.fromtimestamp(ts, ZONE).date()
    return datetime.combine(local, time(), ZONE).timestamp()


def local_date(ts):
    return datetime.fromtimestamp(ts, ZONE).date()


def midnight(d):
    return datetime.combine(d, time(), ZONE).timestamp()


def window_days(first, last, now):
    today = local_date(now)
    one = min(local_date(first), today)
    other = min(local_date(last), today)
    first_day, last_day = min(one, other), max(one, other)
    following = midnight(last_day + timedelta(days=1))
    count = (last_day - first_day).days + 1
    return {"start": midnight(first_day), "end": min(now, following), "lastDay": midnight(last_day),
            "dayCount": count, "isRunningDay": count == 1 and last_day == today}


def expected_readings(w):
    return max(1, swift_round((w["end"] - w["start"]) / 86400 * 288))


def averaging_days(w):
    return max(1.0, (w["end"] - w["start"]) / 86400)


def measured_seconds(dates, end):
    total = 0.0
    for i, d in enumerate(dates):
        nxt = dates[i + 1] if i + 1 < len(dates) else end
        total += min(max(0.0, nxt - d), 330.0)
    return total


def heat(percent):
    p = min(max(percent, 0), 100)
    if p >= 70:
        return ("good", "good", 0)
    if p >= 50:
        return ("middle", "good", (p - 50) / 20)
    if p >= 25:
        return ("poor", "middle", (p - 25) / 25)
    return ("poor", "poor", 0)


def calendar_months(days, first_weekday):
    """`days`: consecutive `date`s; `first_weekday` as Calendar (1 = Sunday)."""
    groups = []
    for d in sorted(days):
        if groups and (groups[-1][-1].year, groups[-1][-1].month) == (d.year, d.month):
            groups[-1].append(d)
        else:
            groups.append([d])
    result = []
    for group in reversed(groups):
        weekday = group[0].isoweekday() % 7 + 1  # Calendar weekday: 1 = Sunday
        result.append(((weekday - first_weekday + 7) % 7, group))
    return result


def allocate(values, total):
    s = sum(values)
    if total <= 0 or s <= 0:
        return [0] * len(values)
    scaled = [v / s * total for v in values]
    out = [math.floor(v) for v in scaled]
    rest = total - sum(out)
    rema = [swift_round((v - math.floor(v)) * 1e9) for v in scaled]
    order = sorted(range(len(values)), key=lambda i: (-rema[i], i))
    for i in order[:max(0, rest)]:
        out[i] += 1
    return out


def hour_minutes(hours, mask, measured):
    effective = mask or (1 << 24) - 1
    if measured is None:
        return sum(1 for i in range(24) if effective & (1 << i)) * 60
    everything = sum(hours)
    if everything == 0:
        return 0
    part = sum(n for i, n in enumerate(hours) if effective & (1 << i))
    return swift_round(measured * part / everything)


def iso(ts):
    return datetime.fromtimestamp(ts, timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def show(name, w):
    print(f"{name}: start {int(w['start'])} ({iso(w['start'])}) end {int(w['end'])} ({iso(w['end'])}) "
          f"lastDay {int(w['lastDay'])} dayCount {w['dayCount']} running {w['isRunningDay']} "
          f"expected {expected_readings(w)} averaging {averaging_days(w)!r}")


print("--- windows")
now = at(2026, 12, 29, 10, 0)
print("now", int(now), iso(now))
show("today", window_days(now, now, now))
show("custom 1..10 Dec", window_days(at(2026, 12, 1, 15, 0), at(2026, 12, 10, 8, 0), now))
show("swapped + future", window_days(at(2027, 1, 5, 12, 0), at(2026, 12, 27, 23, 0), now))
show("one past day", window_days(at(2026, 12, 24, 12, 0), at(2026, 12, 24, 13, 0), now))
spring_now = at(2026, 4, 2, 9, 0)
show("spring forward day", window_days(at(2026, 3, 29, 12, 0), at(2026, 3, 29, 12, 0), spring_now))
autumn_now = at(2026, 10, 28, 9, 0)
show("autumn back day", window_days(at(2026, 10, 25, 12, 0), at(2026, 10, 25, 12, 0), autumn_now))
for days in (7, 14, 90):
    w = {"start": now - days * 86400, "end": now}
    print(f"rolling {days}: start {int(w['start'])} expected {expected_readings(w)} averaging {averaging_days(w)!r}")

print("--- measured seconds")
base = at(2026, 12, 29, 0, 0)
five = [base + 300 * i for i in range(12)]
print("12 five-minute readings, end +1h:", measured_seconds(five, base + 3600))
one = [base + 60 * i for i in range(30)]
print("30 one-minute readings, end +30min:", measured_seconds(one, base + 1800))
gap = [base, base + 300, base + 3600, base + 3900]
print("gap, end +2h:", measured_seconds(gap, base + 7200))
print("last reading just before end:", measured_seconds([base + 86400 - 100], base + 86400))
print("none:", measured_seconds([], base))

print("--- heat")
for p in (100, 70, 69, 60, 50, 37.5, 25, 24.9, 0, -5, 140):
    print(p, heat(p))

print("--- calendar months (Monday first)")
days = [date(2026, 11, 28) + timedelta(days=i) for i in range(8)]  # 28 Nov .. 5 Dec 2026
for blanks, group in calendar_months(days, 2):
    print(blanks, group[0], group[-1], len(group))
print("--- calendar months (Sunday first)")
for blanks, group in calendar_months(days, 1):
    print(blanks, group[0], group[-1], len(group))

print("--- day part minutes")
hours = [0] * 24
hours[1], hours[7], hours[13] = 12, 6, 6
night = ((1 << 6) - 1) << 0
morning = ((1 << 6) - 1) << 6
print("whole day, past:", hour_minutes(hours, 0, None))
print("night, past:", hour_minutes(hours, night, None))
print("night+morning, past:", hour_minutes(hours, night | morning, None))
print("whole day, 600 measured:", hour_minutes(hours, 0, 600))
print("night, 601 measured:", hour_minutes(hours, night, 601))
print("morning, 601 measured:", hour_minutes(hours, morning, 601))
print("evening (no readings), 601 measured:", hour_minutes(hours, ((1 << 6) - 1) << 18, 601))

print("--- buckets")
# low 4.0 %, target 72.0 %, high 24.0 % of 600 measured minutes, and of a day
for total in (600, 1435, 0):
    print(total, allocate([4.0, 72.0, 24.0], total))
print("thirds of 100 minutes:", allocate([1.0, 1.0, 1.0], 100))
