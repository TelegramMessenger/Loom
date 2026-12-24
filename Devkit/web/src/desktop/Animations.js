import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { eq } from '../core/swift.js';
import { K } from '../core/Value.js';
import { Insets, ColorRef } from '../core/Style.js';
import { LoomChildSwap } from '../core/ContainerSwap.js';
import { NodeKind, PropKey } from '../core/Document.js';
import { LoomCurve, LoomCurveKind, LoomKeyframes } from '../core/Motion.js';
import { LoomRotation3D } from '../core/Rotation3D.js';
import { LoomKeyframeSegments, LoomKeyframeTrack, LoomKeyframeClock } from '../core/KeyframeSampler.js';
import { LoomKeyframeSizes } from '../core/KeyframeSizes.js';
import { StrokeTrim } from '../core/StrokeTrim.js';
import { LoomPathMorph } from '../core/PathMorph.js';
import { Affine } from './Affine.js';
import { Radii } from './Canvas.js';
import { Ink } from './Theme.js';
import { Images } from './Images.js';
import { Look } from './Look.js';
import { ViewClock } from './ViewClock.js';
import { SettlingKeyframes } from './SettlingKeyframes.js';
import { KeyframeMask } from './MovingMask.js';

export function remainder(x, y) {
    if (!Number.isFinite(x) || Number.isNaN(y) || y === 0) return NaN;
    if (!Number.isFinite(y)) return x;
    const r = x % y, ay = Math.abs(y), ar = Math.abs(r);
    if (ar > ay / 2) return r - Math.sign(r) * ay;
    if (ar === ay / 2) {
        const q = Math.round((x - r) / y);
        if (q % 2 !== 0) return r - Math.sign(r) * ay;
    }
    return r;
}

export function blended(a, to, t) { return typeof a === 'number' ? a + (to - a) * t : a.blended(to, t); }
export const Blended = Object.freeze({ blended });

const axes = ['x', 'y', 'z'];

export class Turn {
    constructor(e) {
        this.sx = 1.0;
        this.sy = 1.0;
        this.angle = 0.0;
        this.x = 0.0;
        this.y = 0.0;
        this.spin = new LoomRotation3D();
        if (e === undefined) return;
        if (e.style === undefined) {
            this.sx = e.scale;
            this.sy = e.scale;
            this.spin.degrees.y = e.degrees;
            this.spin.depth = -1 / LoomChildSwap.perspective;
            this.anchor = new CGPoint(0.5, 0.5);
            this.inset = new Insets();
            return;
        }
        const s = e.style;
        this.sx = s.scale * s.scaleX * (s.flipsForRightToLeft ? -1 : 1);
        this.sy = s.scale * s.scaleY;
        this.angle = s.rotation;
        this.x = s.offsetX;
        this.y = s.offsetY;
        if (!s.rotation3D.isNull) {
            const rotation = LoomRotation3D.init$_(s.rotation3D);
            if (rotation !== null) this.spin = rotation;
        }
        this.anchor = s.transformAnchor;
        switch (e.kind) {
            case NodeKind.divider: case NodeKind.image: case NodeKind.media: case NodeKind.segments: case NodeKind.spinner: case NodeKind.svg:
                this.inset = s.padding;
                break;
            default: this.inset = new Insets();
        }
    }

    static init$_$Card(card) { return new Turn(card); }

    clone() {
        const t = new Turn();
        t.sx = this.sx;
        t.sy = this.sy;
        t.angle = this.angle;
        t.x = this.x;
        t.y = this.y;
        t.spin = this.spin.clone();
        t.anchor = this.anchor;
        t.inset = this.inset;
        return t;
    }

    equals(o) {
        return o instanceof Turn && this.sx === o.sx && this.sy === o.sy && this.angle === o.angle && this.x === o.x && this.y === o.y
            && this.spin.equals(o.spin) && this.anchor.equals(o.anchor) && this.inset.equals(o.inset);
    }

    blended(to, t) {
        const out = to.clone();
        out.sx = blended(this.sx, to.sx, t);
        out.sy = blended(this.sy, to.sy, t);
        out.angle = this.angle + remainder(to.angle - this.angle, 360) * t;
        out.x = blended(this.x, to.x, t);
        out.y = blended(this.y, to.y, t);
        if (!this.spin.equals(to.spin)) out.spin = this.spin.blended(to.spin, t);
        return out;
    }

    get facesAway() { return !this.spin.isZero && this.spin.transform.facesAway; }

    pose(frame) {
        const place = Affine.translation(frame.minX, frame.minY);
        if (!(this.sx !== 1 || this.sy !== 1 || this.angle !== 0 || this.x !== 0 || this.y !== 0 || !this.spin.isZero)) return place;
        const inset = this.inset, anchor = this.anchor;
        const width = Math.max(0, frame.width - inset.horizontal), height = Math.max(0, frame.height - inset.vertical);
        const w = inset.leading + width * anchor.x, h = inset.top + height * anchor.y;
        let pose = Affine.translation(-w, -h);
        if (!this.spin.isZero) pose = pose.then(Affine.init$flat(this.spin.transform.flattened(new CGPoint(width * (0.5 - anchor.x), height * (0.5 - anchor.y)))));
        return pose.then(Affine.rotation(this.angle * Math.PI / 180)).then(Affine.scale(this.sx, this.sy)).then(Affine.translation(w + this.x, h + this.y)).then(place);
    }
}

