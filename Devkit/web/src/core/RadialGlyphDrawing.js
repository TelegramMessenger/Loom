import { RadialProgressCheckmark, RadialProgressPlayShape } from '../geometry/RadialProgressShapes.js';
import { RadialProgressGlyphGeometry } from '../geometry/RadialProgressGeometry.js';
import { eq } from './swift.js';

const Proto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        for (const key of Object.keys(this)) if (!eq(this[key], o[key])) return false;
        return true;
    },
};
const make = (fields) => Object.freeze(Object.assign(Object.create(Proto), fields));

export class RadialGlyphDrawing {
    static none = make({ $: 'none' });
    static strokes(_0, width) { return make({ $: 'strokes', _0, width }); }
    static play(origin, scale) { return make({ $: 'play', origin, scale }); }
    static icon(_0) { return make({ $: 'icon', _0 }); }
    static cancelIcon = make({ $: 'cancelIcon' });

    static init$_$diameter$ringInnerRadius$hasCancelIcon(glyph, diameter, ringInnerRadius, hasCancelIcon) {
        switch (glyph.$) {
            case 'none': case 'impossible':
                return RadialGlyphDrawing.none;
            case 'success': {
                const check = new RadialProgressCheckmark(diameter);
                return RadialGlyphDrawing.strokes([[check.tip, check.corner, check.start]], check.lineWidth);
            }
            case 'fetching': {
                if (hasCancelIcon) return RadialGlyphDrawing.cancelIcon;
                const cross = RadialProgressGlyphGeometry.cross(diameter, ringInnerRadius);
                return RadialGlyphDrawing.strokes([[cross.first.from, cross.first.to], [cross.second.from, cross.second.to]], cross.lineWidth);
            }
            case 'remote': {
                const arrow = RadialProgressGlyphGeometry.arrow(diameter);
                return RadialGlyphDrawing.strokes([[arrow.stem.from, arrow.stem.to], [arrow.first.from, arrow.first.to, arrow.second.from]], arrow.lineWidth);
            }
            case 'play':
                return RadialGlyphDrawing.play(RadialProgressPlayShape.origin(diameter), RadialProgressPlayShape.scale(diameter));
            case 'icon':
                return RadialGlyphDrawing.icon(glyph._0);
        }
        return RadialGlyphDrawing.none;
    }
}
