import { CGRect, CGSize } from '../core/geometry.js';
import { K } from '../core/Value.js';
import { NodeKind } from '../core/Document.js';
import { Affine } from './Affine.js';
import { Canvas, Radii } from './Canvas.js';
import { Ink } from './Theme.js';
import { Painter } from './Painter.js';
import { LoomImagePlacement } from '../core/ImagePlacement.js';
import { H, u32, bool, f32, boolResult, u32Result } from './host.js';

const isNull = v => v.k === K.null;
const fieldsOf = v => (v.k === K.record ? v.v : null);

class Stroke {
    constructor(width, cap, join) {
        this.width = width;
        this.cap = cap;
        this.join = join;
    }
}

export class ElementMask {
    static Stroke = Stroke;

    constructor(fields) { Object.assign(this, fields); }

    static shape(rect, radius) { return new ElementMask({ $: 'shape', _0: rect, radius }); }
    static path(content, node, box, strokes, evenOdd) { return new ElementMask({ $: 'path', _0: content, _1: node, box, strokes, evenOdd }); }
    static image(id, size, mode) { return new ElementMask({ $: 'image', _0: id, _1: size, mode }); }
    static vectorImage(vector) { return new ElementMask({ $: 'vectorImage', _0: vector }); }
    static content(e) { return new ElementMask({ $: 'content', _0: e }); }

    get isImage() { return this.$ === 'image'; }

    extent(bounds) {
        switch (this.$) {
            case 'shape': return this._0;
            case 'path': {
                const reach = this.strokes.length === 0 ? 0 : Math.max(...this.strokes.map(s => s.width));
                return this.box.insetBy(-reach, -reach);
            }
            case 'image': case 'vectorImage': return bounds;
            case 'content': return bounds.union(this._0.frame);
        }
        return bounds;
    }
}

export class GroupMix {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }
    static fromRaw(n) { return GroupMix.allCases[n] ?? null; }
}
GroupMix.mask = new GroupMix('mask', 0);
GroupMix.over = new GroupMix('over', 1);
GroupMix.erase = new GroupMix('erase', 2);
GroupMix.outside = new GroupMix('outside', 3);
GroupMix.allCases = Object.freeze([GroupMix.mask, GroupMix.over, GroupMix.erase, GroupMix.outside]);

const canvasMembers = {
    grouped(area, clears, body) {
        const whole = this.pixels$_(area).insetBy(-1, -1), side = this.scale;
        if (!boolResult(H.loom_group_begin(f32(whole.minX / side), f32(whole.minY / side), f32(whole.width / side), f32(whole.height / side), bool(clears)))) return false;
        body();
        return true;
    },

    finish(mix, opacity = 1) { H.loom_group_end(u32(mix.rawValue), f32(opacity)); },
};

const caps = new Map([['round', 1], ['square', 2]]), joins = new Map([['round', 1], ['bevel', 2]]);

const painterStatics = {
    strokes(fields) {
        const cap = caps.get(fields.get('cap')?.asString ?? '') ?? 0, join = joins.get(fields.get('join')?.asString ?? '') ?? 0;
        const value = fields.get('outline');
        const outline = value == null ? [] : (value.asList ?? [value]).map(v => v.asDouble).filter(d => d !== null && Number.isFinite(d) && d > 0).slice(0, 8);
        const stroke = fields.get('stroke')?.asDouble ?? 0;
        const widths = outline.length === 0 ? [stroke].filter(w => w > 0) : outline;
        return widths.map(width => new Stroke(width, cap, join));
    },
};