export class Tone {
    constructor(fields) {
        this.color = null;
        this.ink = null;
        this.state = false;
        if (fields) Object.assign(this, fields);
    }

    clone() { return new Tone({ color: this.color, ink: this.ink, state: this.state }); }

    equals(o) { return o instanceof Tone && eq(this.color, o.color); }

    blended(to, t) {
        let from = this.ink ?? to.ink?.opaque(0) ?? null, end = to.ink ?? this.ink?.opaque(0) ?? null;
        if (from === null || end === null) return to;
        if (from.a === 0) from = end.opaque(0);
        if (end.a === 0) end = from.opaque(0);
        return new Tone({ color: to.color, ink: from.mixed(end, Math.max(0, Math.min(1, t))), state: to.state });
    }
}

const plus = (a, b) => new CGPoint(a.x + b.x, a.y + b.y);
const minus = (a, b) => new CGPoint(a.x - b.x, a.y - b.y);
const isNear = (a, p) => Math.abs(a.x - p.x) < 0.01 && Math.abs(a.y - p.y) < 0.01;
const isZeroPoint = p => p.x === 0 && p.y === 0;

export class Track {
    constructor(value) {
        this.target = value;
        this.start = null;
    }

    clone() {
        const t = new Track(this.target);
        t.start = this.start;
        return t;
    }

    value(time) {
        const start = this.start;
        if (start === null) return this.target;
        return blended(start.value, this.target, start.curve.progress(time - start.time));
    }

    aim(value, curve, time, keeps = false, tail = 0) {
        const start = this.start;
        if (start !== null && time - start.time >= start.curve.delay + start.curve.duration + tail) this.start = null;
        if (!eq(value, this.target)) this.start = this.run(curve, time, keeps);
        this.target = value;
        return this.value(time);
    }

    run(curve, time, keeps) {
        if (curve != null) return { value: this.value(time), time, curve };
        return keeps ? this.start : null;
    }

    get running() { return this.start !== null; }

    moves(time) {
        const start = this.start;
        return start !== null ? time - start.time < start.curve.delay + start.curve.duration : false;
    }

    carry(point) {
        const start = this.start;
        if (start !== null) {
            const value = new CGPoint(start.value.x + point.x - this.target.x, start.value.y + point.y - this.target.y);
            this.start = { value, time: start.time, curve: start.curve };
        }
        this.target = point;
    }
}

const shownFields = ['frame', 'padding', 'opacity', 'turn', 'radii', 'fill', 'border', 'edge', 'sides', 'shadow', 'dividerInk', 'gradientColors', 'gradientStops',
    'gradientAngle', 'blur', 'shadowOpacity', 'revealMask', 'pathFrame', 'pathStroke', 'dashPhase'];

export class Shown {
    constructor(fields) {
        this.shadow = null;
        this.dividerInk = null;
        this.gradientColors = null;
        this.gradientStops = null;
        this.gradientAngle = null;
        this.blur = null;
        this.shadowOpacity = null;
        this.revealMask = null;
        this.pathFrame = null;
        this.pathStroke = null;
        this.dashPhase = null;
        if (fields) Object.assign(this, fields);
    }

    clone() {
        const out = new Shown();
        for (const name of shownFields) out[name] = this[name];
        out.turn = this.turn.clone();
        out.fill = this.fill.clone();
        out.edge = this.edge.clone();
        return out;
    }
}

export class Moving {
    constructor(look) { this.look = look; }
}
for (const name of shownFields) Object.defineProperty(Moving.prototype, name, { get() { return this.look[name]; } });

export class KeyframeFill {
    constructor(colors, segments) {
        this.colors = colors;
        this.segments = segments;
    }

    static init$_$for(frames, element) {
        const shape = element.kind === NodeKind.rect || element.kind === NodeKind.circle || element.kind === NodeKind.divider || element.style.pathData !== '';
        const name = shape && frames.colors.has('foreground') ? 'foreground' : 'background';
        const values = frames.colors.get(name);
        if (values === undefined || values.length < 2) return null;
        return new KeyframeFill(values.map(v => ColorRef.init$_(v)), new LoomKeyframeSegments(values.length, frames, name));
    }

    ink(progress, palette) {
        const part = this.segments.sample$at(progress);
        if (part === null || !Number.isFinite(part.fraction)) return null;
        const resolve = i => { const c = this.colors[i]; return c !== null ? palette.ink$_$_(c, 'text') : new Ink(0, 0, 0, 0); };
        if (part.fraction <= 0) return resolve(part.from);
        if (part.fraction >= 1) return resolve(part.to);
        return resolve(part.from).mixedPremultiplied(resolve(part.to), part.fraction);
    }
}

export class GradientTrack {
    constructor(frames, segments) {
        this.frames = frames;
        this.segments = segments;
    }

    static init$_$name$decode(k, name, decode) {
        const source = k.lists.get(name);
        if (source === undefined || source.length < 2) return null;
        const rows = source.map(v => decode(v.asList ?? []));
        const first = rows[0];
        if (first.length === 0 || !rows.every(r => r.length === first.length)) return null;
        return new GradientTrack(rows, new LoomKeyframeSegments(rows.length, k, name));
    }

