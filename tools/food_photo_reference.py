#!/usr/bin/env python3
"""Reference port of the food-photo maths, used to produce the expected values of FoodPhotoTests.

Usage: python3 tools/food_photo_reference.py

It mirrors, step for step, `FoodVolumeEstimator` (xDrip/Managers/Therapy/FoodPhoto/FoodPhotoVolume.swift)
and `FoodPhotoMealBuilder` (FoodPhotoComposition.swift): the same constants, the same order of operations,
the same synthetic scene (a table, a plate and a cylinder of food seen from above by a pinhole camera,
depth stored as Float32 with a deterministic +-2 mm noise from a 32-bit LCG). Swift `Double` and Python
`float` are both IEEE doubles, so the values agree to the last digits the tests compare.
When the Swift algorithm changes, change this file first and copy the printed values into the tests.
"""
import math

import numpy as np

REGION_RADIUS_FRACTION = 0.34
RING_INNER = 1.25
RING_OUTER = 1.45
MIN_RING_POINTS = 300
MIN_DEPTH = 0.05
MAX_DEPTH = 5.0
HISTOGRAM_LOW = -0.006
HISTOGRAM_HIGH = 0.040
BIN = 0.002
FOOD_MIN_HEIGHT = 0.005
FOOD_MAX_HEIGHT = 0.20
MIN_COVERAGE = 0.6
MIN_INLIER_RATIO = 0.4
MIN_VOLUME_ML = 5.0
ROBUST_ROUNDS = 4

MILLILITRES_PER_CUP = 236.5882365
MILLILITRES_PER_TABLESPOON = 14.78676478125
MILLILITRES_PER_TEASPOON = 4.92892159375


