#!/usr/bin/env python3
"""Reference port of the food-photo pieces added with the model catalogue, the downloader and the depth view.

Usage: python3 tools/food_photo_models_reference.py

It mirrors, step for step:
  * `FoodPhotoMemory` and the catalogue sizes (xDrip/Managers/Therapy/FoodPhoto/FoodPhotoMLX.swift),
  * `FoodPhotoModelListing.plan` (the Hub listing read as a download plan),
  * `FoodPhotoPlainListCodec` (FoodPhotoComposition.swift): the same three regular expressions, the same order,
  * `FoodDepthVisual.rgba` / `edges` / `pixels` / `centerDistance` (FoodPhotoVolume.swift), with Float32 depth like the app,
  * `FoodPhotoCloudModelList.entries` (OpenRouter pricing, free first) and `FoodPhotoLocalModel` wording is not numeric.

Swift `Double` and Python `float` are both IEEE doubles; Swift `.rounded()` rounds halves away from zero, which
`round_half_away` does. The printed values are the expected values of the matching tests in FoodPhotoTests.swift.
When the Swift code changes, change this file first and copy the printed values into the tests.
"""
import json
import re

import numpy as np

MEGABYTE = 1_048_576


def round_half_away(value):
    magnitude = abs(value)
    whole = int(magnitude)
    rounded = whole + (1 if magnitude - whole >= 0.5 else 0)
    return rounded if value >= 0 else -rounded


# ---------------------------------------------------------------- memory

CATALOGUE = [
    ("mlx-community/Qwen3.5-0.8B-MLX-4bit", 625_229_487),
    ("mlx-community/SmolVLM2-500M-Video-Instruct-mlx", 1_015_023_993),
    ("mlx-community/Qwen2-VL-2B-Instruct-4bit", 1_245_868_907),
    ("mlx-community/LFM2.5-VL-1.6B-4bit", 1_491_575_838),
    ("mlx-community/Qwen3.5-2B-MLX-4bit", 1_722_271_785),
    ("mlx-community/Qwen3-VL-2B-Instruct-4bit", 1_782_040_921),
    ("mlx-community/Qwen3.5-4B-3bit", 2_508_701_687),
    ("mlx-community/Ministral-3-3B-Instruct-2512-4bit", 2_745_210_934),
    ("mlx-community/gemma-3-4b-it-qat-4bit", 2_995_351_814),
    ("mlx-community/Qwen3.5-4B-MLX-4bit", 3_034_300_695),
    ("lmstudio-community/Qwen3-VL-4B-Instruct-MLX-4bit", 3_093_767_519),
]


