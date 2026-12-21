# SPDX-License-Identifier: GPL-3.0-or-later
from collections import Counter
import json
import math
import os
import re
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

import pymupdf as fitz


ZOOM = 3
GRAY = fitz.csGRAY
MATRIX = fitz.Matrix(ZOOM, ZOOM)


def render_svg(svg):
    renderer = shutil.which("rsvg-convert")
    if not renderer:
        sys.exit("Install rsvg-convert (librsvg) to check shared SVG clips.")
    dpi = str(72 * ZOOM)
    # Flutter's test font configuration hides Noto Sans from librsvg.
    env = os.environ.copy()
    env.pop("FONTCONFIG_FILE", None)
    png = subprocess.run(
        [renderer, "--dpi-x", dpi, "--dpi-y", dpi, "--background-color", "white"],
        input=svg, capture_output=True, check=True, env=env,
    ).stdout
    return fitz.Pixmap(GRAY, fitz.Pixmap(png))


def svg_layer(svg, *, strokes=False):
    ns = "http://www.w3.org/2000/svg"
    ET.register_namespace("", ns)
    root = ET.fromstring(svg)
    keep = {f"{{{ns}}}{name}" for name in ("svg", "g", "text", "tspan", "style")}
    lettering = {e for e in root.iter() if e.get("role") == "img" or e.tag == f"{{{ns}}}text"}
    glyphs = {child for e in lettering for child in e.iter()}
    for element in root.iter():
        if strokes:
            element[:] = [child for child in element if child not in lettering]
        elif element not in glyphs:
            element[:] = [child for child in element if child.tag in keep]
            for attr in ("clip-path", "mask", "filter"):
                element.attrib.pop(attr, None)
    return ET.tostring(root, encoding="utf-8")


def pdf_layer(page, *, strokes=False):
    # Outlined glyphs follow their invisible ActualText run in separate graphics states.
    lettering = rb"BT\b(?:[^Q]*? 3 Tr [^Q]*?\bET Q Q q [^qQ]*? f Q(?: q [^qQ]*? f Q)*|.*?\bET)"
    operators = rb"(?<!\S)(" + lettering + rb"|W\*?|[fFbB]\*?|S|s)(?!\S)"
    def isolate(m):
        if m[0].startswith(b"BT"):
            if not strokes:
                return m[0]
            return b" Q Q " if m[0].endswith(b" Q") else b""
        return m[0] if strokes else b"n"

    for xref in page.get_contents():
        content = page.parent.xref_stream(xref)
        page.parent.update_stream(xref, re.sub(operators, isolate, content, flags=re.S))
    return page.get_pixmap(matrix=MATRIX, colorspace=GRAY)


def check_pixels(pix, reference, strokes, top, page, regions, blank):
    pixels = pix.samples_mv

    def scaled(box):
        x0, y0, x1, y1 = box
        return (round(x0 * ZOOM), round((top + y0) * ZOOM),
                round(x1 * ZOOM), round((top + y1) * ZOOM))

    def ink(box, *, interior=False, layer=pixels):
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
            for x, shade in enumerate(layer[start+x0:start+x1], x0):
                if shade < 170:
                    yield x, y

    if blank:
        assert not any(ink(regions["window"])), (page, "ink inside the empty view")
        assert min(pixels) >= 245, (page, "unexpected printed content")
        return

    assert reference.irect == strokes.irect == pix.irect
    foreign = strokes.samples_mv
    expected = reference.samples_mv
    for name, box in regions["rows"]:
        x0, y0, x1, y1 = scaled(box)
        assert 0 <= x0 < x1 <= pix.width and 0 <= y0 < y1 <= pix.height, (page, name, box)
        count = 0
        for y in range(y0, y1):
            start = y * pix.stride
            for x in range(x0, x1):
                shade = expected[start+x]
                if shade < 170:
                    count += 1
                    assert pixels[start+x] <= shade + 12, (
                        page, "incomplete text", name, box, x, y,
                    )
        assert count, (page, "missing reference text", name, box)
        extra = next(ink(box, interior=True, layer=foreign), None)
        assert extra is None, (page, "stroke over text", name, box, extra)

    for name, line in regions.get("strokes", []):
        x0, y0, x1, y1 = line
        steps = max(1, math.ceil(math.hypot(x1-x0, y1-y0) * ZOOM))
        for i in range(steps + 1):
            x = x0 + (x1-x0) * i / steps
            y = y0 + (y1-y0) * i / steps
            assert next(ink((x-.5, y-.5, x+.5, y+.5)), None), (page, "gap", name, x, y)

    for owner, body in regions.get("interiors", {}).items():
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


