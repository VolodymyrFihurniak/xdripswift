#!/usr/bin/env python3
"""Python port of `GlucoseChartExtremes` (xDrip/SwiftUIViews/GlucoseChart/GlucoseChartView.swift), the lowest and
highest reading labels of the chart. It prints the numbers `GlucoseChartExtremesTests` expects.

Rects are (x, y, width, height) with y growing downwards, as on screen.
"""

LABEL_HEIGHT = 16.0
INSET = 6.0
GAP = 4.0
CLEARANCE = 6.0


def label_width(text):
    return 6.0 + sum(8.4 if c.isdigit() else 4.2 for c in text)


def marks(values, text):
    highest = lowest = None
    for index, value in enumerate(values):
        if not (value == value and value not in (float("inf"), float("-inf")) and value > 0):
            continue
        if highest is None or value > values[highest]:
            highest = index
        if lowest is None or value < values[lowest]:
            lowest = index
    if highest is None:
        return []
    result = [("highest", highest, values[highest])]
    if text(values[lowest]) != text(values[highest]):
        result.append(("lowest", lowest, values[lowest]))
    return result


def intersects(a, b):
    return a[0] < b[0] + b[2] and b[0] < a[0] + a[2] and a[1] < b[1] + b[3] and b[1] < a[1] + a[3]


def frame(kind, point, width, plot):
    px, py = point
    top, bottom = plot[1], plot[1] + plot[3]
    center = min(max(py, top + LABEL_HEIGHT / 2), bottom - LABEL_HEIGHT / 2)
    label = [plot[0] + INSET, center - LABEL_HEIGHT / 2, width, LABEL_HEIGHT]
    if not (px >= label[0] - CLEARANCE and px <= label[0] + label[2] + GAP):
        return label
    offset = LABEL_HEIGHT / 2 + CLEARANCE
    moved = py + (-offset if kind == "highest" else offset)
    if moved - LABEL_HEIGHT / 2 >= top and moved + LABEL_HEIGHT / 2 <= bottom:
        label[1] = moved - LABEL_HEIGHT / 2
    else:
        label[0] = px + CLEARANCE
    return label


def placements(anchors, plot):
    """anchors: [(kind, (x, y), width)]; returns [(kind, frame, line_y, line or None)]"""
    frames = [frame(kind, point, width, plot) for kind, point, width in anchors]
    kinds = [a[0] for a in anchors]
    if "highest" in kinds and "lowest" in kinds:
        t, b = kinds.index("highest"), kinds.index("lowest")
        grown = [frames[t][0], frames[t][1] - 1, frames[t][2], frames[t][3] + 2]
        if intersects(grown, frames[b]):
            distance = LABEL_HEIGHT + 1
            middle = (frames[t][1] + frames[b][1] + LABEL_HEIGHT) / 2
            upper = max(min(middle - distance / 2, plot[1] + plot[3] - LABEL_HEIGHT / 2 - distance),
                        plot[1] + LABEL_HEIGHT / 2)
            frames[t][1] = upper - LABEL_HEIGHT / 2
            frames[b][1] = upper + distance - LABEL_HEIGHT / 2
    result = []
    for (kind, (px, py), _), label in zip(anchors, frames):
        on_line = label[1] <= py <= label[1] + label[3]
        start = label[0] + label[2] + GAP if on_line else plot[0] + INSET
        result.append((kind, tuple(round(v, 2) for v in label), py,
                       (round(start, 2), px) if start < px else None))
    return result


PLOT = (0.0, 0.0, 300.0, 200.0)
W = label_width("100")


def show(name, anchors):
    print(name)
    for placement in placements(anchors, PLOT):
        print("   ", placement)


if __name__ == "__main__":
    whole = lambda v: str(int(round(v)))
    print("labelWidth 12.4 =", round(label_width("12.4"), 2), "100 =", round(W, 2))
    print("marks", marks([120, 180, 180, 90, 90, 150], whole))
    print("marks skips", marks([0, float("nan"), 100, -5], whole))
    print("marks same text", marks([100.2, 100.4], whole))
    print("marks empty", marks([], whole))

    show("level with the readings", [("highest", (150, 40), W), ("lowest", (250, 160), W)])
    show("reading under its value", [("highest", (10, 40), W), ("lowest", (8, 160), W)])
    show("no room above", [("highest", (10, 5), W)])
    show("lines close", [("highest", (200, 100), W), ("lowest", (250, 104), W)])
    show("lines close at the top", [("highest", (200, 4), W), ("lowest", (250, 6), W)])
