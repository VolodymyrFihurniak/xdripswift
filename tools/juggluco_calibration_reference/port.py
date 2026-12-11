#!/usr/bin/env python3
"""Python port of `Sibionics2JugglucoCalibrationMath` (Sibionics2Configuration.swift), line by line.

Used by run.py to check the Swift logic against JugglucoNG's unchanged Kotlin `CalibrationMath` on the JVM
(fixed scenarios and 200 seeded random ones). It mirrors the Swift code, not the Kotlin, so a mistake made
while translating Kotlin to Swift shows up as a difference. Plain floats: Kotlin and Swift both use Double.
"""
import math

HOUR = 3600.0
ENSEMBLE_DISPERSION_FRACTION = 0.05
NEAREST_TIME_HOURS = 6.0
FIT_DENOMINATOR_EPSILON = 1e-14
SCALE_FLOOR_FRACTION = 0.02
ROBUST_MAD_FLOOR_FRACTION = 0.0005
MMOL_TO_MGDL = 18.01801801801802

# (past, future) half-life multipliers of Sibionics2CalibrationWeighting.halfLifeScale
HALF_LIFE_SCALE = {"fresh": (0.45, 0.65), "balanced": (1.0, 1.0), "stable": (1.75, 1.25)}


def clamp(v, lo, hi):
    return min(max(v, lo), hi)


def median(values):
    if not values:
        return 0.0
    s = sorted(values)
    m = len(s) // 2
    return (s[m - 1] + s[m]) / 2 if len(s) % 2 == 0 else s[m]


def reference_scale(points, target):
    return max(median([abs(x - target) for x, _, _ in points]), abs(target) * SCALE_FLOOR_FRACTION, 1e-9)


def blended_anchor_offset(points, target, target_time, scale):
    if not points:
        return None
    influences = [1 / (1 + abs(x - target) / scale + abs(t - target_time) / (NEAREST_TIME_HOURS * HOUR))
                  for x, _, t in points]
    total = 0.0
    for i in influences:
        total += i
    if not total > 1e-9:
        return None
    acc = 0.0
    for (x, y, _), i in zip(points, influences):
        acc += i * (y - x)
    return acc / total


def nearest_distances(points, target, target_time, scale):
    return (min(abs(x - target) / scale for x, _, _ in points),
            min(abs(t - target_time) / HOUR for _, _, t in points))


def temporal_weight(point, target_time, past, future, weighting):
    delta = (target_time - point[2]) / HOUR
    is_past = delta >= 0
    half = (past if is_past else future) * HALF_LIFE_SCALE[weighting][0 if is_past else 1]
    return math.pow(0.5, abs(delta) / max(half, 0.1))


def weighted_offset(points, weights):
    sw = so = 0.0
    for (x, y, _), w in zip(points, weights):
        w = max(w, 0)
        sw += w
        so += (y - x) * w
    if not sw > 1e-9:
        return sum(y - x for x, y, _ in points) / len(points)
    return so / sw


def weighted_linear_model(points, weights, lo, hi):
    if len(points) != len(weights) or not points:
        return None
    sw = swx = swy = 0.0
    for (x, y, _), w in zip(points, weights):
        w = max(w, 0)
        sw += w
        swx += w * x
        swy += w * y
    if not sw > 1e-9:
        return None
    mean_x, mean_y = swx / sw, swy / sw
    sxx = sxy = 0.0
    for (x, y, _), w in zip(points, weights):
        w = max(w, 0)
        dx = x - mean_x
        sxx += w * dx * dx
        sxy += w * dx * (y - mean_y)
    if sxx <= FIT_DENOMINATOR_EPSILON * sw * mean_x * mean_x:
        return None
    slope = clamp(sxy / sxx, lo, hi)
    intercept = mean_y - slope * mean_x
    if not (math.isfinite(slope) and math.isfinite(intercept)):
        return None
    return slope, intercept


def local_proximity_weights(target, target_time, points, scale, past, future, weighting):
    out = []
    for p in points:
        tw = temporal_weight(p, target_time, past, future, weighting)
        prox = 1 / (1 + math.pow(abs(p[0] - target) / scale, 2))
        out.append(max(tw * prox, 1e-4))
    return out


def dominance(weights):
    return max(weights) / max(sum(weights), 1e-6)


def sane_weighted_ols(target, tt, points, weighting):
    newest = max(p[2] for p in points)
    weights = []
    for p in points:
        w = temporal_weight(p, tt, 18, 6, weighting)
        weights.append(w * 1.25 if p[2] == newest else w)
    model = weighted_linear_model(points, weights, 0.65, 1.35)
    regression = model[0] * target + model[1] if model else target + weighted_offset(points, weights)
    scale = reference_scale(points, target)
    offset = blended_anchor_offset(points, target, tt, scale)
    if offset is None:
        return regression
    dx, dt = nearest_distances(points, target, tt, scale)
    snap = (1 / (1 + dx * 2.5)) * (1 / (1 + dt / 8)) * 0.25
    return regression * (1 - snap) + (target + offset) * snap