def median(sorted_values):
    n = len(sorted_values)
    if n % 2 == 1:
        return sorted_values[n // 2]
    return (sorted_values[n // 2 - 1] + sorted_values[n // 2]) / 2


def fit_plane(points):
    """z = p0 + p1 X + p2 Y by the normal equations and Cramer's rule."""
    n = 0.0
    sx = sy = sxx = sxy = syy = sz = sxz = syz = 0.0
    for x, y, z in points:
        n += 1.0
        sx += x
        sy += y
        sxx += x * x
        sxy += x * y
        syy += y * y
        sz += z
        sxz += x * z
        syz += y * z

    def det3(a11, a12, a13, a21, a22, a23, a31, a32, a33):
        return a11 * (a22 * a33 - a23 * a32) - a12 * (a21 * a33 - a23 * a31) + a13 * (a21 * a32 - a22 * a31)

    d = det3(n, sx, sy, sx, sxx, sxy, sy, sxy, syy)
    if abs(d) < 1e-9:
        return None
    p0 = det3(sz, sx, sy, sxz, sxx, sxy, syz, sxy, syy) / d
    p1 = det3(n, sz, sy, sx, sxz, sxy, sy, syz, syy) / d
    p2 = det3(n, sx, sz, sx, sxx, sxz, sy, sxy, syz) / d
    return p0, p1, p2


def estimate(width, height, depth, fx, fy, cx, cy):
    """Returns (status, values). status is 'ok', 'noTable', 'tooFewMeasurements' or 'noFood'."""
    centre_x = (width - 1) / 2
    centre_y = (height - 1) / 2
    radius = REGION_RADIUS_FRACTION * min(width, height)
    inner = RING_INNER * radius
    outer = RING_OUTER * radius

    ring = []
    region = []  # (u, v, z)
    region_pixels = 0
    for v in range(height):
        for u in range(width):
            dx = u - centre_x
            dy = v - centre_y
            d2 = dx * dx + dy * dy
            in_region = d2 <= radius * radius
            in_ring = d2 >= inner * inner and d2 <= outer * outer
            if in_region:
                region_pixels += 1
            if not (in_region or in_ring):
                continue
            z = float(depth[v * width + u])
            if not (math.isfinite(z) and z > MIN_DEPTH and z < MAX_DEPTH):
                continue
            x = (u - cx) * z / fx
            y = (v - cy) * z / fy
            if in_ring:
                ring.append((x, y, z))
            if in_region:
                region.append((x, y, z))

    if len(ring) < MIN_RING_POINTS:
        return "noTable", {}
    plane = fit_plane(ring)
    if plane is None:
        return "noTable", {}
    for _ in range(ROBUST_ROUNDS):
        absr = sorted(abs(z - (plane[0] + plane[1] * x + plane[2] * y)) for x, y, z in ring)
        threshold = max(0.002, 3 * (1.4826 * median(absr)))
        inliers = [p for p in ring if abs(p[2] - (plane[0] + plane[1] * p[0] + plane[2] * p[1])) <= threshold]
        if len(inliers) < 3:
            return "noTable", {}
        refit = fit_plane(inliers)
        if refit is None:
            return "noTable", {}
        plane = refit
    absr = sorted(abs(z - (plane[0] + plane[1] * x + plane[2] * y)) for x, y, z in ring)
    threshold = max(0.002, 3 * (1.4826 * median(absr)))
    inlier_count = sum(1 for a in absr if a <= threshold)
    inlier_ratio = inlier_count / len(ring)
    if inlier_ratio < MIN_INLIER_RATIO:
        return "noTable", {"tableInlierRatio": inlier_ratio}

    coverage = len(region) / region_pixels if region_pixels > 0 else 0.0
    if coverage < MIN_COVERAGE:
        return "tooFewMeasurements", {"coverage": coverage}

    scale = math.sqrt(1 + plane[1] * plane[1] + plane[2] * plane[2])
    heights = []
    for x, y, z in region:
        plane_z = plane[0] + plane[1] * x + plane[2] * y
        h = (plane_z - z) / scale
        heights.append((h, z * z / (fx * fy)))

    bins = int(math.floor((HISTOGRAM_HIGH - HISTOGRAM_LOW) / BIN + 0.5))
    counts = [0] * bins
    for h, _ in heights:
        index = int(math.floor((h - HISTOGRAM_LOW) / BIN))
        if 0 <= index < bins:
            counts[index] += 1
    best = 0
    for i in range(bins):
        if counts[i] > counts[best]:
            best = i
    plate_level = 0.0
    if counts[best] > 0:
        plate_level = max(0.0, HISTOGRAM_LOW + (best + 0.5) * BIN)

    volume = 0.0
    footprint = 0.0
    max_excess = 0.0
    for h, area in heights:
        e = h - plate_level
        if e > FOOD_MIN_HEIGHT and e <= FOOD_MAX_HEIGHT:
            volume += e * area
            footprint += area
            max_excess = max(max_excess, e)
    values = {
        "volumeMl": volume * 1e6,
        "footprintCm2": footprint * 1e4,
        "meanHeightMm": (volume / footprint * 1000) if footprint > 0 else 0.0,
        "maxHeightMm": max_excess * 1000,
        "plateLevelMm": plate_level * 1000,
        "coverage": coverage,
        "tableInlierRatio": inlier_ratio,
    }
    if values["volumeMl"] < MIN_VOLUME_ML:
        return "noFood", values
    return "ok", values


class Lcg:
    """32-bit linear congruential generator (Numerical Recipes constants), uniform in -1...1."""

    def __init__(self, seed):
        self.state = seed & 0xFFFFFFFF

    def next(self):
        self.state = (self.state * 1664525 + 1013904223) & 0xFFFFFFFF
        return (self.state >> 8) / 16777216.0 * 2.0 - 1.0


def scene(width=160, height=120, focal=140.0, camera_height=0.40, plate=(0.10, 0.015), food=(0.065, 0.045),
          tilt=(0.0, 0.0), noise=0.002, seed=12345, with_objects=True):
    """A pinhole camera looking straight down at a table (optionally tilted: z = H + tilt_x X + tilt_y Y)."""
    cx = (width - 1) / 2
    cy = (height - 1) / 2
    lcg = Lcg(seed)
    out = np.zeros(width * height, dtype=np.float32)
    for v in range(height):
        for u in range(width):
            n = lcg.next() * noise
            surfaces = []
            if with_objects:
                surfaces.append((camera_height - food[1], food[0]))
                surfaces.append((camera_height - plate[1], plate[0]))
            z = camera_height
            hit = False
            for surface_z, surface_radius in surfaces:
                x = (u - cx) * surface_z / focal
                y = (v - cy) * surface_z / focal
                if math.sqrt(x * x + y * y) <= surface_radius:
                    z = surface_z
                    hit = True
                    break
            if not hit:
                # table: solve z = H + tx x + ty y with x = a z, y = b z -> z = H / (1 - tx a - ty b)
                a = (u - cx) / focal
                b = (v - cy) / focal
                z = camera_height / (1 - tilt[0] * a - tilt[1] * b)
            out[v * width + u] = np.float32(z + n)
    return width, height, out, focal, focal, cx, cy


def print_values(title, status, values):
    print(f"--- {title}: {status}")
    for key, value in values.items():
        print(f"{key} = {value!r}")


def grams(volume_ml, share, density):
    return volume_ml * share * density



# ---------------------------------------------------------------- composition (FoodPhotoComposition.swift)

STOP_WORDS = {"of", "with", "and", "in", "the", "a", "an", "on", "fresh", "homemade", "piece", "pieces"}


def normalized(text):
    import unicodedata
    folded = "".join(c for c in unicodedata.normalize("NFD", text) if unicodedata.category(c) != "Mn")
    return folded.lower().strip()


def stem(word):
    if len(word) > 4 and word.endswith("ies"):
        return word[:-3] + "y"
    if len(word) > 3 and word.endswith("s") and not word.endswith("ss"):
        return word[:-1]
    return word


def words(text):
    import re
    parts = [p for p in re.split(r"[^\w]+", normalized(text)) if p and not p.startswith("_")]
    return [w for w in (stem(p) for p in parts) if w not in STOP_WORDS]


def words_match(a, b):
    if a == b:
        return True
    if min(len(a), len(b)) < 4:
        return False
    return a.startswith(b) or b.startswith(a)


def load_staples(path="xDrip/SwiftUIViews/Treatments/FoodLibrary.swift"):
    text = open(path, encoding="utf-8").read()
    table = text.split('static let stapleTable = """\n', 1)[1].split('"""', 1)[0]
    foods = []
    for line in table.split("\n"):
        f = line.split("|")
        if len(f) != 7:
            continue
        portions = {}
        for part in f[4].split(","):
            pair = part.split(":")
            if len(pair) == 2:
                portions[pair[0]] = float(pair[1])
        foods.append({"key": "staple:" + f[0], "name": f[5], "carbs": float(f[1]), "protein": float(f[2]),
                      "fat": float(f[3]), "portions": portions})
    return foods


def match(name, foods):
    query = words(name)
    if not query:
        return None
    wants_dry = "dry" in query or "raw" in query or "uncooked" in query
    query_set = set(query)
    best = None
    for index, food in enumerate(foods):
        candidate = words(food["name"])
        if not candidate:
            continue
        head = candidate[0]
        if not all(any(words_match(w, c) for c in candidate) for w in query):
            continue
        same = 0 if set(candidate) == query_set else 1
        dry = 1 if (not wants_dry and "dry" in candidate) else 0
        starts = 0 if head in query else 1
        covered = 0 if set(words(food["name"].split(",")[0])) <= query_set else 1
        rank = [same, covered, dry, starts, index]
        if best is not None and not rank < best[0]:
            continue
        best = (rank, food)
    return best[1] if best else None


def density(food):
    for name, ml in (("cup", MILLILITRES_PER_CUP), ("tbsp", MILLILITRES_PER_TABLESPOON), ("tsp", MILLILITRES_PER_TEASPOON)):
        if food["portions"].get(name, 0) > 0:
            return food["portions"][name] / ml, True
    return 1.0, False



if __name__ == "__main__":
    w, h, d, fx, fy, cx, cy = scene()
    status, values = estimate(w, h, d, fx, fy, cx, cy)
    print_values("plate with a cylinder of food", status, values)
    print("analytic cylinder volume mL =", math.pi * 0.065 ** 2 * 0.030 * 1e6)

    w, h, d, fx, fy, cx, cy = scene(with_objects=False, tilt=(0.25, 0.10), seed=777)
    status, values = estimate(w, h, d, fx, fy, cx, cy)
    print_values("tilted empty table", status, values)

    w, h, d, fx, fy, cx, cy = scene(plate=(0.10, 0.0), food=(0.065, 0.040), seed=4242)
    status, values = estimate(w, h, d, fx, fy, cx, cy)
    print_values("food straight on the table", status, values)
    print("analytic cylinder volume mL =", math.pi * 0.065 ** 2 * 0.040 * 1e6)

    # No measurements at all.
    status, values = estimate(160, 120, np.zeros(160 * 120, dtype=np.float32), 140.0, 140.0, 79.5, 59.5)
    print_values("no depth", status, values)

    print("--- composition arithmetic")
    rice_density = 158 / MILLILITRES_PER_CUP
    pasta_density = 151 / MILLILITRES_PER_CUP
    print("rice density", rice_density, "pasta density", pasta_density)
    print("rice 300 mL x 0.6 =", grams(300, 0.6, rice_density))
    print("assumed density item 300 mL x 0.4 x 1.0 =", grams(300, 0.4, 1.0))
    print("tbsp density of 14.2 g / tbsp:", 14.2 / MILLILITRES_PER_TABLESPOON)

    print("--- matching")
    staples = load_staples()
    print("staples:", len(staples))
    for name in ["rice", "cooked white rice", "white rice", "brown rice", "rice, dry", "pasta", "spaghetti", "corn", "potatoes",
                 "mashed potatoes", "boiled potato", "chicken breast", "tomato sauce", "broccoli", "bread", "xylophone", "eggs",
                 "strawberries", "apple", "buckwheat", "oatmeal", "lentils", "milk"]:
        found = match(name, staples)
        print(f"{name!r} -> {found['key'] if found else None}")

    print("--- build: rice 0.6 + unknown stew 0.4 (carbs 10) in 300 mL")
    rice = match("rice", staples)
    d, known = density(rice)
    print("rice grams", 300 * 0.6 * d, "density known", known)
    print("stew grams", 300 * 0.4 * 1.0)
    print("--- sanitise: shares 3 and 1 ->", 3 / (3 + 1), 1 / (3 + 1))

    print("--- coverage test: left half of the plate circle has no measurement")
    w, h, d, fx, fy, cx, cy = scene(seed=99)
    centre_x = (w - 1) / 2
    centre_y = (h - 1) / 2
    radius = REGION_RADIUS_FRACTION * min(w, h)
    for v in range(h):
        for u in range(w):
            if u < 80 and (u - centre_x) ** 2 + (v - centre_y) ** 2 <= radius * radius:
                d[v * w + u] = 0.0
    status, values = estimate(w, h, d, fx, fy, cx, cy)
    print_values("half of the plate unmeasured", status, values)
