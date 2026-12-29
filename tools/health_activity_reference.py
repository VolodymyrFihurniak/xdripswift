#!/usr/bin/env python3
"""Reference for the numbers in HealthKitActivityTests (xDrip/Managers/HealthKit/HealthKitActivity.swift).

A line-by-line port of the pure rules: workout duration, intensity from METs, the overlap rule that decides
whether an exercise entry already covers a workout, the import planner, the ledger retention, the chart bucket
width and the heart-rate runs. Run it and copy the printed values into the tests; never guess them.

    python3 tools/health_activity_reference.py
"""
import math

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