    sample(progress, count, mix) {
        if (this.frames[0].length !== count) return null;
        const part = this.segments.sample$at(progress);
        if (part === null || !Number.isFinite(part.fraction)) return null;
        const t = Math.min(1, Math.max(0, part.fraction));
        const a = this.frames[part.from], b = this.frames[part.to], n = Math.min(a.length, b.length), out = [];
        for (let i = 0; i < n; i++) out.push(mix(a[i], b[i], t));
        return out;
    }
}

export class PathFrame {
    constructor(content, node) {
        this.content = content;
        this.node = node;
    }

    static init$_(data) {
        const content = Images.compilePath(data)?.content ?? null;
        if (content === null) return null;
        const node = content.nodes.find(n => !n.group && n.verbCount > 0) ?? null;
        if (node === null) return null;
        return new PathFrame(content, node);
    }

    equals(o) { return o instanceof PathFrame && this.content.equals(o.content) && this.node.equals(o.node); }

    static fit(box, size) {
        if (!(box.width > 0 || box.height > 0)) return new Affine();
        const k = Math.min(box.width > 0 ? size.width / box.width : Infinity, box.height > 0 ? size.height / box.height : Infinity);
        const dx = (size.width - box.width * k) / 2, dy = (size.height - box.height * k) / 2;
        return Affine.translation(-box.minX, -box.minY).then(Affine.scale(k, k)).then(Affine.translation(dx, dy));
    }

    refitted(old, next, size) {
        const from = old.content.box(old.node), to = next.content.box(next.node);
        if (from === null || to === null || from.equals(to)) return this;
        const back = PathFrame.fit(to, size).inverse;
        if (back === null) return this;
        const move = PathFrame.fit(from, size).then(back);
        const result = this.content.clone();
        const points = result.points.slice();
        for (let i = 0; i < points.length - 1; i += 2) {
            const point = move.apply$_$_(points[i], points[i + 1]);
            points[i] = Math.fround(point.x);
            points[i + 1] = Math.fround(point.y);
        }
        result.points = points;
        return new PathFrame(result, this.node);
    }

    blended(other, fraction) {
        if (fraction === 0) return this;
        if (fraction === 1) return other;
        const result = this.content.clone();
        const a = this.content.points, b = other.content.points, n = Math.min(a.length, b.length), points = [];
        for (let i = 0; i < n; i++) points.push(Math.fround(a[i] + (b[i] - a[i]) * fraction));
        result.points = points;
        return new PathFrame(result, this.node);
    }
}

class MorphingPath {
    constructor(data) {
        this.data = data;
        this.track = null;
    }

    get running() { return this.track !== null; }

    value(time) { return this.track?.value(time) ?? null; }

    aim(next, fits, size, curve, time, keeps, tail) {
        if (next !== this.data) {
            let old = this.track;
            if (old === null) {
                const frame = PathFrame.init$_(this.data);
                old = frame === null ? null : new Track(frame);
            }
            this.track = null;
            this.data = next;
            const run = old?.run(curve, time, keeps) ?? null;
            const made = run === null ? null : PathFrame.init$_(next);
            if (run !== null && made !== null) {
                const start = LoomPathMorph.start(fits ? run.value.refitted(old.target, made, size) : run.value, made, frame => frame.content.verbs);
                if (start !== null) {
                    const morph = new Track(start);
                    morph.aim(made, run.curve, run.time);
                    this.track = morph;
                }
            }
        }
        const track = this.track;
        if (track === null) return null;
        const shown = track.aim(track.target, curve, time, false, tail);
        if (!track.running) {
            this.track = null;
            return null;
        }
        return shown;
    }
}

class MovingShadow {
    constructor(plan) {
        this.plan = plan;
        this.opacity = new Track(plan?.opacity ?? 0);
        this.radius = new Track(plan?.radius ?? 0);
        this.offset = new Track(new CGPoint(plan?.offset.width ?? 0, plan?.offset.height ?? 0));
    }

    get running() { return this.opacity.running || this.radius.running || this.offset.running; }

    value(time) {
        if (this.plan === null) return null;
        const shown = this.plan.clone();
        const place = this.offset.value(time);
        shown.opacity = Math.min(1, Math.max(0, Math.fround(this.opacity.value(time))));
        shown.radius = Math.max(0, this.radius.value(time));
        shown.offset = new CGSize(place.x, place.y);
        return shown;
    }

    aim(next, curve, fading, time, keeps, tail) {
        if (this.plan === null && next === null) return null;
        const strength = this.opacity.aim(next?.opacity ?? 0, fading, time, keeps, tail);
        const source = next ?? (this.opacity.running ? this.plan : null);
        if (source === null) {
            Object.assign(this, new MovingShadow(null));
            return null;
        }
        const shown = source.clone();
        const glide = this.plan === null ? null : curve;
        this.plan = shown.clone();
        const place = this.offset.aim(new CGPoint(shown.offset.width, shown.offset.height), glide, time, keeps, tail);
        shown.offset = new CGSize(place.x, place.y);
        shown.radius = Math.max(0, this.radius.aim(shown.radius, glide, time, keeps, tail));
        shown.opacity = Math.min(1, Math.max(0, Math.fround(strength)));
        return shown;
    }
}

