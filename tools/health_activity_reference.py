#!/usr/bin/env python3
"""Reference for the numbers in HealthKitActivityTests (xDrip/Managers/HealthKit/HealthKitActivity.swift).

A line-by-line port of the pure rules: workout duration, intensity from METs, the overlap rule that decides
whether an exercise entry already covers a workout, the import planner, the ledger retention, the chart bucket
width, the heart-rate runs, the blood pressure plausibility and pulse pairing (vectors of Glucy's
HealthConnectBloodPressureTests / HealthConnectHeartRateTests), the grouping of blood pressure markers and the
resting heart rate window and summary. Run it and copy the printed values into the tests; never guess them.

    python3 tools/health_activity_reference.py
"""
import datetime
import math
from zoneinfo import ZoneInfo

DAY = 24 * 60 * 60
WINDOW = 14 * DAY
LEDGER_RETENTION = 15 * DAY
COVERAGE = 120
FUTURE_TOLERANCE = 5 * 60
LIGHT_METS = 3.0
INTENSE_METS = 6.0


def round_away(x):
    """Swift's Double.rounded(): to nearest, ties away from zero (positive values only here)."""
    return math.floor(x + 0.5)


def duration_minutes(start, end):
    return max(round_away((end - start) / 60), 1)


def intensity(mets, type_intensity):
    if mets is None or not math.isfinite(mets) or mets <= 0:
        return type_intensity
    if mets < LIGHT_METS:
        return "light"
    return "moderate" if mets < INTENSE_METS else "intense"


def covers(entry, workout):
    start, minutes = entry
    minutes = min(max(minutes, 0), 24 * 60) if math.isfinite(minutes) else 0
    entry_end = start + minutes * 60
    overlap = min(entry_end, workout["end"]) - max(start, workout["start"])
    needed = min(COVERAGE, (workout["end"] - workout["start"]) / 2)
    return overlap >= needed


def plan(workouts, imported, existing, now):
    result = {"toAdd": [], "alreadyImported": 0, "coveredByEntry": 0, "skipped": 0, "ledger": {}}
    covering = list(existing)
    window_start = now - WINDOW
    latest_start = now + FUTURE_TOLERANCE
    for w in sorted(workouts, key=lambda w: (w["start"], w["id"])):
        if not (w["end"] > w["start"] and w["start"] >= window_start and w["start"] <= latest_start):
            result["skipped"] += 1
            continue
        if w["id"] in imported:
            result["alreadyImported"] += 1
            continue
        result["ledger"][w["id"]] = w["start"]
        if any(covers(e, w) for e in covering):
            result["coveredByEntry"] += 1
            continue
        result["toAdd"].append(w["id"])
        covering.append((w["start"], duration_minutes(w["start"], w["end"])))
    return result


def merged(ledger, additions, now):
    cutoff = now - LEDGER_RETENTION
    out = dict(ledger)
    out.update(additions)
    return {k: v for k, v in out.items() if v >= cutoff}


ALLOWED = [5, 10, 15, 20, 30, 60]


def bucket_minutes(span):
    wanted = span / 60 / 150.0
    for m in ALLOWED:
        if m >= wanted:
            return m
    return ALLOWED[-1]


def heart_rate_runs(points, gap_buckets):
    """points: (date, bpm, half_width); returns the dates of each run."""
    runs, current = [], []
    for p in sorted((p for p in points if math.isfinite(p[1])), key=lambda p: p[0]):
        if current and p[0] - current[-1][0] > (current[-1][2] + p[2]) * gap_buckets:
            runs.append([c[0] for c in current])
            current = []
        current.append(p)
    if current:
        runs.append([c[0] for c in current])
    return runs


def per_minute(steps, start, end):
    return steps / max((end - start) / 60, 1)


