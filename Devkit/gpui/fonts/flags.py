import sys

from fontTools.colorLib.builder import buildCOLR, buildCPAL
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.misc.transform import Identity, Transform
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.reverseContourPen import ReverseContourPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont
from fontTools.ttLib.tables.otTables import CompositeMode

source, target = TTFont(sys.argv[1]), sys.argv[2]
smallest = 16
glyphs, names, colr = source.getGlyphSet(), source.getBestCmap(), source["COLR"].table
palette = source["CPAL"].palettes[0]
paints = {record.BaseGlyph: record.Paint for record in colr.BaseGlyphList.BaseGlyphPaintRecord}
letters = {names[code]: code for code in range(0x1F1E6, 0x1F200)}


def flags():
    for lookup in source["GSUB"].table.LookupList.Lookup:
        for table in lookup.SubTable:
            for first, ligatures in getattr(getattr(table, "ExtSubTable", table), "ligatures", {}).items():
                for ligature in ligatures:
                    if first in letters and len(ligature.Component) == 1 and ligature.Component[0] in letters:
                        yield "".join(chr(letters[name] - 0x1F1E6 + 65) for name in (first, ligature.Component[0])), ligature.LigGlyph


def color(paint):
    while not hasattr(paint, "ColorLine") and paint.getFormatName() != "PaintSolid":
        paint = paint.Paint
    kind = paint.getFormatName()
    if kind == "PaintSolid":
        c = palette[paint.PaletteIndex]
        return c.red, c.green, c.blue, round(c.alpha * paint.Alpha)
    stops = [(palette[stop.PaletteIndex], stop.Alpha) for stop in paint.ColorLine.ColorStop]
    return tuple(round(sum(values) / len(stops)) for values in zip(*((c.red, c.green, c.blue, c.alpha * alpha) for c, alpha in stops)))


def layers(paint, transform):
    kind = paint.getFormatName()
    if kind == "PaintComposite":
        backdrop = paint.BackdropPaint
        if backdrop.getFormatName() == "PaintSolid" and paint.CompositeMode == CompositeMode.SRC_IN:
            for glyph, step, (red, green, blue, alpha) in layers(paint.SourcePaint, transform):
                yield glyph, step, (red, green, blue, round(alpha * color(backdrop)[3] / 255))
        else:
            yield from layers(backdrop, transform)
    elif kind == "PaintGlyph":
        yield paint.Glyph, transform, color(paint.Paint)
    elif kind in ("PaintTransform", "PaintTranslate"):
        t = paint.Transform if kind == "PaintTransform" else None
        step = Transform(t.xx, t.yx, t.xy, t.yy, t.dx, t.dy) if t else Transform(1, 0, 0, 1, paint.dx, paint.dy)
        yield from layers(paint.Paint, transform.transform(step))
    elif kind == "PaintColrLayers":
        for child in paint.getChildren(colr):
            yield from layers(child, transform)
    else:
        raise ValueError(kind)


outlines, colors, records, order, seen = {}, [], {}, [".notdef"], {}
for code, base in sorted(flags()):
    merged = []
    for glyph, transform, rgba in layers(paints[base], Identity):
        if merged and merged[-1][0] == rgba and rgba[3] == 255:
            merged[-1][1].append((glyph, transform))
        else:
            merged.append((rgba, [(glyph, transform)]))
    record = []
    for rgba, parts in merged:
        pen = TTGlyphPen(None)
        for glyph, transform in parts:
            flips = transform[0] * transform[3] - transform[1] * transform[2] < 0
            recording = DecomposingRecordingPen(glyphs)
            glyphs[glyph].draw(recording)
            if flips:
                recording.replay(ReverseContourPen(TransformPen(pen, transform)))
            else:
                recording.replay(TransformPen(pen, transform))
        outline = pen.glyph()
        outline.coordinates.toInt()
        outline.recalcBounds(None)
        if max(outline.xMax - outline.xMin, outline.yMax - outline.yMin) < smallest:
            continue
        key = (bytes(outline.flags), tuple(outline.coordinates), tuple(outline.endPtsOfContours))
        if key not in seen:
            seen[key] = f"p{len(seen)}"
            outlines[seen[key]] = outline
        if rgba not in colors:
            colors.append(rgba)
        record.append((seen[key], colors.index(rgba)))
    records[code] = record

width = glyphs[names[0x1F600]].width
empty = TTGlyphPen(None).glyph()
bases = [f"l{chr(65 + i)}" for i in range(26)]
order += bases + list(records) + list(outlines)
builder = FontBuilder(source["head"].unitsPerEm, isTTF=True)
builder.setupGlyphOrder(order)
builder.setupCharacterMap({0x1F1E6 + i: name for i, name in enumerate(bases)})
builder.setupGlyf({name: outlines.get(name, empty) for name in order})
builder.setupHorizontalMetrics({name: (width, getattr(outlines.get(name), "xMin", 0)) for name in order})
line = source["hhea"]
builder.setupHorizontalHeader(ascent=line.ascent, descent=line.descent)
builder.setupNameTable({"familyName": "Loom Flags", "styleName": "Regular", "copyright": "Flags from Noto Color Emoji, Copyright 2013 Google LLC", "licenseDescription": "SIL Open Font License, Version 1.1", "licenseInfoURL": "https://openfontlicense.org"})
builder.setupOS2(sTypoAscender=line.ascent, sTypoDescender=line.descent, usWinAscent=line.ascent, usWinDescent=-line.descent)
builder.setupPost(keepGlyphNames=False)
font = builder.font
font["COLR"] = buildCOLR(records, version=0)
font["CPAL"] = buildCPAL([[tuple(v / 255 for v in rgba) for rgba in colors]])
addOpenTypeFeaturesFromString(font, "feature ccmp {\n" + "".join(f"sub l{c[0]} l{c[1]} by {c};\n" for c in records) + "} ccmp;")
font["head"].created = font["head"].modified = source["head"].modified
font.save(target)
print(len(records), "flags", len(outlines), "shapes", len(colors), "colors")
