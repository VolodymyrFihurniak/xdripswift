#!/usr/bin/env python3
"""Expected numbers for `SensorHistoryTests` (end of xDrip Tests/SensorSiteLogTests.swift).

A Python port of `SensorHistoryBuilder` (xDrip/SwiftUIViews/Sensor/SensorSiteLog.swift) and of the arithmetic of
`SensorAccuracySummary` it uses. Times are days before `NOW`.
"""

NOW = 1_796_731_200  # 2026-12-08 12:00 UTC
DAY = 86_400
MINIMUM_WITHOUT_READINGS = 3_600


def at(days_ago):
    return NOW - int(days_ago * DAY)


def end_of_use(start, end, last, newer):
    value = next(x for x in (last, end, newer, start) if x is not None)
    limit = end if end is not None else newer
    if limit is not None:
        value = min(value, limit)
    return max(value, start)


def summary(pairs):
    """pairs: (reference, reading) in mg/dL."""
    if not pairs:
        return None
    count = len(pairs)
    absolute = sum(abs(reading - reference) for reference, reading in pairs) / count
    signed = sum(reading - reference for reference, reading in pairs) / count
    mard = sum(abs(reading - reference) / reference for reference, reading in pairs) / count * 100

    def within(limit):
        hits = sum(1 for reference, reading in pairs
                   if abs(reading - reference) <= (limit if reference < 100 else reference * limit / 100))
        return hits / count * 100

    return dict(count=count, mean=absolute, bias=signed, mard=mard, within15=within(15), within20=within(20))


def build(sensors, live, oldest, records):
    """sensors: (id, start, end, last); live/records: {id: [(check, reference, reading)]}."""
    newest_first = sorted(sensors, key=lambda s: (-s[1], s[0]))
    active = next((s[0] for s in newest_first if s[2] is None), None)
    rows, newer = [], None
    for identifier, start, end, last in newest_first:
        current = live.get(identifier, [])
        keys = {pair[0] for pair in current}
        removed = [pair for pair in records.get(identifier, [])
                   if (oldest is None or pair[0] < oldest) and pair[0] not in keys]
        pairs = sorted(removed + current)
        is_active = identifier == active
        until = max(NOW, start) if is_active else end_of_use(start, end, last, newer)
        newer = start
        if not is_active and last is None and not pairs and until - start < MINIMUM_WITHOUT_READINGS:
            continue
        rows.append((identifier, (until - start) / DAY, is_active, bool(removed),
                     summary([(reference, reading) for _, reference, reading in pairs])))
    return rows


print("durations")
for row in build([("active", at(3), None, at(0.001)),
                  ("stopped", at(20), at(5), at(6)),
                  ("mistake", at(40), at(40) + 15 * 60, None),
                  ("orphan", at(60), None, None)], {}, at(20), {}):
    print("  ", row)

print("cleanup")
for row in build([("old", at(40), at(26), at(26.5))],
                 {"old": [(at(27), 150, 165)]},
                 at(30),
                 {"old": [(at(38), 100, 112), (at(35), 200, 181), (at(28), 100, 100)]}):
    print("  ", row)

print("live wins over the kept pair of the same check")
for row in build([("old", at(40), at(26), None)],
                 {"old": [(at(38), 100, 130)]},
                 None,
                 {"old": [(at(38), 100, 112)]}):
    print("  ", row)