def xdrip_median_slope(target, tt, points, weighting):
    working = sorted(points, key=lambda p: abs(p[2] - tt))[:12]
    slopes = []
    for i in range(len(working)):
        for j in range(i + 1, len(working)):
            dx = working[j][0] - working[i][0]
            if not abs(dx) > 1e-9:
                continue
            slopes.append((working[j][1] - working[i][1]) / dx)

    def fallback():
        w = [temporal_weight(p, tt, 18, 6, weighting) for p in working]
        return target + weighted_offset(working, w)

    if not slopes:
        return fallback()
    slope = clamp(median(slopes), 0.60, 1.40)
    intercept = median([y - slope * x for x, y, _ in working])
    prediction = slope * target + intercept
    return prediction if math.isfinite(prediction) else fallback()


def robust_regression(target, tt, points, weighting):
    base = [temporal_weight(p, tt, 24, 8, weighting) for p in points]
    model = weighted_linear_model(points, base, 0.60, 1.40)
    if model is None:
        return target + weighted_offset(points, base)
    weights = base
    mad_floor = max(abs(target) * ROBUST_MAD_FLOOR_FRACTION, 1e-9)
    for _ in range(4):
        residuals = [y - (model[0] * x + model[1]) for x, y, _ in points]
        mad = max(median([abs(r) for r in residuals]), mad_floor)
        scale = max(mad * 1.4826, mad_floor)
        weights = []
        for i in range(len(base)):
            u = residuals[i] / (1.5 * scale)
            rw = 1.0 if abs(u) <= 1 else 1 / abs(u)
            weights.append(max(base[i] * rw, 1e-4))
        model = weighted_linear_model(points, weights, 0.60, 1.40) or model
    regression = model[0] * target + model[1]
    offset_fallback = target + weighted_offset(points, weights)
    return regression * 0.85 + offset_fallback * 0.15 if math.isfinite(regression) else offset_fallback


def elastic(target, tt, points, weighting):
    scale = reference_scale(points, target)
    lw = local_proximity_weights(target, tt, points, scale, 14, 5, weighting)
    lm = weighted_linear_model(points, lw, 0.55, 1.45)
    local = lm[0] * target + lm[1] if lm else target + weighted_offset(points, lw)
    glob = robust_regression(target, tt, points, weighting)
    alpha = clamp(0.35 + 0.55 * dominance(lw), 0.35, 0.90)
    blended = local * alpha + glob * (1 - alpha)
    offset = blended_anchor_offset(points, target, tt, scale)
    if offset is not None:
        dx, _ = nearest_distances(points, target, tt, scale)
        snap = (1 / (1 + dx * 3)) * 0.20
        blended = blended * (1 - snap) + (target + offset) * snap
    return blended


def ensemble(target, tt, points, weighting):
    sane = sane_weighted_ols(target, tt, points, weighting)
    xd = xdrip_median_slope(target, tt, points, weighting)
    rb = robust_regression(target, tt, points, weighting)
    el = elastic(target, tt, points, weighting)
    preds = [sane, xd, rb, el]
    center = median(preds)
    dispersion = sum(abs(p - center) for p in preds) / len(preds)
    rel = max(dispersion / abs(center), 1e-6) if math.isfinite(center) and center != 0 else 1.0
    harmony = clamp(1 / (1 + rel / ENSEMBLE_DISPERSION_FRACTION), 0.20, 1.00)
    scale = reference_scale(points, target)
    dom = dominance(local_proximity_weights(target, tt, points, scale, 12, 4, weighting))
    w_sane, w_xd, w_rb = 0.20, 0.15, 0.30
    w_el = 0.35 + 0.20 * dom
    if harmony < 0.50:
        w_sane *= 0.85
        w_xd *= 0.70
        w_rb *= 1.10
        w_el *= 1.10
    blended = (sane * w_sane + xd * w_xd + rb * w_rb + el * w_el) / (w_sane + w_xd + w_rb + w_el)
    offset = blended_anchor_offset(points, target, tt, scale)
    if offset is not None:
        dx, dt = nearest_distances(points, target, tt, scale)
        snap = (1 / (1 + dx * 2)) * (1 / (1 + dt / NEAREST_TIME_HOURS)) * 0.35
        blended = blended * (1 - snap) + (target + offset) * snap
    return blended


ALGORITHMS = {
    "sane_weighted_ols": sane_weighted_ols,
    "xdrip_median_slope": xdrip_median_slope,
    "time_weighted_robust_regression": robust_regression,
    "elastic_time_weighted_interpolation": elastic,
    "adaptive_ensemble": ensemble,
}


def calibrated_value(value, time, anchors, algorithm="sane_weighted_ols", weighting="fresh", mg_per_unit=1.0):
    """anchors: (sensor mg/dL, fingerstick mg/dL, time in seconds); like Swift, later anchors are ignored."""
    pts = sorted((a for a in anchors if a[2] <= time and a[0] > 0 and a[1] > 0), key=lambda a: a[2])
    pts = [(a[0] / mg_per_unit, a[1] / mg_per_unit, a[2]) for a in pts]
    if not pts:
        return value
    target = value / mg_per_unit
    if len(pts) == 1:
        prediction = target + pts[0][1] - pts[0][0]
    else:
        prediction = ALGORITHMS[algorithm](target, time, pts, weighting)
    return clamp(prediction, 0.0, 1000.0) * mg_per_unit
