# SPDX-License-Identifier: GPL-3.0-or-later
import json
import math
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

import pymupdf as fitz


ZOOM = 3
GRAY = fitz.csGRAY
MATRIX = fitz.Matrix(ZOOM, ZOOM)


def svg_pages(svg, pdf):
    renderer = shutil.which("rsvg-convert")
    if renderer:
        dpi = str(72 * ZOOM)
        png = subprocess.run(
            [renderer, "--dpi-x", dpi, "--dpi-y", dpi, "--background-color", "white"],
            input=svg, capture_output=True, check=True,
        ).stdout
        stack = fitz.Pixmap(GRAY, fitz.Pixmap(png))
        top = 0
        for page in pdf:
            yield stack, top
            top += page.rect.height
        return

    # MuPDF ignores y on nested SVGs, so render each page in its own viewport.
    ns = "http://www.w3.org/2000/svg"
    ET.register_namespace("", ns)
    for page in ET.fromstring(svg).findall(f"{{{ns}}}svg"):
        page.set("y", "0")
        for key in ("width", "height"):
            page.set(key, page.get(key) + "mm")
        with fitz.open(stream=ET.tostring(page), filetype="svg") as doc:
            yield doc[0].get_pixmap(matrix=MATRIX, colorspace=GRAY), 0


def check_pixels(pix, top, page, regions, blank):
    pixels = pix.samples_mv

    def scaled(box):
        x0, y0, x1, y1 = box
        return (round(x0 * ZOOM), round((top + y0) * ZOOM),
                round(x1 * ZOOM), round((top + y1) * ZOOM))

    def ink(box, *, interior=False):
        x0, y0, x1, y1 = scaled(box)
        if interior:
            # A border pixel can be covered on both sides of the boundary.
            x0, y0 = math.ceil(box[0] * ZOOM), math.ceil((top + box[1]) * ZOOM)
            x1, y1 = math.floor(box[2] * ZOOM), math.floor((top + box[3]) * ZOOM)
            if x1 <= x0 or y1 <= y0:
                return
        assert 0 <= x0 <= x1 <= pix.width and 0 <= y0 <= y1 <= pix.height, (page, box)
        for y in range(y0, y1):
            start = y * pix.stride
            for x, shade in enumerate(pixels[start+x0:start+x1], x0):
                if shade < 170:
                    yield x, y

    if blank:
        # MuPDF paints SVG outlines even outside a clipPath.
        assert not any(ink(regions["window"])), (page, "ink inside the empty view")
        if page.startswith("PDF") or shutil.which("rsvg-convert"):
            assert min(pixels) >= 245, (page, "unexpected printed content")
        return

    for name, box in regions["rows"]:
        points = list(ink(box))
        assert points, (page, "missing text", name, box)
        xs, ys = zip(*points)
        span = max(xs) - min(xs) + 1, max(ys) - min(ys) + 1
        assert span[0] > .3 * (box[2] - box[0]) * ZOOM, (page, name, box, span)
        assert span[1] > .3 * (box[3] - box[1]) * ZOOM, (page, name, box, span)

    for name, line in regions["strokes"]:
        x0, y0, x1, y1 = line
        steps = max(1, math.ceil(math.hypot(x1-x0, y1-y0) * ZOOM))
        for i in range(steps + 1):
            x = x0 + (x1-x0) * i / steps
            y = y0 + (y1-y0) * i / steps
            assert next(ink((x-.5, y-.5, x+.5, y+.5)), None), (page, "gap", name, x, y)

    for owner, body in regions["interiors"].items():
        allowed = [scaled(box) for box in regions["marks"]]
        allowed.extend(scaled(box) for other, box in regions["exclusions"].items()
                       if other != owner)
        for x, y in ink(body, interior=True):
            assert any(a <= x <= c and b <= y <= d for a, b, c, d in allowed), (
                page, "unexpected ink", owner, x, y, body, allowed,
            )


def vectors(page):
    paths = page.get_drawings()
    flags = fitz.TEXTFLAGS_DICT | fitz.TEXT_PRESERVE_SPANS | fitz.TEXT_INHIBIT_SPACES
    return {
        "rects": [[*p["rect"], p["width"]] for p in paths if p["color"]],
        "clips": [list(p["scissor"]) for p in page.get_drawings(extended=True)
                  if p["type"] == "clip"],
        "rings": [[*p["rect"], p["width"]] for p in paths if p["color"]
                  and any(s[0] == "c" for s in p["items"])],
        "lines": [[*s[1], *s[2], p["width"] or 0] for p in paths
                  for s in p["items"] if s[0] == "l"],
        "texts": [[s["text"], *s["bbox"]] for b in page.get_text("dict", flags=flags)["blocks"]
                  for line in b.get("lines", []) for s in line["spans"]],
    }


source = sys.stdin.buffer
header = json.loads(source.readline())
with fitz.open(stream=source.read(header["length"]), filetype="pdf") as pdf:
    pages = svg_pages(source.read(), pdf)
    for i, (page, (svg, offset), regions) in enumerate(zip(pdf, pages, header["pages"], strict=True)):
        check_pixels(svg, offset, f"SVG {i+1}", regions, header["blank"])
        check_pixels(page.get_pixmap(matrix=MATRIX, colorspace=GRAY), 0, f"PDF {i+1}", regions, header["blank"])
    print(json.dumps([vectors(page) for page in pdf]))