function sameArray(a, b) {
    if (a.length !== b.length) return false;
    for (let i = 0; i < a.length; i++) if (a[i] !== b[i]) return false;
    return true;
}

export class PathTrack {
    constructor(frames, segments, discrete) {
        this.frames = frames;
        this.segments = segments;
        this.discrete = discrete;
    }

    static init$_(k) {
        const values = k.lists.get('path');
        if (values === undefined || values.length < 2) return null;
        const decoded = [];
        for (const value of values) {
            const data = value.asString;
            const frame = data === null ? null : PathFrame.init$_(data);
            if (frame === null) return null;
            decoded.push(frame);
        }
        const first = decoded[0].content;
        const discrete = decoded.slice(1).some(f => !sameArray(f.content.verbs, first.verbs) || f.content.points.length !== first.points.length);
        return new PathTrack(decoded, new LoomKeyframeSegments(decoded.length, k, 'path'), discrete);
    }

    sample(progress) {
        if (!Number.isFinite(progress)) return null;
        if (this.discrete) {
            const index = Math.trunc(Math.min(1, Math.max(0, progress)) * this.frames.length);
            return this.frames[Math.min(index, this.frames.length - 1)];
        }
        const part = this.segments.sample$at(progress);
        if (part === null || !Number.isFinite(part.fraction)) return null;
        return this.frames[part.from].blended(this.frames[part.to], part.fraction);
    }
}

const channelNames = ['x', 'y', 'rotation', 'scale', 'scaleX', 'scaleY', 'opacity', 'cornerRadius', 'width', 'height'];

export class DesktopKeyframes {
    constructor(k, element, now, clock) {
        this.path = element.style.pathData === '' ? null : PathTrack.init$_(k);
        this.gradientColors = GradientTrack.init$_$name$decode(k, 'gradientColors', list => {
            const colors = list.map(v => ColorRef.init$_(v));
            return colors.length === 1 ? colors.concat(colors) : colors;
        });
        this.gradientStops = GradientTrack.init$_$name$decode(k, 'gradientStops', list => list.map(v => v.asDouble ?? 0));
        const angles = k.values.get('startAngle');
        this.gradientAngle = angles !== undefined && angles.length >= 2 ? LoomKeyframeTrack.init$_$in$named(angles, k, 'startAngle') : null;
        this.fill = k.colors.size === 0 ? null : KeyframeFill.init$_$for(k, element);
        this.source = k;
        let start = clock(k.since ?? now) + k.delay;
        if (k.globalPhase && k.since == null) {
            const period = Math.max(0.001, k.duration) * (k.autoreverse ? 2 : 1), begin = now + k.delay;
            start = clock(begin) - begin % period;
        }
        this.clock = new LoomKeyframeClock(k, start);
        const channels = new Map();
        for (const name of channelNames) {
            const values = k.values.get(name);
            if (values !== undefined && values.length > 0) channels.set(name, LoomKeyframeTrack.init$_$in$named(values, k, name));
        }
        this.hasMask = element.style.mask.isNull && [...k.values.keys()].some(name => LoomKeyframes.maskTracks.has(name));
        if (this.hasMask) {
            for (const name of LoomKeyframes.maskTracks) {
                const values = k.values.get(name);
                if (values === undefined || values.length === 0) continue;
                const samples = name === 'maskX' || name === 'maskY' ? values : values.map(v => Math.max(0, v));
                channels.set(name, LoomKeyframeTrack.init$_$in$named(samples, k, name));
            }
        }
        const blur = k.values.get('blur');
        if (blur !== undefined && blur.length > 0) channels.set('blur', LoomKeyframeTrack.init$_$in$named(blur.map(v => Math.min(200, Math.max(0, v))), k, 'blur'));
        const shadow = k.values.get('shadowOpacity');
        if (shadow !== undefined && shadow.length > 0 && (element.style.shadow > 0 || !element.style.shadowStyle.isNull)) {
            channels.set('shadowOpacity', LoomKeyframeTrack.init$_$in$named(shadow, k, 'shadowOpacity'));
        }
        if (element.style.pathData !== '') {
            for (const name of LoomKeyframes.shapeTracks) {
                const values = k.values.get(name);
                if (values === undefined || values.length === 0) continue;
                if (name === 'lineDashPhase' && element.style.dash.isNull) continue;
                channels.set(name, LoomKeyframeTrack.init$_$in$named(values.map(v => StrokeTrim.keyframe(name, v)), k, name));
            }
        }
        this.tracks = channels;
    }

