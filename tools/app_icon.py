#!/usr/bin/env python3
"""Draws the app icon and writes it into every asset catalog that holds it.

Design 5 in colour variant 7 ("polar"), chosen by the owner on 2026-12-31: a dark blue
background, a ring running from violet through blue to teal, a pink segment and a white drop.

The drawing is an SVG rendered by Chromium at 4096 px and scaled down with Lanczos. The PNGs
have no alpha channel and square corners: iOS and watchOS round them. The pixel size of every
file comes from its asset catalog's Contents.json.

    python3 tools/app_icon.py               # write the PNGs
    python3 tools/app_icon.py --svg PATH    # also save the SVG

Needs Pillow and a Chromium or Chrome binary (--chromium, $CHROMIUM or one on the PATH).
"""

import argparse
import json
import math
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PIL import Image, PngImagePlugin

ROOT = Path(__file__).resolve().parent.parent
RENDER_SIZE = 4096
# AppIconPreview is shown inside the app at up to 60 pt
PREVIEW_POINTS = 60
CATALOGS = [
    "xDrip/Resources/Assets.xcassets/AppIcon.appiconset",
    "xDrip/Resources/Assets.xcassets/AppIconPreview.imageset",
    "xDrip Watch App/Assets.xcassets/AppIcon.appiconset",
    "xDrip Watch Complication/Assets.xcassets/AppIcon.appiconset",
]

RADIUS, WIDTH = 312, 92
RING_COLOURS = [(0x8F, 0x7B, 0xFF), (0x38, 0xD6, 0xFF), (0x3D, 0xF5, 0xB0)]
RING_DEGREES = 250
RING_STEPS = 125
PINK = "#ff8ad8"
PINK_FROM, PINK_TO = 284, 326
DROP = (
    "M512 318C568.28 405.84 646 466.92 646 550A134 134 0 0 1 378 550"
    "C378 466.92 455.72 405.84 512 318Z"
)


def point(degrees):
    """A point on the ring, measured clockwise from twelve o'clock."""
    angle = math.radians(degrees - 90)
    return 512 + RADIUS * math.cos(angle), 512 + RADIUS * math.sin(angle)


def ring_colour(fraction):
    scaled = fraction * 2
    index = min(1, int(scaled))
    part = scaled - index
    start, end = RING_COLOURS[index], RING_COLOURS[index + 1]
    return "#" + "".join("%02x" % round(a + (b - a) * part) for a, b in zip(start, end))


def arc(start, end, colour):
    (x, y), (u, v) = point(start), point(end)
    return (
        f'<path d="M{x:.2f} {y:.2f}A{RADIUS} {RADIUS} 0 0 1 {u:.2f} {v:.2f}" '
        f'fill="none" stroke="{colour}" stroke-width="{WIDTH}"/>'
    )


def cap(degrees, colour):
    x, y = point(degrees)
    return f'<circle cx="{x:.2f}" cy="{y:.2f}" r="{WIDTH / 2}" fill="{colour}"/>'


def svg():
    ring = "".join(
        arc(
            RING_DEGREES * step / RING_STEPS,
            # one degree of overlap hides the seam between neighbouring pieces
            min(RING_DEGREES, RING_DEGREES * (step + 1) / RING_STEPS + 1),
            ring_colour((step + 0.5) / RING_STEPS),
        )
        for step in range(RING_STEPS)
    )
    return (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><defs>'
        '<linearGradient id="b" x1="0" y1="0" x2="0" y2="1">'
        '<stop stop-color="#1d1f52"/><stop offset="1" stop-color="#0a0a24"/></linearGradient>'
        '<linearGradient id="d" x1="0" y1="0" x2="0" y2="1">'
        '<stop stop-color="#ffffff"/><stop offset="1" stop-color="#bfe6ff"/></linearGradient></defs>'
        '<rect width="1024" height="1024" fill="url(#b)"/>'
        f'<circle cx="512" cy="512" r="{RADIUS}" fill="none" stroke="#2a2c63" stroke-width="{WIDTH}"/>'
        # the round ends go under the ring, so only the half beyond it shows and no circle edge is left in the gradient
        f"{cap(0, ring_colour(0))}{cap(RING_DEGREES, ring_colour(1))}{ring}"
        f"{arc(PINK_FROM, PINK_TO, PINK)}{cap(PINK_FROM, PINK)}{cap(PINK_TO, PINK)}"
        f'<path d="{DROP}" fill="url(#d)"/></svg>'
    )


def find_chromium(given):
    candidates = [given, os.environ.get("CHROMIUM"), "/opt/pw-browsers/chromium"]
    candidates += ["chromium", "chromium-browser", "google-chrome"]
    candidates.append("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
    for candidate in filter(None, candidates):
        found = shutil.which(candidate)
        if found:
            return found
    sys.exit("No Chromium or Chrome found: pass --chromium or set $CHROMIUM")


def render(drawing, chromium):
    with tempfile.TemporaryDirectory() as folder:
        source = Path(folder, "icon.svg")
        picture = Path(folder, "icon.png")
        source.write_text(drawing)
        subprocess.run(
            [
                chromium,
                "--headless",
                "--no-sandbox",
                "--disable-gpu",
                "--disable-background-networking",
                "--disable-component-update",
                "--hide-scrollbars",
                "--force-device-scale-factor=1",
                "--force-color-profile=srgb",
                f"--window-size={RENDER_SIZE},{RENDER_SIZE}",
                f"--screenshot={picture}",
                source.as_uri(),
            ],
            check=True,
            capture_output=True,
        )
        image = Image.open(picture).convert("RGB")
    if image.size != (RENDER_SIZE, RENDER_SIZE):
        sys.exit(f"Chromium drew {image.size}, not {RENDER_SIZE} px square")
    return image


def targets():
    """(file, pixels) for every image the asset catalogs name."""
    for catalog in CATALOGS:
        folder = ROOT / catalog
        for entry in json.loads((folder / "Contents.json").read_text())["images"]:
            if "filename" not in entry:
                continue
            points = float(entry["size"].split("x")[0]) if "size" in entry else PREVIEW_POINTS
            scale = float(entry.get("scale", "1x").rstrip("x"))
            yield folder / entry["filename"], round(points * scale)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--svg", type=Path, help="also save the SVG here")
    parser.add_argument("--chromium", help="the Chromium or Chrome binary")
    options = parser.parse_args()

    drawing = svg()
    if options.svg:
        options.svg.write_text(drawing)
    master = render(drawing, find_chromium(options.chromium))

    colour_space = PngImagePlugin.PngInfo()
    colour_space.add(b"sRGB", b"\x00")
    for path, pixels in targets():
        master.resize((pixels, pixels), Image.LANCZOS).save(path, pnginfo=colour_space, optimize=True)
        print(f"{pixels:5d} px  {path.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