const painterMembers = {
    mask(e, bounds) {
        const value = e.style.mask;
        if (!(!isNull(value) && value.asString !== 'content')) {
            if (isNull(value)) return null;
            const mask = e.children.find(c => c.style.maskContent);
            if (mask === undefined || mask.style.hidden) return null;
            return ElementMask.content(mask);
        }
        const fields = fieldsOf(value);
        const data = fields?.get('path')?.asString ?? null;
        if (fields !== null && data !== null) {
            const vector = this.images.path(data);
            const node = vector === null ? undefined : vector.content.nodes.find(n => !n.group && n.verbCount > 0);
            const box = node === undefined ? null : vector.content.box(node);
            if (vector === null || node === undefined || box === null) return ElementMask.shape(new CGRect(bounds.origin, CGSize.zero), 0);
            return ElementMask.path(vector.content, node, box, Painter.strokes(fields), fields.get('fillRule')?.asString === 'evenOdd');
        }
        const name = fields?.get('image')?.asString ?? null;
        if (fields !== null && name !== null) {
            const id = this.images.picture(name);
            if (id !== null) {
                const scale = Math.max(1, fields.get('assetScale')?.asDouble ?? 1);
                return ElementMask.image(id, new CGSize(u32Result(H.loom_image_width(u32(id))) / scale, u32Result(H.loom_image_height(u32(id))) / scale), fields.get('slice')?.asString ?? '');
            }
            const art = fields.get('slice') === undefined ? this.images.art(name) : null;
            if (art?.$ === 'vector') {
                const icon = art._1;
                if (icon.base == null && icon.flip !== true && icon.mirror !== true && icon.tint == null) return ElementMask.vectorImage(art._0);
            }
        }
        switch (value.asString ?? fields?.get('value')?.asString ?? null) {
            case 'circle': {
                const side = Math.min(bounds.width, bounds.height);
                return ElementMask.shape(new CGRect(bounds.midX - side / 2, bounds.midY - side / 2, side, side), side / 2);
            }
            case 'capsule': return ElementMask.shape(bounds, Math.min(bounds.width, bounds.height) / 2);
            default: return null;
        }
    },

    fills(mask, e, look, c, bounds, radii) {
        const s = e.style;
        if (!(e.children.length === 0 && !look.draws && !look.hasParticleOverlay && look.blend === null && (radii.isZero || e.kind === NodeKind.circle) && s.shadow <= 0
            && isNull(s.shadowStyle) && s.pathData.length === 0 && isNull(s.gradient) && isNull(s.backdrop) && isNull(s.shader) && s.borderWidth <= 0
            && isNull(s.borderSides) && c.clips.length === 0)) return false;
        const ink = this.ink$_(e);
        if (ink == null) return true;
        switch (mask.$) {
            case 'image': return e.kind !== NodeKind.circle;
            case 'content': case 'vectorImage': return false;
            case 'shape':
                if (!(e.kind !== NodeKind.circle || mask.radius === radii.tl)) return false;
                c.fill$_$_$_$gradient$border$borderInk$dash(mask._0, Radii.init$_(mask.radius), ink);
                break;
            case 'path':
                if (!(radii.isZero && mask.strokes.length === 0 && bounds.insetBy(-0.01, -0.01).contains(mask.box))) return false;
                this.draw$_$_$_$_$ElementMask(mask, bounds, ink, c);
                break;
        }
        return true;
    },

    masked(e, mask, c, bounds, visible, body) {
        const area = c.t.area(mask.extent(bounds));
        if (!(!area.isEmpty && area.touches(visible))) return;
        const grouped = c.grouped(area, false, () => {
            body();
            H.loom_group_next();
            const stencil = c.clone();
            stencil.alpha = 1;
            stencil.clips = [];
            stencil.blend = null;
            if (mask.$ === 'content') {
                const element = mask._0;
                this.draw$_$_$_$_$Element(element, this.look(element), stencil, visible);
            } else {
                this.draw$_$_$_$_$ElementMask(mask, bounds, new Ink(0, 0, 0), stencil);
            }
            c.finish(GroupMix.mask);
        });
        if (!grouped) body();
    },

    draw$_$_$_$_$ElementMask(mask, bounds, ink, c) {
        switch (mask.$) {
            case 'content': break;
            case 'shape': c.fill$_$_$_$gradient$border$borderInk$dash(mask._0, Radii.init$_(mask.radius), ink); break;
            case 'image': this.stencil(mask._0, mask._1, mask.mode, c, bounds, ink); break;
            case 'vectorImage': {
                const frame = LoomImagePlacement.fit.rect(mask._0.size, bounds);
                c.vector(mask._0, frame, ink, null, null, true);
                break;
            }
            case 'path': {
                const vector = mask._0, node = mask._1;
                if (mask.strokes.length === 0) {
                    H.loom_path_begin();
                    c.trace(vector, node);
                    H.loom_path_fill(u32(ink.faded(c.alpha).packed), bool(mask.evenOdd));
                    return;
                }
                for (const stroke of mask.strokes) {
                    H.loom_path_begin();
                    c.trace(vector, node);
                    H.loom_path_stroke(u32(ink.faded(c.alpha).packed), f32(stroke.width * c.t.magnitude), u32(stroke.cap), u32(stroke.join));
                }
                break;
            }
        }
    },

    cut(e, look, canvas, visible) {
        const solid = canvas.clone();
        solid.alpha = 1;
        const name = e.style.blend, area = this.pose(e).then(canvas.t).area(new CGRect(0, 0, e.frame.size.width, e.frame.size.height));
        const grouped = canvas.grouped(area, true, () => {
            this.draw$_$_$_$_$Element(e, look, name === 'destinationOut' ? canvas : solid, visible);
            canvas.finish(name === 'sourceOut' ? GroupMix.outside : GroupMix.erase);
        });
        if (grouped && name === 'copy') this.draw$_$_$_$_$Element(e, look, canvas, visible);
    },
};

export function install() {
    Object.assign(Canvas.prototype, canvasMembers);
    Object.assign(Painter, painterStatics);
    Object.assign(Painter.prototype, painterMembers);
}