    apply(e, look, palette, now) {
        const scrub = e.style.scrub ?? null;
        const u = scrub ?? this.clock.progress(now);
        if (u == null) return false;
        const gradient = e.style.gradient.asRecord;
        const count = gradient?.get('colors')?.asList?.length ?? null;
        if ((this.gradientColors !== null || this.gradientStops !== null || this.gradientAngle !== null) && gradient != null && count !== null && count > 0) {
            const angle = this.gradientAngle?.value$at$Double(u) ?? null;
            if (angle !== null && Number.isFinite(angle) && gradient.get('type')?.asString === 'conic') look.gradientAngle = angle;
            look.gradientColors = this.gradientColors?.sample(u, Math.max(2, count), (a, b, t) => palette.ink$_$_(a, 'clear').mixedPremultiplied(palette.ink$_$_(b, 'clear'), t)) ?? null;
            look.gradientStops = this.gradientStops?.sample(u, Math.max(2, count), (a, b, t) => a + (b - a) * t) ?? null;
        }
        const shape = this.path?.sample(u) ?? null;
        if (shape !== null) look.pathFrame = shape;
        if (!(shape !== null || this.fill !== null || this.tracks.size > 0 || look.gradientColors !== null || look.gradientStops !== null || look.gradientAngle !== null)) return false;
        const sample = name => {
            const track = this.tracks.get(name);
            if (track === undefined) return null;
            const value = track.value$at$Double(u);
            return Number.isFinite(value) ? value : null;
        };
        if (e.style.pathData !== '') {
            const width = sample('lineWidth');
            if (width !== null) look.border = Math.max(0, width);
            look.dashPhase = sample('lineDashPhase');
            const start = sample('strokeStart'), end = sample('strokeEnd');
            if (start !== null || end !== null) {
                const trim = look.pathStroke ?? StrokeTrim.init$_(e.style.stroke);
                look.pathStroke = new StrokeTrim(start ?? trim.start, end ?? trim.end);
            }
        }
        let value;
        if ((value = sample('blur')) !== null) look.blur = Math.min(200, Math.max(0, value));
        if ((value = sample('shadowOpacity')) !== null) look.shadowOpacity = Math.min(1, Math.max(0, value));
        if ((value = sample('opacity')) !== null) look.opacity = Math.min(1, Math.max(0, value));
        if ((value = sample('x')) !== null) look.turn.x = e.mirroredInParent ? -value : value;
        if ((value = sample('y')) !== null) look.turn.y = value;
        if ((value = sample('rotation')) !== null) look.turn.angle = value;
        const scale = sample('scale');
        if ((value = sample('scaleX') ?? scale) !== null) look.turn.sx = e.style.flipsForRightToLeft ? -value : value;
        if ((value = sample('scaleY') ?? scale) !== null) look.turn.sy = value;
        look.frame = LoomKeyframeSizes.frame(look.frame, sample('width'), sample('height'), e.style.transformAnchor, e.style.anchor.isNull);
        if (this.hasMask && e.style.mask.isNull) {
            const width = Math.max(0, sample('maskWidth') ?? look.frame.width);
            const height = Math.max(0, sample('maskHeight') ?? look.frame.height);
            const x = (look.frame.width - width) / 2 + (sample('maskX') ?? 0);
            const y = (look.frame.height - height) / 2 + (sample('maskY') ?? 0);
            const radius = Math.min(width / 2, height / 2, Math.max(0, sample('maskRadius') ?? 0));
            look.revealMask = new KeyframeMask(new CGRect(x, y, width, height), radius, this.source.maskInverted);
        }
        if ((value = sample('cornerRadius')) !== null) look.radii = Radii.init$_(Math.max(0, value));
        const ink = this.fill?.ink(u, palette) ?? null;
        if (ink !== null) {
            if (e.kind === NodeKind.divider) look.dividerInk = ink;
            else look.fill.ink = ink;
        }
        return scrub === null;
    }
}

class Motion {
    constructor(e, look) {
        this.element = e;
        this.link = e.link;
        this.host = e.layoutParent ?? null;
        this.frames = null;
        this.settling = null;
        this.paint = 0;
        this.rest = null;
        this.lent = false;
        this.center = new Track(new CGPoint(look.frame.midX, look.frame.midY));
        this.size = new Track(look.frame.size);
        this.padding = new Track(look.padding);
        this.opacity = new Track(look.opacity);
        this.turn = new Track(look.turn);
        this.radii = new Track(look.radii);
        this.fill = new Track(look.fill);
        this.border = new Track(look.border);
        this.edge = new Track(look.edge);
        this.blur = new Track(Look.blur(e));
        this.path = new MorphingPath(e.style.pathData);
        this.stroke = new Track(StrokeTrim.init$_(e.style.stroke));
        this.sides = new Track(look.sides);
        this.shadow = new MovingShadow(look.shadow);
    }

    look(model, time) {
        const out = model.clone();
        if (this.size.running || this.center.running) {
            const size = this.size.value(time), middle = this.center.value(time);
            out.frame = new CGRect(middle.x - size.width / 2, middle.y - size.height / 2, size.width, size.height);
        }
        out.padding = this.padding.value(time);
        out.opacity = Math.max(0, Math.min(1, this.opacity.value(time)));
        out.turn = this.turn.value(time);
        out.radii = this.radii.value(time);
        out.fill = this.fill.value(time);
        out.border = Math.max(0, this.border.value(time));
        out.edge = this.edge.value(time);
        if (this.blur.running) out.blur = Math.max(0, this.blur.value(time));
        out.pathFrame = this.path.value(time);
        out.sides = this.sides.value(time);
        out.shadow = this.shadow.value(time);
        if (this.stroke.running) out.pathStroke = this.stroke.value(time);
        return out;
    }

    get origin() { return new CGPoint(this.center.target.x - this.size.target.width / 2, this.center.target.y - this.size.target.height / 2); }

    get running() {
        return this.center.running || this.size.running || this.padding.running || this.opacity.running || this.turn.running || this.radii.running
            || this.fill.running || this.border.running || this.edge.running || this.blur.running || this.path.running || this.stroke.running
            || this.sides.running || this.shadow.running;
    }
}