def required_bytes(weights):
    return weights + max(512 * MEGABYTE, weights // 3)


def verdict(weights, available):
    required = required_bytes(weights)
    fits = available <= 0 or available >= required
    required_mb = (required + MEGABYTE - 1) // MEGABYTE
    available_mb = max(available, 0) // MEGABYTE
    return fits, required_mb, available_mb


# ---------------------------------------------------------------- download plan

def is_safe_component(text):
    return bool(text) and len(text) <= 120 and not text.startswith(".") and re.fullmatch(r"[A-Za-z0-9._-]+", text) is not None


def wants_file(path):
    if not is_safe_component(path) or path in {"trainer_state.json"}:
        return False
    return path.endswith(".safetensors") or path.endswith(".json") or path.endswith(".jinja")


def plan(listing):
    files = []
    for sibling in listing["siblings"]:
        path = sibling["rfilename"]
        if not wants_file(path):
            continue
        files.append((path, max(0, sibling.get("size", 0))))
    files.sort(key=lambda f: f[0])
    if not any(p == "config.json" for p, _ in files) or not any(p.endswith(".safetensors") for p, _ in files):
        return None
    total = sum(s for _, s in files)
    weights = sum(s for p, s in files if p.endswith(".safetensors"))
    return files, total, weights


# ---------------------------------------------------------------- plain list

NOT_FOOD = {"none", "n/a", "no food", "nothing", "food", "foods", "list", "meal", "plate", "ingredients", "image", "photo", "food name", "name", "percent"}
PROSE_STARTS = ["here", "the image", "the photo", "this image", "this photo", "i ", "sorry", "there ", "in the", "it "]
PERCENT_FIRST = re.compile(r"^(\d+(?:[.,]\d+)?)\s*%\s*[-:|–—]?\s*(.+)$", re.I)
NUMBER_AFTER_SEPARATOR = re.compile(r"^(.*?)\s*(?:[|:;,=(–—-]|\babout\b|\bapprox(?:imately)?\b|~)\s*(\d+(?:[.,]\d+)?)\s*%?\s*\)?\s*\.?\s*$", re.I)
NUMBER_WITH_PERCENT = re.compile(r"^(.*?)\s*(\d+(?:[.,]\d+)?)\s*%\s*\)?\s*\.?\s*$", re.I)
NAME_TRIM = " \t.,:;|-–—()\"'*_"


def percent(text):
    if text is None:
        return None
    value = float(text.replace(",", "."))
    return value if 0 < value <= 100 else None


def entry(raw):
    line = raw.replace("**", "").replace("`", "")
    line = re.sub(r"^\s*(?:[-*•·#>]+|\d{1,2}[.)])\s+", "", line)
    line = line.strip(" \t")
    if not line or line.endswith(":"):
        return None
    name = line
    share = None
    m = PERCENT_FIRST.match(line)
    if m:
        share, name = percent(m.group(1)), m.group(2)
    else:
        m = NUMBER_AFTER_SEPARATOR.match(line)
        if m:
            share, name = percent(m.group(2)), m.group(1)
        else:
            m = NUMBER_WITH_PERCENT.match(line)
            if m:
                share, name = percent(m.group(2)), m.group(1)
    name = name.strip(NAME_TRIM)
    lower = name.lower()
    if (not name or not any(c.isalpha() for c in name) or len(name) > 60 or len(name.split(" ")) > 6 or ". " in name
            or "|" in name or lower in NOT_FOOD or any(lower.startswith(p) for p in PROSE_STARTS)):
        return None
    return name, share


def without_thinking(text):
    result = text
    while True:
        open_at = result.find("<think>")
        if open_at < 0:
            break
        close_at = result.find("</think>", open_at + len("<think>"))
        if close_at < 0:
            break
        result = result[:open_at] + result[close_at + len("</think>"):]
    open_at = result.find("<think>")
    if open_at >= 0:
        result = result[:open_at]
    close_at = result.rfind("</think>")
    if close_at >= 0:
        result = result[close_at + len("</think>"):]
    return result.strip()


def parse_list(text):
    if "{" in text or "[" in text:
        return None
    entries, seen = [], set()
    for line in re.split(r"\r\n|\n|\r", text):
        e = entry(line)
        if e is None:
            continue
        key = e[0].lower()
        if key in seen:
            continue
        seen.add(key)
        entries.append(e)
        if len(entries) == 12:
            break
    if not entries:
        return None
    known = [s for _, s in entries if s is not None]
    fallback = 1.0 if not known else sum(known) / len(known)
    return [(n, s if s is not None else fallback) for n, s in entries]


# ---------------------------------------------------------------- depth colours

NEAR, FAR, OPACITY = 0.20, 0.80, 140.0
EDGE_OPACITY = 235.0
EDGE_STEP = np.float32(0.04)


def hsv(hue, saturation, value):
    scaled = hue * 6
    sector = int(np.floor(scaled))
    fraction = scaled - sector
    p = value * (1 - saturation)
    q = value * (1 - fraction * saturation)
    t = value * (1 - (1 - fraction) * saturation)
    return [(value, t, p), (q, value, p), (p, value, t), (p, q, value), (t, p, value), (value, p, q)][sector % 6]


def is_measured(distance):
    return np.isfinite(distance) and distance > np.float32(0.05) and distance < np.float32(6)


def rgba(distance, alpha=OPACITY):
    d = np.float32(distance)
    if not is_measured(d):
        return (0, 0, 0, 0)
    t = min(max((float(d) - NEAR) / (FAR - NEAR), 0.0), 1.0)
    r, g, b = hsv(t * 0.62, 0.85, 1.0)

    def premultiplied(component):
        return round_half_away(round_half_away(component * 255) * alpha / 255)

    return (premultiplied(r), premultiplied(g), premultiplied(b), int(alpha))


def edges(depth, width, height):
    """Of two neighbours (right, below) whose distances differ by more than EDGE_STEP of the nearer, the nearer is an
    edge; an edge pixel with fewer than two edge pixels around it is dropped."""
    d = [np.float32(v) for v in depth]
    raw = [False] * (width * height)

    def compare(first, second):
        a, b = d[first], d[second]
        if not (is_measured(a) and is_measured(b)):
            return
        if abs(a - b) > EDGE_STEP * min(a, b):
            raw[first if a <= b else second] = True

    for y in range(height):
        for x in range(width):
            index = y * width + x
            if x + 1 < width:
                compare(index, index + 1)
            if y + 1 < height:
                compare(index, index + width)
    kept = [False] * (width * height)
    for y in range(height):
        for x in range(width):
            if not raw[y * width + x]:
                continue
            around = 0
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    if (dx or dy) and 0 <= x + dx < width and 0 <= y + dy < height and raw[(y + dy) * width + x + dx]:
                        around += 1
            kept[y * width + x] = around >= 2
    return kept


def pixels(depth, width, height):
    """The outline picture turned a quarter turn clockwise; each edge pixel also paints its right and lower neighbour
    underneath the edge pixels themselves."""
    mask = edges(depth, width, height)
    out = [0] * (width * height * 4)

    def paint(x, y, p):
        if x >= width or y >= height:
            return
        target = (x * height + (height - 1 - y)) * 4
        out[target:target + 4] = p

    for y in range(height):
        for x in range(width):
            if mask[y * width + x]:
                p = rgba(depth[y * width + x], EDGE_OPACITY)
                paint(x + 1, y, p)
                paint(x, y + 1, p)
    for y in range(height):
        for x in range(width):
            if mask[y * width + x]:
                paint(x, y, rgba(depth[y * width + x], EDGE_OPACITY))
    return height, width, out


def center_distance(depth, width, height):
    values = []
    for y in range(max(0, height // 2 - 4), min(height - 1, height // 2 + 4) + 1):
        for x in range(max(0, width // 2 - 4), min(width - 1, width // 2 + 4) + 1):
            d = np.float32(depth[y * width + x])
            if is_measured(d):
                values.append(d)
    if len(values) < 10:
        return None
    values.sort()
    return float(values[len(values) // 2])


def main():
    print("== memory (weights -> required bytes, required MB)")
    for model, weights in CATALOGUE:
        print(model, weights, required_bytes(weights), (required_bytes(weights) + MEGABYTE - 1) // MEGABYTE)
    qwen2 = CATALOGUE[2][1]
    big = CATALOGUE[9][1]
    for label, weights, available in [("qwen2 @4 GiB", qwen2, 4 * 1024 * MEGABYTE), ("qwen2 @1.5 GiB", qwen2, 1536 * MEGABYTE),
                                      ("qwen2 @unknown", qwen2, 0), ("qwen2 @-1", qwen2, -1),
                                      ("qwen3.5 4B @2.5 GiB", big, 2560 * MEGABYTE), ("qwen3.5 4B @6 GiB", big, 6 * 1024 * MEGABYTE),
                                      ("small weights 300 MB", 300 * MEGABYTE, 10 * 1024 * MEGABYTE)]:
        print(label, verdict(weights, available), "required bytes", required_bytes(weights))

    print("== plan")
    listing = {"siblings": [
        {"rfilename": ".gitattributes", "size": 1_519},
        {"rfilename": "README.md", "size": 4_000},
        {"rfilename": "config.json", "size": 1_200},
        {"rfilename": "model.safetensors", "size": 1_245_000_000},
        {"rfilename": "model.safetensors.index.json", "size": 90_000},
        {"rfilename": "tokenizer.json", "size": 7_000_000},
        {"rfilename": "chat_template.jinja", "size": 800},
        {"rfilename": "trainer_state.json", "size": 55_000},
        {"rfilename": "sub/folder.json", "size": 10},
    ]}
    result = plan(listing)
    print(result)
    print("no config:", plan({"siblings": [{"rfilename": "model.safetensors", "size": 5}]}))
    print("no weights:", plan({"siblings": [{"rfilename": "config.json", "size": 5}]}))

    print("== plain list")
    cases = [
        "rice | 50\nchicken | 30\nsalad | 20",
        "- Rice: 50%\n- Chicken: 30%\n- Salad 20%",
        "1. rice (about 50 %)\n2. chicken (approx 30)\n3) salad ~ 20",
        "50% rice\n30 % chicken\n20% - salad",
        "rice\nchicken",
        "rice | 60\nchicken",
        "**Rice**: 70\n`Beans`: 30",
        "none",
        "Here is the list:\nrice | 100",
        "The image shows a plate of rice.",
        "{\"items\": []}",
        "rice | 50\nRICE | 30\nbeans | 20",
        "rice | 150\nbeans | 0\nsoup | 40",
        "Sorry, I cannot tell.",
        "1. Ham and cheese sandwich, 60\n2. Orange juice, 40",
        "",
        "pasta carbonara with bacon and cheese on top of a plate | 100",
        # names copied from the food list (they contain commas, digits, an en dash, parentheses)
        "Rice, white, cooked | 60\nChicken breast, grilled | 30\nMilk, 2% | 10",
        "Dark chocolate, 70\u201385% | 20\nCorn porridge (polenta) | 80",
        "Rice, white, cooked | 60%\nBread, whole wheat | 40%",
        # the form of a line echoed back is not a food
        "food name | percent",
        "food name | percent\nrice | 100",
    ]
    for case in cases:
        print(repr(case), "->", parse_list(case))

    print("== without thinking")
    for case in ["<think>hmm</think>\nrice | 100", "</think>\nrice | 100", "<think>never ends", "rice | 100", "<think>a</think>x<think>b</think>y",
                 "<think>a</think>\n<think>b</think>\nbeans | 100", "text</think>\nrice | 100<think>"]:
        print(repr(case), "->", repr(without_thinking(case)))
    print("entry('50 %% x'):", entry("   "))

    print("== colours (distance -> rgba)")
    for d in [0.2, 0.25, 0.5, 0.75, 0.8, 1.5, 0.1, 0.05, 0.0, float("nan"), 7.0]:
        print(d, rgba(d))

    print("== edge colour (0.3 m at alpha 235)")
    print(rgba(0.3, EDGE_OPACITY))

    def block(width, height, left, top, size, near=0.3, far=0.4):
        depth = [far] * (width * height)
        for y in range(top, top + size):
            for x in range(left, left + size):
                depth[y * width + x] = near
        return depth

    def show(mask, width, height):
        return [index for index in range(width * height) if mask[index]]

    print("== edges: 5x5, 3x3 block of 0.3 at (1,1) in 0.4 -> the ring of eight")
    print(show(edges(block(5, 5, 1, 1, 3), 5, 5), 5, 5))
    print("== edges: one near pixel in the middle of 5x5 -> noise, none")
    lone = [0.4] * 25
    lone[12] = 0.2
    print(show(edges(lone, 5, 5), 5, 5))
    print("== edges: wall, 6 wide 4 high, columns 0-2 at 0.4, 3-5 at 0.5 -> column 2, rows 1 and 2 only")
    wall = [0.4 if x < 3 else 0.5 for y in range(4) for x in range(6)]
    print(show(edges(wall, 6, 4), 6, 4))
    print("== edges: tilted table, 0.30 to 0.50 over 20 columns -> none")
    ramp = [0.30 + 0.20 * x / 19 for y in range(6) for x in range(20)]
    print(show(edges(ramp, 20, 6), 20, 6))
    print("== edges: a hole (0) next to a surface is no edge -> none")
    hole = [0.4, 0.4, 0.0, 0.0, 0.4, 0.4] * 4
    print(show(edges(hole, 6, 4), 6, 4))
    print("== edges: a step of 3 % is below the threshold, of 5 % above (3 wide, 4 high, column 0 near)")
    low = [0.40, 0.412, 0.412] * 4
    high = [0.40, 0.42, 0.42] * 4
    print(show(edges(low, 3, 4), 3, 4), show(edges(high, 3, 4), 3, 4))

    print("== outline picture, 6 wide 5 high, block of 3x3 at (1,1) -> 5 wide 6 high; indices with the edge colour")
    w, h, out = pixels(block(6, 5, 1, 1, 3), 6, 5)
    print(w, h, [i for i in range(w * h) if out[i * 4 + 3]], set(tuple(out[i * 4:i * 4 + 4]) for i in range(w * h) if out[i * 4 + 3]))
    print("a map that is not width x height: handled in Swift by returning an empty picture")

    print("== centre distance")
    flat = [0.4] * (20 * 20)
    print("all 0.4:", center_distance(flat, 20, 20))
    holes = [0.0] * (20 * 20)
    for y in range(20):
        for x in range(20):
            if abs(x - 10) <= 1 and abs(y - 10) <= 1:
                holes[y * 20 + x] = 0.5
    print("only 9 measured:", center_distance(holes, 20, 20))
    holes[10 * 20 + 12] = 0.75
    print("ten measured:", center_distance(holes, 20, 20))
    ramp = [0.25 if (x + y) % 2 == 0 else 0.5 for y in range(21) for x in range(21)]
    print("checker:", center_distance(ramp, 21, 21))
    print("tiny map:", center_distance([0.5] * 9, 3, 3))


if __name__ == "__main__":
    main()
