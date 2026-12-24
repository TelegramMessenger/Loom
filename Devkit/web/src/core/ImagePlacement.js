import { CGRect } from './geometry.js';
import { parseDouble } from './swift.js';
import { Insets } from './Style.js';
import { LoomContentsOverflow, LoomContentsGravity } from '../geometry/ContentsOverflow.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const Proto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        return this._0 === undefined ? true : this._0.equals(o._0);
    },

    get insets() {
        return this.$ === 'slice' || this.$ === 'nine' ? this._0 : null;
    },

    get clips() { return this.$ === 'fill' || this.$ === 'center'; },

    rect(size, frame) {
        if (!(size.width > 0 && size.height > 0 && this.$ !== 'stretch')) return frame;
        const G = LoomContentsGravity;
        return LoomContentsOverflow.placed(size, this.$ === 'fit' ? G.aspect : this.$ === 'center' ? G.center : G.fill, frame);
    },

    parts(size, frame) {
        const insets = this.insets;
        if (!(size.width > 0 && size.height > 0 && insets !== null)) return [{ target: frame, picture: this.rect(size, frame) }];
        const left = smin(insets.leading, size.width), right = smin(insets.trailing, size.width - left);
        const top = smin(insets.top, size.height), bottom = smin(insets.bottom, size.height - top);
        const sx = [0, left, size.width - right, size.width], sy = [0, top, size.height - bottom, size.height];
        const dx = [frame.minX, frame.minX + left, frame.maxX - right, frame.maxX], dy = [frame.minY, frame.minY + top, frame.maxY - bottom, frame.maxY];
        const parts = [];
        for (let row = 0; row < 3; row++) {
            for (let column = 0; column < 3; column++) {
                const sw = sx[column + 1] - sx[column], sh = sy[row + 1] - sy[row];
                const dw = dx[column + 1] - dx[column], dh = dy[row + 1] - dy[row];
                if (!(sw > 0 && sh > 0 && dw > 0 && dh > 0)) continue;
                const kx = dw / sw, ky = dh / sh;
                parts.push({
                    target: new CGRect(dx[column], dy[row], dw, dh),
                    picture: new CGRect(dx[column] - sx[column] * kx, dy[row] - sy[row] * ky, size.width * kx, size.height * ky),
                });
            }
        }
        return parts;
    },
};

const make = (name, payload) => Object.freeze(Object.assign(Object.create(Proto), payload === undefined ? { $: name } : { $: name, _0: payload }));

function pieces(s, separator) {
    const out = [];
    let piece = '';
    for (const c of s) {
        if (separator(c)) {
            if (piece.length > 0) out.push(piece);
            piece = '';
        } else {
            piece += c;
        }
    }
    if (piece.length > 0) out.push(piece);
    return out;
}

function insetsOf(args) {
    const v = pieces(args, c => c === ' ' || c === ',').map(parseDouble).filter(d => d !== null).map(d => smax(0, d));
    switch (v.length) {
        case 1: return new Insets(v[0], v[0], v[0], v[0]);
        case 2: return new Insets(v[0], v[1], v[0], v[1]);
        case 4: return new Insets(v[0], v[1], v[2], v[3]);
        default: return new Insets();
    }
}

function viewportOf(args) {
    const fields = pieces(args, c => /\s/u.test(c) || c === ',');
    const v = fields.map(parseDouble).filter(d => d !== null);
    if (!(fields.length === 4 && v.length === 4 && v.every(Number.isFinite) && v[2] > 0 && v[3] > 0)) return null;
    return new CGRect(v[0], v[1], v[2], v[3]);
}

export const LoomImagePlacement = Object.freeze({
    fit: make('fit'),
    fill: make('fill'),
    stretch: make('stretch'),
    center: make('center'),
    slice(insets) { return make('slice', insets); },
    nine(insets) { return make('nine', insets); },
    viewport(rect) { return make('viewport', rect); },

    init$_(mode) {
        switch (mode) {
            case 'fit': case 'aspect': return LoomImagePlacement.fit;
            case 'fill': case 'aspectFill': return LoomImagePlacement.fill;
            case 'stretch': case 'resize': return LoomImagePlacement.stretch;
            case 'center': return LoomImagePlacement.center;
            default:
                if (mode.startsWith('slice')) return LoomImagePlacement.slice(insetsOf(mode.slice(5)));
                if (mode.startsWith('nine')) return LoomImagePlacement.nine(insetsOf(mode.slice(4)));
                if (mode.startsWith('viewport')) {
                    const rect = viewportOf(mode.slice(8));
                    if (rect !== null) return LoomImagePlacement.viewport(rect);
                }
                return null;
        }
    },
});