class Timing {
    constructor(e, clock, paint) {
        this.element = e;
        this.link = e.link;
        this.clock = clock;
        this.paint = paint;
    }
}

class Rest {
    constructor(fields) {
        this.frame = fields.frame;
        this.stamp = fields.stamp;
        this.palette = fields.palette;
        this.pressed = fields.pressed;
        this.hovered = fields.hovered;
    }
    equals(o) {
        return o instanceof Rest && this.frame.equals(o.frame) && this.stamp === o.stamp && this.palette === o.palette && this.pressed === o.pressed && this.hovered === o.hovered;
    }
}

class Scrolled {
    constructor(moved = false, carry = CGPoint.zero, slide = CGPoint.zero) {
        this.moved = moved;
        this.carry = carry;
        this.slide = slide;
    }
}

class Slide {
    constructor(element) {
        this.element = element;
        this.track = new Track(CGPoint.zero);
        this.paint = 0;
    }

    clone() {
        const c = new Slide(this.element);
        c.track = this.track.clone();
        c.paint = this.paint;
        return c;
    }
}

function filterMap(map, keep) {
    const out = new Map();
    for (const [k, v] of map) if (keep(v)) out.set(k, v);
    return out;
}

export class Animations {
    static Rest = Rest;
    static Scrolled = Scrolled;

    constructor(document) {
        this.timings = new Map();
        this.motions = new Map();
        this.offsets = new Map();
        this.lastOffsets = new Map();
        this.paint = 0;
        this.painted = 0;
        this.time = 0.0;
        this.still = false;
        this.tracking = false;
        this.lending = false;
        this.update = null;
        this.nextUpdate = null;
        this.left = new Map();
        this.size = CGSize.zero;
        this.shifts = new Map();
        this.slides = new Map();
        this.carriers = new Set();
        this.scrolled = new Scrolled();
        this.lag = 0.0;
        this.tail = 0.0;
        this.reordered = null;
        const covered = Animations.nodes(document, new Set([PropKey.animation, PropKey.colorAnimation, PropKey.keyframes]));
        this.nodes = covered.size === 0 ? [] : document.nodes.map((_, i) => covered.has(i));
        this.timed = Animations.nodes(document, new Set([PropKey.speed, PropKey.timeOffset, PropKey.beginTime]));
    }

    static nodes(document, keys) {
        const out = new Set();
        document.nodes.forEach((node, i) => { if (node.props.some(p => keys.has(p.key))) out.add(i); });
        return out;
    }

    owns(e) { const n = e.node; return n >= 0 && n < this.nodes.length && this.nodes[n]; }

    covers(e) { return this.owns(e) || (this.lending && (this.motions.has(e) || this.left.has(e))); }

    leaves(e) { return !this.covers(e) && (this.timed.size === 0 || !this.timed.has(e.node)); }

    lend(curve, onlyMoves) {
        const next = this.nextUpdate;
        this.nextUpdate = { curve: next !== null ? (next.curve.duration > curve.duration ? next.curve : curve) : curve, onlyMoves: onlyMoves && next?.onlyMoves !== false };
    }

    leave(e, frame) {
        if (!this.left.has(e)) this.left.set(e, { element: e, frame });
        this.lending = true;
    }

    record(e, look) {
        const motion = this.motion(e) ?? this.leftMotion(e, look) ?? this.track(e, look);
        if (this.owns(e)) return;
        motion.lent = true;
        this.lending = true;
    }

    follow(e) {
        if (this.timed.size === 0 || !this.timed.has(e.node)) return;
        const now = e.layoutParent != null ? this.local(e.layoutParent, this.time) : this.time;
        const timing = this.timings.get(e);
        if (timing !== undefined && timing.element === e && timing.link === e.link) {
            timing.paint = this.paint;
            timing.clock.follow(e.style, now);
        } else {
            this.timings.set(e, new Timing(e, new ViewClock(e.style, now), this.paint));
        }
    }

    stands(e) {
        if (this.timed.size === 0) return false;
        for (let x = e; x != null; x = x.layoutParent) if (this.timed.has(x.node) && ViewClock.stands(x.style)) return true;
        return false;
    }

    clock(e, time) { return this.local(e, time - this.lag); }

    repeating(delay, last, body) {
        const outer = [this.lag, this.tail];
        this.lag = this.lag + delay;
        this.tail = this.tail + Math.max(0, last);
        try {
            body();
        } finally {
            [this.lag, this.tail] = outer;
        }
    }

    trail(e, now) { return this.tail === 0 ? 0 : Math.max(0, now - this.local(e, this.time - this.tail)); }

    local(e, time) {
        if (this.timed.size === 0) return time;
        const outer = e.layoutParent != null ? this.local(e.layoutParent, time) : time;
        const timing = this.timed.has(e.node) ? this.timings.get(e) : undefined;
        if (timing === undefined || timing.element !== e) return outer;
        return timing.clock.time(outer);
    }

    shift(e, carried, slid) {
        const known = this.shifts.get(e);
        this.shifts.set(e, { element: e, carried: plus(carried, known?.carried ?? CGPoint.zero), slid: plus(slid, known?.slid ?? CGPoint.zero) });
    }