def check_mechanics(pix, page, marks, window):
    left, top, right, bottom = window
    pixels = pix.samples_mv
    trace = {}
    for owner, kind, *coords in marks:
        radius = coords[-1] * ZOOM / 2
        if kind == "circle":
            x, y, r, _ = coords
            steps = max(8, math.ceil(2 * math.pi * r * ZOOM))
            points = ((x+r*math.cos(2*math.pi*i/steps), y+r*math.sin(2*math.pi*i/steps))
                      for i in range(steps))
        else:
            x, y, x1, y1, _ = coords
            steps = max(1, math.ceil(math.hypot(x1-x, y1-y) * ZOOM))
            points = ((x+(x1-x)*i/steps, y+(y1-y)*i/steps) for i in range(steps+1))
        for a, b in points:
            if not (left <= a < right and top <= b < bottom):
                continue
            cx, cy = a * ZOOM, b * ZOOM
            seen = False
            for py in range(math.floor(cy-radius), math.ceil(cy+radius)):
                for px in range(math.floor(cx-radius), math.ceil(cx+radius)):
                    if not (0 <= px < pix.width and 0 <= py < pix.height):
                        continue
                    idx = py * pix.stride + px
                    d = math.hypot(px+.5-cx, py+.5-cy)
                    if d < radius+.6 and pixels[idx] < 218:
                        seen = True
                    if d < radius-.15 and pixels[idx] < 173:
                        prior = trace.setdefault(idx, owner)
                        assert prior == owner, (page, "overlap", prior, owner, px, py)
            assert seen, (page, "missing stroke", owner, kind, a, b)


def trace_vectors(page, marks):
    items = vectors(page)
    for owner, kind, *coords in marks:
        if kind == "circle":
            x, y, r, width = coords
            expected = (x-r, y-r, x+r, y+r, width)
            paths = items["rings"]
        else:
            expected = coords
            paths = items["lines"]
        assert any(all(abs(a-b) < .05 for a, b in zip(line, expected, strict=True))
                   for line in paths), ("missing PDF path", owner, kind, expected)


def svg_page(svg, sheet):
    sheet.attrib.pop("y")
    for size in ("width", "height"):
        sheet.set(size, sheet.get(size) + "mm")
    for style in ET.fromstring(svg).findall("{*}style"):
        sheet.insert(0, style)
    return ET.tostring(sheet, encoding="utf-8")


def svg_rows(sheet):
    return [s.strip() for node in sheet.iter() if node.tag.rsplit("}", 1)[-1] in ("text", "foreignObject")
            for s in "".join(node.itertext()).splitlines()]


def pdf_rows(page):
    return [s.strip() for raw in re.findall(rb"/ActualText <feff([0-9a-f]+)>", page.read_contents())
            for s in bytes.fromhex(raw.decode()).decode("utf-16-be").splitlines()]


def audit_pair(svg, pdf, reference, geometry, cases):
    original = {}
    boxes = {}
    for i, (page, case, sheet) in enumerate(zip(pdf, cases, sheets, strict=True)):
        source = svg_page(svg, sheet)
        if not i:
            for span in page.get_texttrace():
                text = "".join(chr(c[0]) for c in span["chars"])
                boxes[text] = span["bbox"]
            boxes.update(case.get("boxes", {}))

        for fmt, rows, actual, text, drawing in [
            ("SVG", svg_rows(sheet), render_svg(source), render_svg(svg_layer(source)),
             render_svg(svg_layer(source, strokes=True))),
            ("PDF", pdf_rows(page), page.get_pixmap(matrix=MATRIX, colorspace=GRAY),
             pdf_layer(reference[i]), pdf_layer(geometry[i], strokes=True)),
        ]:
            missing = Counter(case.get("visible", [])) - Counter(rows)
            assert not missing, (fmt, i, missing, rows)
            for name in case.get("missing", []):
                assert name not in rows, (fmt, i, name)
            assert actual.irect == text.irect == drawing.irect
            # One bit per byte keeps full-page comparisons in native code.
            def dark(image, threshold):
                return int.from_bytes(image.samples.translate(
                    bytes([1] * threshold + [0] * (256 - threshold))), "little")

            ink = dark(text, 173)
            assert ink and not ink & dark(drawing, 218), (fmt, i, "stroke over text")
            assert not ink & ~dark(actual, 207), (fmt, i, "incomplete text")
            if "mechanics" in case:
                if fmt == "PDF":
                    trace_vectors(page, case["mechanics"])
                check_mechanics(actual, f"{fmt} {i+1}", case["mechanics"], case["window"])
                continue
            if not i:
                original[fmt] = text
                continue
            before = original[fmt]
            assert before.irect == drawing.irect
            prior = before.samples_mv
            foreign = drawing.samples_mv
            for name in case["contacts"]:
                x0, y0, x1, y1 = [round(p * ZOOM) for p in boxes[name]]
                hits = 0
                for y in range(max(y0 - 28, 0), min(y1 + 28, drawing.height)):
                    start = y * drawing.stride
                    for x in range(max(x0 - 24, 0), min(x1 + 24, drawing.width)):
                        if (prior[start+x] < 173
                                and foreign[start+x] < 248):
                            hits += 1
                assert hits >= 2, (fmt, name, "unjustified omission", hits)


