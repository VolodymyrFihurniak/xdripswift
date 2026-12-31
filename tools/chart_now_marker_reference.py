#!/usr/bin/env python3
"""Python port of `GlucoseChartNowMarker` (xDrip/SwiftUIViews/GlucoseChart/GlucoseChartView.swift): where the line at
"now", its IOB and COB capsules go on the Home chart, which IOB the blue capsule shows, and the values the dots are read
from. It prints the numbers `GlucoseChartNowMarkerTests` expects.

Rects are (x, y, width, height) with y growing downwards, as on screen.
"""

CAPSULE_HEIGHT = 22.0
SPACING = 3.0
GAP = 6.0
BOTTOM_INSET = 3.0
MARGIN = 2.0
LINE_OVERHANG = 4.0
HIGHEST_SHARE = 0.35
EPSILON = 0.01
MAXIMUM_READING_AGE = 10 * 60
MAXIMUM_CURVE_GAP = 5 * 60


def overlaps(a, b):
    return (a[0] < b[0] + b[2] - EPSILON and b[0] < a[0] + a[2] - EPSILON
            and a[1] < b[1] + b[3] - EPSILON and b[1] < a[1] + a[3] - EPSILON)


def placement(plot, anchor_x, sizes, obstacles=(), insulin_y=None, carbs_y=None, minimum_x=0.0):
    min_x, min_y, width_of_plot, height_of_plot = plot
    max_x, max_y = min_x + width_of_plot, min_y + height_of_plot
    height = sum(h for _, h in sizes) + SPACING * max(len(sizes) - 1, 0)
    width = max((w for w, _ in sizes), default=0.0)
    anchor = min(max(anchor_x, min_x), max_x)
    on_left = anchor - GAP - width >= minimum_x or anchor + GAP + width > max_x

    def frames(top):
        y, result = top, []
        for w, h in sizes:
            x = max(anchor - GAP - w, minimum_x) if on_left else anchor + GAP
            result.append((x, y, w, h))
            y += h + SPACING
        return result

    kept_clear = [(x - MARGIN, y - MARGIN, w + 2 * MARGIN, h + 2 * MARGIN) for x, y, w, h in obstacles]
    lowest = max_y - BOTTOM_INSET - height
    highest = min_y + height_of_plot * HIGHEST_SHARE
    candidates = [lowest]
    offset = 0.0
    for _, h in sizes:
        candidates += [y - MARGIN - h - offset for _, y, _, _ in obstacles]
        offset += h + SPACING
    free = next((top for top in sorted((c for c in candidates if highest <= c <= lowest), reverse=True)
                 if not any(overlaps(f, o) for f in frames(top) for o in kept_clear)), None)
    capsules = frames(free if free is not None else max(lowest, min_y)) if sizes else []
    ys = [f[1] for f in capsules] + [y for y in (insulin_y, carbs_y) if y is not None]
    line_top = min(min(ys, default=lowest), max_y) - LINE_OVERHANG
    return capsules, (max(line_top, min_y), max_y)


def anchor_age(latest_age):
    """Seconds before now of the point the line stands at, for a newest reading of that age (None: no reading)."""
    if latest_age is not None and latest_age <= MAXIMUM_READING_AGE:
        return max(latest_age, 0)
    return 0


def iob(curves, is_local, curve_units, has_doses, shows_metric, metric):
    if curves and is_local:
        if curve_units is None:
            return "hidden"
        return curve_units if has_doses or shows_metric else "hidden"
    if not shows_metric:
        return "hidden"
    return "unavailable" if metric is None else metric


def value(points, at):
    """points: (time, value, segment), ascending; the value at `at` on the drawn curve."""
    for (t0, v0, s0), (t1, v1, s1) in zip(points, points[1:]):
        if s0 == s1 and t0 <= at <= t1:
            return v0 + (v1 - v0) * ((at - t0) / (t1 - t0) if t1 > t0 else 0)
    near = [(abs(t - at), v) for t, v, _ in points if abs(t - at) <= MAXIMUM_CURVE_GAP]
    return min(near)[1] if near else None


def show(name, result):
    capsules, line = result
    print(f"{name}: capsules={[tuple(round(v, 3) for v in f) for f in capsules]} line={tuple(round(v, 3) for v in line)}")


if __name__ == "__main__":
    plot = (0, 0, 360, 400)
    two = [(80, 22), (60, 22)]
    show("bottom", placement(plot, 250, two, insulin_y=370, carbs_y=385, minimum_x=46))
    show("dot above", placement(plot, 250, two, insulin_y=300, carbs_y=385, minimum_x=46))
    low = [(196, 366, 8, 8), (216, 368, 8, 8), (236, 372, 8, 8)]
    show("low readings", placement(plot, 250, two, obstacles=low, insulin_y=370, minimum_x=46))
    show("reading beside the stack", placement(plot, 250, two, obstacles=[(246, 366, 8, 8)], minimum_x=46))
    show("above an obstacle only", placement(plot, 250, two, obstacles=[(200, 200, 30, 44)], minimum_x=46))
    show("near the left edge", placement(plot, 80, two, minimum_x=46))
    show("right side, forecast", placement(plot, 60, two, obstacles=[(70, 366, 6, 6)], minimum_x=46))
    show("neither side fits", placement((0, 0, 130, 200), 90, [(80, 22)], minimum_x=46))
    show("nothing free", placement(plot, 250, two, obstacles=[(150, 0, 100, 400)], minimum_x=46))
    show("anchor past the plot", placement(plot, 400, [(70, 22)], minimum_x=46))
    show("no capsules", placement(plot, 250, [], insulin_y=350, carbs_y=390, minimum_x=46))
    print("anchor age:", [anchor_age(a) for a in (None, 180, 600, 601, -30)])
    print("iob:", iob(True, True, 2.9, True, True, 3.79), iob(True, True, None, True, True, 3.79),
          iob(True, True, 0, False, True, None), iob(True, True, 0, False, False, None),
          iob(True, True, 0, True, False, None), iob(False, True, None, False, True, 3.79),
          iob(False, True, None, False, True, None), iob(False, True, 2.9, True, False, 3.79),
          iob(True, False, 2.9, True, True, 1.5))
    curve = [(0, 1.0, 0), (300, 2.0, 0), (600, 4.0, 0), (1800, 3.0, 1), (2100, 1.0, 1)]
    print("value:", [value(curve, t) for t in (0, 150, 450, 700, 900, 1200, 1950, 2400, 2401, -300, -301)])