    begin(time, size, tracking) {
        if (this.slides.size > 0) this.slides = filterMap(this.slides, v => v.element != null);
        if (this.painted < this.motions.size) this.motions = filterMap(this.motions, m => m.paint === this.paint);
        if (this.timings.size > 0) this.timings = filterMap(this.timings, t => t.paint === this.paint);
        this.painted = 0;
        this.paint += 1;
        this.still = !size.equals(this.size);
        this.tracking = tracking;
        this.time = time;
        this.size = size;
        const swap = this.offsets;
        this.offsets = this.lastOffsets;
        this.lastOffsets = swap;
        this.offsets.clear();
        this.scrolled = new Scrolled();
        this.update = this.nextUpdate;
        this.nextUpdate = null;
        if (this.lending) this.lending = this.left.size > 0 || [...this.motions.values()].some(m => m.lent);
    }

    end() {
        this.update = null;
        this.left = new Map();
        this.shifts = new Map();
        this.carriers = new Set();
    }

    moves(e) {
        const m = this.motions.get(e);
        return m !== undefined ? m.center.running || m.size.running || m.turn.running : false;
    }

    enter(e) {
        this.offsets.set(e, e.scrollOffset);
        const last = this.lastOffsets.get(e);
        this.scrolled = new Scrolled(last !== undefined ? !last.equals(e.scrollOffset) : false);
        if (this.shifts.size === 0 && this.slides.size === 0) return false;
        const known = this.slides.get(e);
        const slide = known !== undefined && known.element === e ? known.clone() : new Slide(e);
        const time = this.clock(e, this.time);
        const shift = this.shifts.get(e);
        if (shift !== undefined) {
            this.scrolled.moved = false;
            this.scrolled.carry = shift.carried;
            if (slide.paint !== this.paint) {
                slide.paint = this.paint;
                if (!isZeroPoint(shift.slid)) slide.track = new Track(minus(slide.track.value(time), shift.slid));
            }
        }
        this.scrolled.slide = this.lag > 0 ? slide.track.value(time)
            : slide.track.aim(CGPoint.zero, this.still || this.tracking ? null : this.update?.curve ?? null, time, false, this.trail(e, time));
        if (slide.track.running) this.slides.set(e, slide);
        else this.slides.delete(e);
        return slide.track.running;
    }

    isCarried(e) {
        for (let x = e.parent; x != null && !x.kind.isScroll; x = x.parent) if (this.carriers.has(x)) return true;
        return false;
    }

    motion(e) {
        const motion = this.motions.get(e);
        if (motion === undefined || motion.element !== e || motion.link !== e.link || motion.host !== (e.layoutParent ?? null)) return null;
        return motion;
    }

    track(e, look) {
        const made = new Motion(e, look);
        this.keep(made);
        const old = this.motions.get(e);
        this.motions.set(e, made);
        if (old !== undefined && old.paint === this.paint) this.painted -= 1;
        return made;
    }

    leftMotion(e, look) {
        const place = this.left.get(e);
        if (place === undefined) return null;
        const old = look.clone();
        old.frame = place.frame;
        old.radii = Radii.init$_$_(e.style, place.frame.size);
        const made = this.track(e, old);
        made.lent = true;
        return made;
    }

    keep(motion) {
        if (motion.paint !== this.paint) this.painted += 1;
        motion.paint = this.paint;
    }

    rests(e, rest) {
        if (this.tail !== 0) return false;
        const motion = this.motion(e);
        if (motion === null || !eq(motion.rest, rest)) return false;
        this.keep(motion);
        return true;
    }

    settle(e, rest) {
        const motion = this.motions.get(e);
        if (motion === undefined) return;
        if (!this.owns(e)) {
            this.motions.delete(e);
            this.painted -= 1;
            return;
        }
        if (!(this.timed.size === 0 && this.tail === 0)) return;
        const played = motion.frames !== null ? motion.frames.clock.progress(this.time) == null : e.style.keyframes == null;
        motion.rest = played && !motion.running && motion.settling === null ? rest : null;
    }