def audit_visible(svg, pdf, cases):
    expected = Counter(s for c in cases if not c["removed"] for s in c["rows"])
    svg_text, pdf_text = Counter(svg_rows(sheets[-1])), Counter(pdf_rows(pdf[-1]))
    assert svg_text == pdf_text == expected, (svg_text, pdf_text, expected)

    for fmt in ("SVG", "PDF"):
        pages = ([render_svg(svg_page(svg, sheet)) for sheet in sheets] if fmt == "SVG" else
                 [page.get_pixmap(matrix=MATRIX, colorspace=GRAY) for page in pdf])
        assert all(pix.irect == pages[0].irect for pix in pages)
        reference, foreign, mask, result = [pix.samples_mv for pix in pages]
        stride = pages[0].stride
        for case in cases:
            angle = math.radians(case["angle"])
            u, v = math.cos(angle), math.sin(angle)
            stroke = covered = ink = 0
            for glyph in case["glyphs"]:
                x, y, w, h = [n * ZOOM for n in glyph]
                a, b = (abs(u)*w + abs(v)*h)/2, (abs(v)*w + abs(u)*h)/2
                for j in range(math.floor(y-b), math.ceil(y+b)):
                    for i in range(math.floor(x-a), math.ceil(x+a)):
                        dx, dy = i+.5-x, j+.5-y
                        if abs(dx*u+dy*v) > w/2 or abs(dy*u-dx*v) > h/2:
                            continue
                        k = j * stride + i
                        stroke += foreign[k] < 210
                        if reference[k] < 173:
                            ink += 1
                            # Paint above a letter also shows up against black paper.
                            covered += mask[k] > 45
                            if case["removed"]:
                                assert abs(result[k]-foreign[k]) < 10, (fmt, case["id"], "partial")
                            else:
                                assert result[k] < 205, (fmt, case["id"], "clipped")
            assert ink and (stroke+covered >= 2) == case["removed"], (
                fmt, case["id"], stroke, covered, ink,
            )


source = sys.stdin.buffer
header = json.loads(source.readline())
pdf_bytes = source.read(header["length"])
svg_bytes = source.read()
sheets = ET.fromstring(svg_bytes).findall("{*}svg")
if cases := header["pages"][0].get("visibleInk"):
    with fitz.open(stream=pdf_bytes, filetype="pdf") as pdf:
        audit_visible(svg_bytes, pdf, cases)
    print("[]")
    sys.exit(0)
if header["pages"][0].get("audit") or "mechanics" in header["pages"][0]:
    with fitz.open(stream=pdf_bytes, filetype="pdf") as pdf, \
            fitz.open(stream=pdf_bytes, filetype="pdf") as reference, \
            fitz.open(stream=pdf_bytes, filetype="pdf") as geometry:
        audit_pair(svg_bytes, pdf, reference, geometry, header["pages"])
    print("[]")
    sys.exit(0)
svg = render_svg(svg_bytes)
expected = render_svg(svg_layer(svg_bytes))
strokes = render_svg(svg_layer(svg_bytes, strokes=True))
with fitz.open(stream=pdf_bytes, filetype="pdf") as pdf, \
        fitz.open(stream=pdf_bytes, filetype="pdf") as reference, \
        fitz.open(stream=pdf_bytes, filetype="pdf") as geometry:
    offset = 0
    for i, (page, regions) in enumerate(zip(pdf, header["pages"], strict=True)):
        if regions.get("allText"):
            rows = Counter(text for text, _ in regions["rows"])
            for kind, actual in [("SVG", Counter(svg_rows(sheets[i]))), ("PDF", Counter(pdf_rows(page)))]:
                assert rows == actual, (kind, i, "text mismatch", rows-actual, actual-rows)
        check_pixels(svg, expected, strokes, offset, f"SVG {i+1}", regions, header["blank"])
        check_pixels(page.get_pixmap(matrix=MATRIX, colorspace=GRAY), pdf_layer(reference[i]),
                     pdf_layer(geometry[i], strokes=True),
                     0, f"PDF {i+1}", regions, header["blank"])
        offset += page.rect.height
    print(json.dumps([vectors(page) for page in pdf]))
