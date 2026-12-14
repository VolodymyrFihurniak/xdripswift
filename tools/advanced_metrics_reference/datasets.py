#!/usr/bin/env python3
"""Synthetic glucose series shared by the Kotlin harness, `reference.py` and the Swift tests.

Everything is integer arithmetic (a 31-bit LCG, a linear hourly profile, whole mg/dL), so the Swift
generator in `AdvancedGlucoseMetricsTests` reproduces these series exactly. Times are UTC.
"""

HOURLY_PROFILE = [95, 92, 90, 88, 90, 100, 120, 150, 170, 160, 140, 130,
                  135, 150, 165, 155, 140, 130, 150, 175, 160, 140, 120, 105]
DAY_MS = 86_400_000
MINUTE_MS = 60_000
# 2026-03-02T00:00:00Z, a Monday.
START_MS = 1_772_409_600_000


class Lcg:
    def __init__(self, seed):
        self.state = seed

    def next(self):
        self.state = (self.state * 1103515245 + 12345) & 0x7FFFFFFF
        return self.state

    def below(self, n):
        return (self.next() >> 8) % n


def profile(minute_of_day):
    hour, minute = divmod(minute_of_day, 60)
    nxt = HOURLY_PROFILE[(hour + 1) % 24]
    return (HOURLY_PROFILE[hour] * 60 + (nxt - HOURLY_PROFILE[hour]) * minute) // 60


def synthetic(days, step_minutes, seed, start_ms=START_MS, with_gaps=True):
    """[(timestamp_ms, mg/dL)] for `days` days starting at `start_ms` (a UTC midnight)."""
    rng = Lcg(seed)
    points = []
    for day in range(days):
        shift = rng.below(41) - 20
        for minute in range(0, 1440, step_minutes):
            noise = rng.below(15) - 7
            value = profile(minute) + shift + noise
            if day % 4 == 1 and 180 <= minute < 225:
                value -= 55
            if day % 5 == 2 and 780 <= minute < 840:
                value += 120
            value = max(40, min(320, value))
            if with_gaps and ((day == 3 and 600 <= minute < 840) or (day == 9 and minute < 300)):
                continue
            points.append((start_ms + day * DAY_MS + minute * MINUTE_MS, value))
    return points


def flat(count, step_minutes, value, start_ms=START_MS):
    return [(start_ms + i * step_minutes * MINUTE_MS, value) for i in range(count)]


def swings(count=40):
    """JugglucoNG test: 60 mg/dL swings every five readings, 5-minute cadence."""
    return [(START_MS + 8 * 60 * MINUTE_MS + i * 5 * MINUTE_MS, 90 if (i // 5) % 2 == 0 else 150) for i in range(count)]


def repeating_days():
    """Two identical days, 5-minute cadence."""
    one_day = [100 + (i % 24) for i in range(288)]
    return [(START_MS + i * 5 * MINUTE_MS, v) for i, v in enumerate(one_day + one_day)]


def shifted_second_day(minutes_late):
    """Day one flat 100, day two flat 130 and `minutes_late` minutes late (JugglucoNG MODD tests)."""
    first = [(START_MS + i * 5 * MINUTE_MS, 100) for i in range(288)]
    second = [(START_MS + DAY_MS + minutes_late * MINUTE_MS + i * 5 * MINUTE_MS, 130) for i in range(288)]
    return first + second


def dawn_climb():
    """JugglucoNG test: flat 90 until 04:00, then +1.25 per reading, 108 readings. Whole numbers only
    here (the original uses fractions): +1 per reading from index 48 on."""
    values = [90 if i // 12 < 4 else 90 + (i - 48) for i in range(108)]
    return [(START_MS + i * 5 * MINUTE_MS, v) for i, v in enumerate(values)]


def thinned(days, step_minutes, seed, drop_seed, drop_in=10):
    """`synthetic` with about one reading in `drop_in` removed, so 5-minute buckets of a 1-minute sensor hold 2 to 5 readings."""
    rng = Lcg(drop_seed)
    return [point for point in synthetic(days, step_minutes, seed, with_gaps=False) if rng.below(drop_in) != 0]


def edges():
    """Hand-made 5-minute series that exercises the noise rules: a lone spike (160), a jump of 80 mg/dL
    (clipped to 6 mg/dL per minute), a drop of 90 and a second spike (150) between 94 and 96."""
    values = [100] * 3 + [160] + [100] * 6 + [180] * 10 + [90] * 5 + [95, 94, 150, 96, 97] + [100] * 6
    return [(START_MS + 8 * 60 * MINUTE_MS + i * 5 * MINUTE_MS, v) for i, v in enumerate(values)]


DATASETS = {
    "typical14": lambda: synthetic(14, 5, 20260302),
    "minute3": lambda: synthetic(3, 1, 777, with_gaps=False),
    "flat40": lambda: flat(40, 5, 110),
    "swings40": swings,
    "repeating": repeating_days,
    "late3": lambda: shifted_second_day(3),
    "late1": lambda: shifted_second_day(1),
    "dawn": dawn_climb,
    "thinned2": lambda: thinned(2, 1, 4242, 99),
    "edges": edges,
}

if __name__ == "__main__":
    import sys
    out = sys.argv[1]
    import os
    os.makedirs(out, exist_ok=True)
    for name, build in DATASETS.items():
        with open(os.path.join(out, name + ".csv"), "w") as handle:
            for ts, value in build():
                handle.write(f"{ts},{value}\n")
        print(name, len(build()))