# --- body weight (Glucy `HealthConnectActivityImporter.syncLatestWeight`, cases of its
# HealthConnectActivityImporterTests.latestWeightIsImportedOnceAndNewerWeighInReplacesIt / weightImportSkipsStaleRecord)

WEIGHT_MAX_AGE = 30 * DAY
WEIGHT_RANGE = (10.0, 400.0)


def weight_to_apply(kg, date, last_applied, now):
    if not (math.isfinite(kg) and WEIGHT_RANGE[0] <= kg <= WEIGHT_RANGE[1]):
        return None
    if last_applied is not None and date <= last_applied:
        return None
    return kg if date >= now - WEIGHT_MAX_AGE else None


# --- blood pressure (Glucy `HealthConnectBloodPressure` and `pairRestingPulsesToBloodPressure`)

SYSTOLIC = (40, 300)
DIASTOLIC = (20, 200)
PULSE = (25, 250)
PULSE_WINDOW = 60.0


def whole(value, low_high):
    """Rounded half up as Glucy's roundToInt, nil outside the range."""
    if not (math.isfinite(value) and -1 < value < 1000):
        return None
    rounded = round_away(value)
    return rounded if low_high[0] <= rounded <= low_high[1] else None


def reading(identifier, date, systolic, diastolic, source="cuff"):
    high, low = whole(systolic, SYSTOLIC), whole(diastolic, DIASTOLIC)
    if high is None or low is None or low >= high:
        return None
    return {"id": identifier, "date": date, "systolic": high, "diastolic": low, "source": source, "pulse": None}


def pairing(readings, pulses):
    """One pulse per measurement of the same source within a minute; closest pairs first."""
    result = [dict(r, pulse=None) for r in readings]
    candidates = [p for p in pulses if PULSE[0] <= p["bpm"] <= PULSE[1] and p["source"]]
    pairs = []
    for i, r in enumerate(result):
        if not r["source"]:
            continue
        for j, p in enumerate(candidates):
            delta = abs(p["date"] - r["date"])
            if p["source"] == r["source"] and delta <= PULSE_WINDOW:
                pairs.append((delta, r["date"], p["date"], r["id"], p["id"], i, j))
    used = set()
    for delta, _, _, _, _, i, j in sorted(pairs):
        if result[i]["pulse"] is None and j not in used:
            result[i]["pulse"] = candidates[j]["bpm"]
            used.add(j)
    return result


def grouped_pressure(points, minimum_seconds):
    """points: (date, label). Points closer than `minimum_seconds` to the first of their group become the newest."""
    out, group = [], []
    for point in sorted(points, key=lambda p: p[0]):
        if group and point[0] - group[0][0] >= minimum_seconds:
            out.append((group[-1][0], group[-1][1], len(group)))
            group = []
        group.append(point)
    if group:
        out.append((group[-1][0], group[-1][1], len(group)))
    return out


# --- resting heart rate (Statistics)

RESTING = (25.0, 250.0)
COMPARISON_DAYS = 3


def resting_window(period_start, period_end, zone):
    """The first day of the period before, the first day of this period, and the day after its last (midnights)."""
    days = max(1, round_away((period_end - period_start) / DAY))
    last = datetime.datetime.fromtimestamp(period_end - 1, zone).date()
    first = last - datetime.timedelta(days=days - 1)
    midnight = lambda d: datetime.datetime(d.year, d.month, d.day, tzinfo=zone).timestamp()
    return midnight(first - datetime.timedelta(days=days)), midnight(first), midnight(last + datetime.timedelta(days=1))


def resting_summary(days, previous_start, start, end):
    """days: (midnight, bpm)."""
    plausible = [d for d in days if RESTING[0] <= d[1] <= RESTING[1]]
    current = sorted(d for d in plausible if start <= d[0] < end)
    previous = [d for d in plausible if previous_start <= d[0] < start]
    if not current:
        return None
    average = sum(d[1] for d in current) / len(current)
    comparable = (len(current) >= COMPARISON_DAYS and len(previous) >= COMPARISON_DAYS
                  and len(previous) * 10 >= len(current) * 6)
    previous_average = sum(d[1] for d in previous) / len(previous) if comparable else None
    return {"days": [d[0] for d in current], "average": average, "lowest": min(d[1] for d in current),
            "highest": max(d[1] for d in current), "previous": previous_average}


