import { rounded } from './swift.js';
import { LoomFont } from './Font.js';

const lifts = new Map();

export class LoomTextBaseline {
    static spacing(lineHeight) {
        return Math.floor(lineHeight * 0.12);
    }

    static lineHeight(font) {
        return font.baselineLineHeight;
    }

    static capHeight(font) { return font.baselineCapHeight; }

    static first(font) {
        const height = LoomTextBaseline.lineHeight(font);
        const gap = LoomTextBaseline.spacing(height);
        return height - gap * 2 + LoomTextBaseline.lift(font, height, gap);
    }

    static keepsSystemPlacement(font) {
        return font.fontName.startsWith('.') || font.isMonospaced || font.baselineCapHeight <= 0;
    }

    static lift(font, lineHeight, spacing, reference) {
        if (reference !== undefined) return LoomTextBaseline.lift$_$lineHeight$spacing$matching(font, lineHeight, spacing, reference);
        return LoomTextBaseline.lift$_$lineHeight$spacing(font, lineHeight, spacing);
    }

    static lift$_$lineHeight$spacing(font, lineHeight, spacing) {
        if (!LoomFont.hasNativeBaselineReference || LoomTextBaseline.keepsSystemPlacement(font)) return 0;
        const key = `${font.fontName}|${font.pointSize}|${lineHeight}|${spacing}`;
        const known = lifts.get(key);
        if (known !== undefined) return known;
        const system = font.baselineReferenceFont;
        if (system === null || system === undefined) return 0;
        const value = LoomTextBaseline.alignedLift(font, lineHeight, spacing, system);
        if (lifts.size > 256) lifts.clear();
        lifts.set(key, value);
        return value;
    }

    static lift$_$lineHeight$spacing$matching(font, lineHeight, spacing, reference) {
        if (LoomTextBaseline.keepsSystemPlacement(font)) return 0;
        return LoomTextBaseline.alignedLift(font, lineHeight, spacing, reference);
    }

    static alignedLift(font, lineHeight, spacing, reference) {
        const systemHeight = LoomTextBaseline.lineHeight(reference);
        const systemSpacing = spacing === LoomTextBaseline.spacing(lineHeight) ? LoomTextBaseline.spacing(systemHeight) : spacing;
        const systemCapCentre = systemHeight - systemSpacing * 2 - LoomTextBaseline.capHeight(reference) / 2 - (systemHeight + systemSpacing) / 2;
        const baseline = rounded((lineHeight + spacing) / 2 + systemCapCentre + LoomTextBaseline.capHeight(font) / 2);
        return baseline - (lineHeight - spacing * 2);
    }
}