    shown(e, look, palette, reduced) {
        const s = e.style, now = this.time, time = this.clock(e, now);
        const present = (motion, model) => {
            if (reduced) {
                motion.frames = null;
                motion.settling = null;
                return { look: model.clone(), running: motion.running };
            }
            let output = model.clone();
            if (motion.settling !== null && motion.settling.apply(output, time) === false) motion.settling = null;
            if (!eq(motion.frames?.source ?? null, s.keyframes ?? null)) {
                const old = motion.frames;
                if (old !== null) {
                    const left = output.clone();
                    motion.settling = !this.still && old.apply(e, left, palette, time) ? SettlingKeyframes.init$leaving$shown$at(old.source, left, time) : null;
                    output = model.clone();
                    if (motion.settling !== null) motion.settling.apply(output, time);
                }
                motion.frames = s.keyframes != null ? new DesktopKeyframes(s.keyframes, e, now, t => this.local(e, t)) : null;
            }
            const playing = motion.frames !== null && motion.frames.apply(e, output, palette, time) === true;
            return { look: output, running: playing || motion.settling !== null || motion.running };
        };
        const motion = this.motion(e) ?? this.leftMotion(e, look);
        if (motion === null) return present(this.track(e, look), look);
        this.keep(motion);
        if (this.lag !== 0) return present(motion, motion.look(look, time));
        const tail = this.trail(e, time);
        const lands = this.still || this.tracking, own = s.animation > 0;
        const curve = lands ? null : own ? s.animationCurve ?? new LoomCurve(LoomCurveKind.timing('default'), s.animation, 0) : this.update?.curve ?? null;
        const dress = own || this.update?.onlyMoves === false ? curve : null;
        if (this.owns(e)) motion.lent = !own && (curve !== null || (motion.lent && motion.running));
        const keeps = motion.lent && !lands;
        const recolor = lands ? null : s.colorCurve ?? dress;
        const center = new CGPoint(look.frame.midX, look.frame.midY);
        const slides = this.reordered != null && e.layoutParent === this.reordered;
        if (slides || this.scrolled.moved && (e.layoutParentKind === NodeKind.list || e.layoutParentKind === NodeKind.hlist)) motion.center.carry(center);
        if (!isZeroPoint(this.scrolled.carry) && !isNear(motion.origin, look.frame.origin) && !this.isCarried(e)) {
            const carried = plus(motion.center.target, this.scrolled.carry);
            motion.center.carry(isNear(carried, center) ? center : carried);
            this.carriers.add(e);
        }
        const kept = e.renderObject;
        const hollow = motion.lent && isNear(motion.origin, look.frame.origin) && !motion.running && kept instanceof Look && kept.isPlain && kept.isFrameOnly;
        const state = look.fill.state || motion.fill.target.state;
        const hover = this.still || s.animation <= 0 ? null : new LoomCurve(LoomCurveKind.timing('easeOut'), s.animation, 0);
        const out = look.clone();
        const slide = hollow ? null : curve;
        const size = motion.size.aim(look.frame.size, slide, time, keeps, tail), middle = motion.center.aim(center, slide, time, keeps, tail);
        if (motion.size.running || motion.center.running) {
            out.frame = new CGRect(middle.x - size.width / 2, middle.y - size.height / 2, size.width, size.height);
        }
        out.padding = motion.padding.aim(look.padding, curve, time, keeps, tail);
        out.opacity = Math.max(0, Math.min(1, motion.opacity.aim(look.opacity, dress, time, keeps, tail)));
        out.turn = motion.turn.aim(look.turn, dress, time, keeps, tail);
        out.radii = motion.radii.aim(look.radii, dress, time, keeps, tail);
        out.fill = motion.fill.aim(look.fill, state ? hover : recolor, time, keeps, tail);
        out.border = Math.max(0, motion.border.aim(look.border, dress, time, keeps, tail));
        out.edge = motion.edge.aim(look.edge, recolor, time, keeps, tail);
        const blur = motion.blur.aim(Look.blur(e), dress, time, keeps, tail);
        if (motion.blur.running) out.blur = Math.max(0, blur);
        out.pathFrame = motion.path.aim(s.pathData, s.contentMode !== 'original', out.frame.size, dress, time, keeps, tail);
        const grows = LoomPathMorph.start(motion.sides.target, look.sides, shownSides) !== null;
        out.sides = motion.sides.aim(look.sides, grows ? dress : null, time, keeps && grows, tail);
        out.shadow = motion.shadow.aim(look.shadow, dress, recolor, time, keeps, tail);
        if (e.kind === NodeKind.svg || s.pathData !== '') {
            const trim = motion.stroke.aim(StrokeTrim.init$_(s.stroke), dress, time, keeps, tail);
            if (motion.stroke.running) out.pathStroke = trim;
        }
        return present(motion, out);
    }
}

const shownSides = i => [i.top > 0, i.leading > 0, i.bottom > 0, i.trailing > 0];

export function install() {
    Object.assign(StrokeTrim.prototype, {
        blended(to, t) { return new StrokeTrim(blended(this.start, to.start, t), blended(this.end, to.end, t)); },
    });
    Object.assign(CGPoint.prototype, {
        blended(to, t) { return new CGPoint(blended(this.x, to.x, t), blended(this.y, to.y, t)); },
    });
    Object.assign(CGSize.prototype, {
        blended(to, t) { return new CGSize(Math.max(0, blended(this.width, to.width, t)), Math.max(0, blended(this.height, to.height, t))); },
    });
    Object.assign(Insets.prototype, {
        blended(to, t) {
            const side = (from, end) => Math.max(0, blended(from, end, t));
            return new Insets(side(this.top, to.top), side(this.leading, to.leading), side(this.bottom, to.bottom), side(this.trailing, to.trailing));
        },
    });
    Object.assign(Radii.prototype, {
        blended(to, t) {
            const out = new Radii();
            out.tl = Math.max(0, blended(this.tl, to.tl, t));
            out.tr = Math.max(0, blended(this.tr, to.tr, t));
            out.br = Math.max(0, blended(this.br, to.br, t));
            out.bl = Math.max(0, blended(this.bl, to.bl, t));
            return out;
        },
    });
    Object.assign(LoomRotation3D.prototype, {
        blended(to, t) {
            const out = to.clone();
            for (const axis of axes) out.degrees[axis] = to.degrees[axis] - remainder(to.degrees[axis] - this.degrees[axis], 360) * (1 - t);
            out.depth = blended(this.isZero ? to.depth : this.depth, to.isZero ? this.depth : to.depth, t);
            return out;
        },
    });
}
