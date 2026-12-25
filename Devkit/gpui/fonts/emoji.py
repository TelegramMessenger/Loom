import sys

from fontTools.colorLib.builder import buildCOLR, buildCPAL
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.misc.transform import Identity
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.reverseContourPen import ReverseContourPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont
from fontTools.ttLib.tables.otTables import CompositeMode

source, listed, flag_target, emoji_target = TTFont(sys.argv[1]), *sys.argv[2:]
smallest = 16
since = 13
joiner, tones = 0x200D, set(range(0x1F3FB, 0x1F400))
glyphs, names, colr = source.getGlyphSet(), source.getBestCmap(), source["COLR"].table
palette = source["CPAL"].palettes[0]
paints = {record.BaseGlyph: record.Paint for record in colr.BaseGlyphList.BaseGlyphPaintRecord}
letters = {names[code]: code for code in range(0x1F1E6, 0x1F200)}
ligatures = {
    (first, *ligature.Component): ligature.LigGlyph
    for lookup in source["GSUB"].table.LookupList.Lookup
    for table in lookup.SubTable
    for first, group in getattr(getattr(table, "ExtSubTable", table), "ligatures", {}).items()
    for ligature in group
}


def flags():
    return {tuple(letters[name] for name in parts): glyph for parts, glyph in ligatures.items() if len(parts) == 2 and letters.keys() >= set(parts)}


def emoji():
    versions = {}
    with open(listed, encoding="utf-8") as lines:
        for line in lines:
            if "; fully-qualified" in line and not line.startswith("#"):
                codes, _, comment = line.partition(";")
                version = float(comment.split(" E", 1)[1].split()[0])
                versions[tuple(int(code, 16) for code in codes.split() if code != "FE0F")] = version
    new = {codes[0] for codes, version in versions.items() if len(codes) == 1 and version >= since}
    chosen = [(tone,) for tone in tones] + [codes for codes in versions if new & set(codes) and set(codes) <= new | tones | {joiner}]
    return {codes: ligatures[tuple(names[code] for code in codes)] if len(codes) > 1 else names[codes[0]] for codes in chosen}


def color(paint):
    while not hasattr(paint, "ColorLine") and paint.getFormatName() != "PaintSolid":
        paint = paint.Paint
    if paint.getFormatName() == "PaintSolid":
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
    elif kind == "PaintColrLayers":
        for child in paint.getChildren(colr):
            yield from layers(child, transform)
    elif kind.startswith(("PaintTransform", "PaintTranslate", "PaintScale", "PaintRotate")):
        yield from layers(paint.Paint, transform.transform(paint.getTransform()))
    else:
        raise ValueError(kind)


def build(target, family, credit, drawn):
    outlines, colors, records, seen = {}, [], {}, {}
    for codes, base in sorted(drawn.items()):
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
        records["_".join(f"u{code:X}" for code in codes)] = record

    width = glyphs[names[0x1F600]].width
    empty = TTGlyphPen(None).glyph()
    characters = {code: f"u{code:X}" for code in sorted({code for codes in drawn for code in codes})}
    order = [".notdef", *(name for name in characters.values() if name not in records), *records, *outlines]
    builder = FontBuilder(source["head"].unitsPerEm, isTTF=True)
    builder.setupGlyphOrder(order)
    builder.setupCharacterMap(characters)
    builder.setupGlyf({name: outlines.get(name, empty) for name in order})
    builder.setupHorizontalMetrics({name: (0 if name == characters.get(joiner) else width, getattr(outlines.get(name), "xMin", 0)) for name in order})
    line = source["hhea"]
    builder.setupHorizontalHeader(ascent=line.ascent, descent=line.descent)
    builder.setupNameTable({"familyName": family, "styleName": "Regular", "copyright": f"{credit} from Noto Color Emoji, Copyright 2013 Google LLC", "licenseDescription": "SIL Open Font License, Version 1.1", "licenseInfoURL": "https://openfontlicense.org"})
    builder.setupOS2(sTypoAscender=line.ascent, sTypoDescender=line.descent, usWinAscent=line.ascent, usWinDescent=-line.descent)
    builder.setupPost(keepGlyphNames=False)
    font = builder.font
    font["COLR"] = buildCOLR(records, version=0)
    font["CPAL"] = buildCPAL([[tuple(v / 255 for v in rgba) for rgba in colors]])
    joined = [codes for codes in sorted(drawn, key=lambda codes: (-len(codes), codes)) if len(codes) > 1]
    addOpenTypeFeaturesFromString(font, "feature ccmp {\n" + "".join(f"sub {' '.join(characters[code] for code in codes)} by {'_'.join(characters[code] for code in codes)};\n" for codes in joined) + "} ccmp;")
    font["head"].created = font["head"].modified = source["head"].modified
    font.save(target)
    print(target, len(records), "emoji", len(outlines), "shapes", len(colors), "colors")


build(flag_target, "Loom Flags", "Flags", flags())
build(emoji_target, "Loom Emoji", "Emoji", emoji())
