#!/usr/bin/env python3
"""Python port of the Swift `GlucoseAdvancedAnalytics` (xDrip/SwiftUIViews/Reports/ReportModels.swift), written
function by function in the same shape (doubles, UTC days), checked against the JVM run of the unchanged JugglucoNG
Kotlin:

    python3 tools/advanced_metrics_reference/run.py /tmp/JugglucoNG > /tmp/advanced-metrics-vectors.txt
    python3 tools/advanced_metrics_reference/reference.py /tmp/advanced-metrics-vectors.txt
    python3 tools/advanced_metrics_reference/reference.py /tmp/advanced-metrics-vectors-kyiv.txt 2

Prints every vector whose Python value differs from the Kotlin one by more than the tolerance (the Kotlin run
works in 32-bit floats, so 1e-3 is the honest limit) and exits 1 when there is any.
"""
import math
import sys

import datasets

MINUTE = 60_000
DAY = 86_400_000
BANDS = (54.0, 70.0, 180.0, 250.0)
UTC_OFFSET_MS = 0  # the local time zone of the run, a whole number of hours (second command line argument)


def sorted_by_time(points):
    return sorted(points, key=lambda p: p[0])


def cadence(points):
    if len(points) < 3:
        return 5 * MINUTE
    deltas = sorted(b[0] - a[0] for a, b in zip(points, points[1:]) if MINUTE <= b[0] - a[0] <= 15 * MINUTE)
    return deltas[len(deltas) // 2] if deltas else 5 * MINUTE


def percentile(values, fraction):
    if not values:
        return 0.0
    if len(values) == 1:
        return values[0]
    position = min(max(fraction, 0.0), 1.0) * (len(values) - 1)
    lower = int(position)
    upper = min(lower + 1, len(values) - 1)
    return values[lower] + (values[upper] - values[lower]) * (position - lower)


def mean(values):
    return sum(values) / len(values) if values else 0.0


def band_shares(values):
    very_low = low = in_range = high = very_high = 0
    for v in values:
        if v < BANDS[0]:
            very_low += 1
        elif v < BANDS[1]:
            low += 1
        elif v <= BANDS[2]:
            in_range += 1
        elif v <= BANDS[3]:
            high += 1
        else:
            very_high += 1
    n = len(values)
    return [c * 100 / n for c in (very_low, low, in_range, high, very_high)]


def gri(values):
    very_low, low, _, high, very_high = band_shares(values)
    hypo = 3.0 * very_low + 2.4 * low
    hyper = 1.6 * very_high + 0.8 * high
    value = min(max(hypo + hyper, 0.0), 100.0)
    zone = "A" if value < 20 else "B" if value < 40 else "C" if value < 60 else "D" if value < 80 else "E"
    return value, zone, hypo, hyper


def risk(values):
    low_sum = high_sum = 0.0
    counted = 0
    for v in values:
        if v <= 0:
            continue
        f = 1.509 * (math.log(v) ** 1.084 - 5.381)
        r = 10 * f * f
        if f < 0:
            low_sum += r
        else:
            high_sum += r
        counted += 1
    return (low_sum / counted, high_sum / counted) if counted else (0.0, 0.0)


def variability_series(points):
    points = sorted_by_time(points)
    if len(points) <= 8:
        return points
    series = []
    start = 0
    while start < len(points):
        bucket = points[start][0] // (5 * MINUTE)
        end = start + 1
        while end < len(points) and points[end][0] // (5 * MINUTE) == bucket:
            end += 1
        center = points[start + (end - start) // 2]
        series.append([center[0], percentile(sorted(p[1] for p in points[start:end]), 0.5)])
        start = end
    if len(series) <= 2:
        return [tuple(p) for p in series]
    for i in range(1, len(series) - 1):
        previous, current, nxt = series[i - 1][1], series[i][1], series[i + 1][1]
        middle = (previous + nxt) / 2
        if abs(current - middle) >= 18.0 and abs(previous - nxt) <= 9.0:
            series[i][1] = middle
    for i in range(1, len(series)):
        elapsed = max((series[i][0] - series[i - 1][0]) / 60_000, 1.0)
        maximum = 6.0 * elapsed
        delta = series[i][1] - series[i - 1][1]
        if abs(delta) > maximum:
            series[i][1] = series[i - 1][1] + (-maximum if delta < 0 else maximum)
    return [tuple(p) for p in series]


def gvi(series, average, deviation):
    if len(series) < 2:
        return 1.0, "veryStable", 100.0, 0.0
    total = rate_sum = 0.0
    rate_samples = 0
    for a, b in zip(series, series[1:]):
        delta = abs(b[1] - a[1])
        elapsed = (b[0] - a[0]) / 60_000
        total += delta
        if 0 < elapsed < 30:
            rate_sum += delta / elapsed
            rate_samples += 1
    mean_delta = total / max(len(series) - 1, 1)
    cv_factor = max(deviation / average, 0.0) if average > 0 else 0.0
    rate = rate_sum / rate_samples if rate_samples else 0.0
    normalized_delta = min(max(mean_delta / average, 0.0), 1.2) if average > 0 else 0.0
    normalized_rate = min(max(rate / 3.5, 0.0), 1.0)
    value = min(max(1 + cv_factor * 1.1 + normalized_delta * 0.9 + normalized_rate * 0.6, 0.8), 3.0)
    stability = min(max((2.4 - value) / 1.6 * 100, 0.0), 100.0)
    level = "veryStable" if value < 1.25 else "stable" if value < 1.55 else "moderate" if value < 1.90 else "unstable"
    return value, level, stability, rate


def psg(series, average, cv):
    half = len(series) // 2
    first = mean([p[1] for p in series[:half]]) if half > 0 else average
    second = mean([p[1] for p in series[half:]]) if half < len(series) else average
    trend = min(max((first - second) / second, -1.0), 1.0) if second > 0 else 0.0
    confidence = min(max(min(len(series), 288) / 288 * min(max(100 - cv, 0.0), 100.0), 0.0), 100.0)
    state = "low" if average < BANDS[1] else "elevated" if average > BANDS[2] else "unstable" if cv > 36 else "stable"
    return average, state, trend, confidence


def mage(points):
    values = [p[1] for p in variability_series(points)]
    if len(values) < 5:
        return 0.0
    average = mean(values)
    deviation = math.sqrt(sum((v - average) ** 2 for v in values) / len(values))
    if deviation <= 0:
        return 0.0
    extrema = [values[0]]
    for i in range(1, len(values) - 1):
        previous, current, nxt = values[i - 1], values[i], values[i + 1]
        if (current > previous and current >= nxt) or (current < previous and current <= nxt):
            extrema.append(current)
    extrema.append(values[-1])
    amplitudes = [abs(b - a) for a, b in zip(extrema, extrema[1:]) if abs(b - a) > deviation]
    return mean(amplitudes) if amplitudes else 0.0


def modd(points):
    if len(points) < 2:
        return 0.0
    tolerance = max(cadence(points) // 2, 30_000)
    last = len(points) - 1
    total = 0.0
    counted = 0
    index = 0
    for ts, value in points:
        target = ts - DAY
        while index < last and points[index + 1][0] <= target:
            index += 1
        candidate = points[index]
        if index < last and abs(points[index + 1][0] - target) < abs(candidate[0] - target):
            candidate = points[index + 1]
        if abs(candidate[0] - target) <= tolerance:
            total += abs(value - candidate[1])
            counted += 1
    return total / counted if counted else 0.0


def local_days(points):
    """UTC days: [(day number, [indices])] and the hour of each reading."""
    days = []
    hours = []
    for i, (ts, _) in enumerate(points):
        local = ts + UTC_OFFSET_MS
        day = local // DAY
        hours.append((local % DAY) // 3_600_000)
        if not days or days[-1][0] != day:
            days.append((day, []))
        days[-1][1].append(i)
    return days, hours


def dawn_rise(points, days, hours):
    rises = []
    for _, indices in days:
        nadir = None
        for i in indices:
            if hours[i] <= 5 and (nadir is None or points[i][1] < points[nadir][1]):
                nadir = i
        if nadir is None:
            continue
        peak = None
        for i in indices:
            if 4 <= hours[i] <= 9 and points[i][0] > points[nadir][0] and (peak is None or points[i][1] > points[peak][1]):
                peak = i
        if peak is None:
            continue
        rise = points[peak][1] - points[nadir][1]
        if rise > 0:
            rises.append(rise)
    rises.sort()
    return rises[len(rises) // 2] if rises else 0.0


def day_ranges(points, days):
    return [(day, len(indices), sum(1 for i in indices if BANDS[1] <= points[i][1] <= BANDS[2]) * 100 / len(indices))
            for day, indices in days]


def best_streak(ranges, threshold=70.0):
    best = current = 0
    previous = None
    for day, _, percent in ranges:
        consecutive = previous is not None and previous + 1 == day
        current = (current + 1 if consecutive else 1) if percent >= threshold else 0
        best = max(best, current)
        previous = day
    return best


def period_scalars(values):
    if not values:
        return None
    average = mean(values)
    deviation = math.sqrt(sum((v - average) ** 2 for v in values) / len(values))
    return dict(count=len(values), average=average, inRange=band_shares(values)[2],
                cv=deviation / average * 100 if average > 0 else 0.0, gri=gri(values)[0])


def metrics(points, previous_values=None):
    points = sorted_by_time(points)
    values = [p[1] for p in points]
    sorted_values = sorted(values)
    n = len(values)
    average = mean(values)
    series = variability_series(points)
    series_values = [p[1] for p in series]
    series_average = mean(series_values)
    series_deviation = math.sqrt(sum((v - series_average) ** 2 for v in series_values) / len(series_values))
    series_cv = series_deviation / series_average * 100 if series_average > 0 else 0.0
    days, hours = local_days(points)
    out = {}
    out["count"] = n
    out["average"] = average
    out["median"] = (sorted_values[n // 2 - 1] + sorted_values[n // 2]) / 2 if n % 2 == 0 else sorted_values[n // 2]
    out["p25"] = percentile(sorted_values, 0.25)
    out["p75"] = percentile(sorted_values, 0.75)
    out["cadenceMs"] = cadence(points)
    out["variabilityCount"] = len(series)
    out["variabilitySum"] = sum(series_values)
    out["variabilityAvg"] = series_average
    out["variabilityStdDev"] = series_deviation
    out["variabilityCv"] = series_cv
    value, zone, hypo, hyper = gri(values)
    shares = band_shares(values)
    out.update(gri=value, griZone=zone, griHypo=hypo, griHyper=hyper, griVeryLow=shares[0], griLow=shares[1],
               griHigh=shares[3], griVeryHigh=shares[4])
    out["lbgi"], out["hbgi"] = risk(values)
    g = gvi(series, series_average, series_deviation)
    out.update(gvi=g[0], gviLabel={"veryStable": "excellent", "stable": "good", "moderate": "moderate", "unstable": "poor"}[g[1]],
               gviStability=g[2], gviRateOfChange=g[3])
    p = psg(series, average, series_cv)
    out.update(psgBaseline=p[0], psgLabel=p[1], psgTrend=p[2], psgConfidence=p[3])
    out["mage"] = mage(points)
    out["modd"] = modd(points)
    out["dawn"] = dawn_rise(points, days, hours)
    ranges = day_ranges(points, days)
    out["streak"] = best_streak(ranges)
    out["dayCount"] = len(days)
    for threshold in (90.0, 95.0, 97.0, 99.0):
        out[f"streak@{threshold}"] = best_streak(ranges, threshold)
    return out, ranges, points, days


def parse(path):
    vectors = {}
    for line in open(path):
        if line.startswith("VEC|"):
            _, dataset, name, value = line.rstrip("\n").split("|", 3)
            vectors[(dataset, name)] = value
    return vectors


def close(expected, actual):
    try:
        e = float(expected)
    except ValueError:
        return str(expected) == str(actual)
    return abs(e - float(actual)) <= 1e-3 + 1e-5 * abs(e)


def main():
    global UTC_OFFSET_MS
    vectors = parse(sys.argv[1])
    UTC_OFFSET_MS = int(sys.argv[2]) * 3_600_000 if len(sys.argv) > 2 else 0
    checked = bad = 0

    def check(dataset, name, actual):
        nonlocal checked, bad
        key = (dataset, name)
        if key not in vectors:
            return
        checked += 1
        if not close(vectors[key], actual):
            bad += 1
            print(f"MISMATCH {dataset} {name}: kotlin {vectors[key]} python {actual}")

    for name, build in datasets.DATASETS.items():
        out, ranges, points, days = metrics(build())
        for key, value in out.items():
            check(name, key, value)
        for (day, count, percent), (_, indices) in zip(ranges, days):
            date = _date(day)
            expected = vectors.get((name, f"day.{date}"))
            if expected is not None:
                checked += 1
                kotlin_count, kotlin_percent = expected.split("/")[:2]
                if int(kotlin_count) != count or not close(kotlin_percent, percent):
                    bad += 1
                    print(f"MISMATCH {name} day {date}: kotlin {expected} python {count}/{percent}")

    typical = datasets.DATASETS["typical14"]()
    split = typical[0][0] + 7 * DAY
    previous = period_scalars([v for t, v in typical if t < split])
    current = period_scalars([v for t, v in typical if t >= split])
    for tag, scalars in (("previous", previous), ("current", current)):
        for key in ("count", "average", "inRange", "cv", "gri"):
            check("compare", f"{tag}.{key}", scalars[key])
    check("compare", "inRangeDelta", current["inRange"] - previous["inRange"])
    check("compare", "averageDelta", current["average"] - previous["average"])
    check("compare", "cvDelta", current["cv"] - previous["cv"])
    check("compare", "griDelta", current["gri"] - previous["gri"])

    published = [40.0] * 10 + [60.0] * 10 + [120.0] * 60 + [200.0] * 10 + [300.0] * 10
    value, zone, hypo, hyper = gri(published)
    check("published", "gri", value)
    check("published", "zone", zone)
    check("published", "hypo", hypo)
    check("published", "hyper", hyper)
    for level in (40.0, 50.0, 66.0, 112.6, 300.0):
        low, high = risk([level] * 20)
        expected = vectors[("published", f"risk@{level}")].split("/")
        checked += 1
        if not (close(expected[0], low) and close(expected[1], high)):
            bad += 1
            print(f"MISMATCH risk@{level}: kotlin {expected} python {low}/{high}")
    for level, zone_name in ((19.9, "A"), (20.0, "B"), (40.0, "C"), (60.0, "D"), (80.0, "E")):
        check("published", f"zone@{level}", "A" if level < 20 else "B" if level < 40 else "C" if level < 60 else "D" if level < 80 else "E")
    check("published", "deepLbgi", risk([40.0] + [110.0] * 9)[0])
    check("published", "shallowLbgi", risk([66.0] + [110.0] * 9)[0])

    print(f"{checked} vectors compared, {bad} mismatches")
    sys.exit(1 if bad else 0)


def _date(day_number):
    import datetime
    return (datetime.date(1970, 1, 1) + datetime.timedelta(days=day_number)).isoformat()


if __name__ == "__main__":
    main()