class Body:
    """What `HealthWeightImport.apply` keeps in UserDefaults."""

    def __init__(self):
        self.weight, self.applied = None, None

    def apply(self, kg, date, now):
        value = weight_to_apply(kg, date, self.applied, now)
        if value is None:
            return False
        self.weight, self.applied = value, date
        return True


if __name__ == "__main__":
    print("duration (s -> min):", {s: duration_minutes(0, s) for s in (29, 31, 90, 1900, 3600, 4510)})
    print("intensity:", {str(m): intensity(m, "moderate") for m in (2.9, 3.0, 5.99, 6.0, None, 0, float("nan"))},
          "| type light, 7 METs ->", intensity(7.0, "light"), "| type intense, 1.5 METs ->", intensity(1.5, "intense"))

    now = 1_800_000_000.0
    # --- imports once
    a = {"id": "A", "start": now - 3 * 3600, "end": now - 3 * 3600 + 45 * 60}
    b = {"id": "B", "start": now - 26 * 3600, "end": now - 26 * 3600 + 20 * 60}
    first = plan([a, b], set(), [], now)
    print("first pass:", first["toAdd"], sorted(first["ledger"]), "durations A, B =",
          duration_minutes(a["start"], a["end"]), duration_minutes(b["start"], b["end"]))
    second = plan([a, b], {"A", "B"}, [], now)
    print("second pass:", second["toAdd"], second["alreadyImported"])

    # --- covered by an entry
    covered = plan([a], set(), [(a["start"] + 120, 30.0)], now)
    print("covered by entry (2 min after start, 30 min):", covered["toAdd"], covered["coveredByEntry"], sorted(covered["ledger"]))

    # --- touching workouts: the first entry is 31 minutes (rounded up from 30 min 40 s), the next starts 20 s before it ends
    t0 = now - 5 * 3600
    c = {"id": "C", "start": t0 + 1840, "end": t0 + 1840 + 1200}
    touching = plan([c], set(), [(t0, 31.0)], now)
    print("touching (overlap 20 s of 120 needed):", touching["toAdd"], touching["coveredByEntry"],
          "| overlap/needed =", min(t0 + 31 * 60, c["end"]) - max(t0, c["start"]), min(COVERAGE, 600))
    # a one-minute workout overlapped for 40 s: half of 60 s is 30 s -> covered
    d = {"id": "D", "start": t0 + 7200, "end": t0 + 7260}
    short = plan([d], set(), [(t0 + 7200 - 20, 1.0)], now)  # entry runs t0+7180 .. t0+7240: overlap 40 s
    print("short workout, overlap 40 of 30 needed:", short["toAdd"], short["coveredByEntry"])

    # --- phone and watch record one session
    phone = {"id": "P", "start": now - 4 * 3600, "end": now - 4 * 3600 + 30 * 60}
    watch = {"id": "W", "start": now - 4 * 3600 + 60, "end": now - 4 * 3600 + 60 + 28 * 60}
    both = plan([watch, phone], set(), [], now)
    print("phone + watch:", both["toAdd"], both["coveredByEntry"], sorted(both["ledger"]))

    # --- window and invalid
    old = {"id": "OLD", "start": now - 15 * DAY, "end": now - 15 * DAY + 1800}
    edge = {"id": "EDGE", "start": now - 14 * DAY, "end": now - 14 * DAY + 1800}
    flat = {"id": "FLAT", "start": now - 3600, "end": now - 3600}
    future = {"id": "FUT", "start": now + 600, "end": now + 2400}
    soon = {"id": "SOON", "start": now + 240, "end": now + 1800}
    limits = plan([old, edge, flat, future, soon], set(), [], now)
    print("window/invalid:", limits["toAdd"], "skipped", limits["skipped"])

    # --- ledger
    led = merged({"old": now - 16 * DAY, "recent": now - DAY, "edgeKeep": now - 15 * DAY}, {"new": now}, now)
    print("ledger keys:", sorted(led))

    # --- buckets
    print("bucket minutes:", {h: bucket_minutes(h * 3600) for h in (1, 6, 12, 12.5, 13, 24, 72, 168, 500)})

    # --- heart rate runs: 5-minute buckets (half width 150 s), minutes 0, 5, 10, 25, 50, 55
    pts = [(m * 60.0, 70.0, 150.0) for m in (0, 5, 10, 25, 50, 55)]
    print("hr runs (minutes):", [[int(x // 60) for x in r] for r in heart_rate_runs(pts, 3)])
    pts2 = [(0.0, 70.0, 150.0), (300.0, float("nan"), 150.0), (600.0, 72.0, 150.0)]
    print("hr runs with a NaN:", [[int(x // 60) for x in r] for r in heart_rate_runs(pts2, 3)])
    print("steps per minute:", per_minute(300, 0, 600), per_minute(5, 0, 30), per_minute(90, 0, 300))

    # --- body weight
    body = Body()
    results = [body.apply(80, now - 3600, now), body.apply(80, now - 3600, now)]
    body.weight = 77  # typed by hand: the same weigh-in does not come back
    results.append(body.apply(80, now - 3600, now))
    typed = body.weight
    results += [body.apply(79.5, now - 60, now), body.apply(5, now, now)]
    print("weight once/again/typed/newer/implausible:", results, "typed kept", typed, "end", body.weight)

    stale = Body()
    earlier = now - 40 * DAY
    results = [stale.apply(80, now - 31 * DAY, now), stale.apply(80, earlier, earlier + 3600),
               stale.apply(81, now - 31 * DAY, now), stale.apply(79.5, now - 3600, now)]
    print("weight stale/first/stale-newer/fresh:", results, "end", stale.weight)

    print("weight limits:", {str(k): weight_to_apply(k, now, None, now) for k in (10, 400, 9.9, 400.1, float("nan"), float("inf"))},
          "| 30 d old:", weight_to_apply(70, now - 30 * DAY, None, now),
          "| 30 d + 1 s:", weight_to_apply(70, now - 30 * DAY - 1, None, now),
          "| equal to applied:", weight_to_apply(70, now, now, now), "| older than applied:", weight_to_apply(70, now - 1, now, now))

    # --- blood pressure
    bp = 1_700_000_000.0
    for values in ((131.6, 84.4), (124.2, 79.8), (100, 100), (80, 120), (129, 82), (39.5, 19.5), (39.4, 20),
                   (300.4, 199), (300.5, 199), (200.4, 200.4), (float("nan"), 80), (120, float("inf"))):
        r = reading("x", bp, *values)
        print("reading", values, "->", None if r is None else (r["systolic"], r["diastolic"]))
    beurer, watch = "com.beurer.healthmanagerpro", "com.sec.android.app.shealth"
    bp1 = {"id": "bp-1", "date": bp, "systolic": 128, "diastolic": 82, "source": beurer, "pulse": None}
    bp2 = {"id": "bp-2", "date": bp + 50, "systolic": 124, "diastolic": 79, "source": beurer, "pulse": None}
    pulse = lambda identifier, at, bpm, source: {"id": identifier, "date": bp + at, "bpm": bpm, "source": source}
    single = [pulse("rhr-2", 50, 72, beurer)]
    both = [pulse("rhr-1", 0, 66, beurer), pulse("rhr-2", 50, 72, beurer)]
    print("pairing single:", [r["pulse"] for r in pairing([bp1, bp2], single)])
    print("pairing two:", [r["pulse"] for r in pairing([bp1, bp2], both)])
    print("pairing after deletion:", [r["pulse"] for r in pairing(pairing([bp1, bp2], both), single)])
    one = dict(bp1, id="bp-1", systolic=126, diastolic=80)
    mixed = [pulse("rhr-watch", 5, 60, watch), pulse("rhr-far", 61, 75, beurer), pulse("rhr-near", 10, 72, beurer),
             pulse("rhr-mid", -25, 70, beurer), pulse("rhr-bad", 1, 999, beurer)]
    print("pairing mixed:", [r["pulse"] for r in pairing([one], mixed)])
    print("pairing other source / too far:",
          [r["pulse"] for r in pairing([one], [pulse("rhr-watch", 0, 58, watch), pulse("rhr-far", 61, 72, beurer)])])
    print("pairing window edge 60/60.5:", [r["pulse"] for r in pairing([one], [pulse("a", 60, 70, beurer)])],
          [r["pulse"] for r in pairing([one], [pulse("a", -60.5, 70, beurer)])])
    print("pairing limits 25/250/24/251:", [pairing([one], [pulse("a", 0, v, beurer)])[0]["pulse"] for v in (25, 250, 24, 251)])
    print("pairing no source:", [r["pulse"] for r in pairing([dict(one, source="")], [pulse("a", 0, 70, "")])])

    # --- marker grouping: minutes 0, 3, 9, 12, 30 with 10 minutes
    marks = [(bp + m * 60, m) for m in (30, 0, 9, 3, 12)]
    print("grouping 10 min:", [(int((d - bp) // 60), label, count) for d, label, count in grouped_pressure(marks, 600)])
    print("grouping nothing:", grouped_pressure([], 600))

    # --- resting heart rate
    for name, start, end, zone in (("UTC 7 d", 1_796_731_200 - 7 * DAY, 1_796_731_200 + 0, "UTC"),
                                   ("UTC 7 d mid-day", 1_796_731_200 - 7 * DAY + 45_000, 1_796_731_200 + 45_000, "UTC"),
                                   ("Kyiv 14 d over DST", None, None, "Europe/Kyiv")):
        tz = ZoneInfo(zone)
        if start is None:
            end = datetime.datetime(2027, 4, 2, 12, 0, tzinfo=tz).timestamp()
            start = end - 14 * DAY
        previous_start, first, after = resting_window(start, end, tz)
        fmt = lambda t: datetime.datetime.fromtimestamp(t, tz).isoformat()
        print("window", name, "start", fmt(start), "end", fmt(end), "->", fmt(previous_start), fmt(first), fmt(after),
              "timestamps", previous_start, first, after)

    previous_start, first, after = resting_window(1_796_731_200 - 7 * DAY + 45_000, 1_796_731_200 + 45_000, ZoneInfo("UTC"))
    day = lambda i: first + i * DAY
    current = [(day(0), 60.0), (day(1), 58.0), (day(3), 62.0), (day(6), 56.0), (day(2), 400.0), (day(7), 90.0)]
    before = [(day(-7), 64.0), (day(-4), 62.0), (day(-1), 63.0), (day(-8), 20.0)]
    print("summary with comparison:", resting_summary(current + before, previous_start, first, after))
    print("summary, previous too few (2):", resting_summary(current + before[:2], previous_start, first, after))
    print("summary, previous 3 of 5 (60 %):", resting_summary(current[:4] + [(day(4), 61.0)] + before, previous_start, first, after))
    six = [(day(i), 50.0 + i) for i in range(6)]
    print("summary, previous 3 of 6 (50 %):", resting_summary(six + before, previous_start, first, after))
    print("summary, current 2 days:", resting_summary(current[:2] + before, previous_start, first, after))
    print("summary, nothing now:", resting_summary(before, previous_start, first, after))
