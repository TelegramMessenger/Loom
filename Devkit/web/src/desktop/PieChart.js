import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { rounded } from '../core/swift.js';
import { Value } from '../core/Value.js';
import { LoomTimingCurve, LoomTiming } from '../core/Motion.js';
import { PieChartModel, PieChartLayout, PieChartCountUp, PieChartHover, PieChartParticles } from '../core/PieChartModel.js';
import { PieChartDrift } from '../core/PieChartDrift.js';
import { PieChartTotal } from '../core/PieChartTotal.js';
import { PieChartBubble } from '../core/PieChartBubble.js';
import { LoomPieChartSimulation } from '../core/PieChartSimulation.js';
import { LoomCounterRoll } from '../core/CounterRoll.js';
import { Align } from '../core/Style.js';
import { Affine } from './Affine.js';
import { Canvas, Radii } from './Canvas.js';
import { Face, Ink, Palette } from './Theme.js';
import { Span, Typesetter } from './Typesetter.js';
import { Painter } from './Painter.js';
import { Backdrop } from './Backdrop.js';
import { H, u32, bool, f32 } from './host.js';

let fadeCurve = null;

export class PieChartFade {
    static duration = 0.2;
    static get curve() { return fadeCurve ??= new LoomTimingCurve(LoomTiming.named('easeOut')); }

    constructor() {
        this.from = 0.0;
        this.to = 0.0;
        this.start = 0.0;
    }

    clone() {
        const c = new PieChartFade();
        c.from = this.from;
        c.to = this.to;
        c.start = this.start;
        return c;
    }

    value(time) {
        return this.isRunning(time) ? this.from + (this.to - this.from) * PieChartFade.curve.value(Math.max(0, (time - this.start) / PieChartFade.duration)) : this.to;
    }

    isRunning(time) { return this.from !== this.to && time < this.start + PieChartFade.duration; }

    show(shown, time) {
        if (this.to === (shown ? 1 : 0)) return;
        this.from = this.value(time);
        this.to = shown ? 1 : 0;
        this.start = time;
    }
}

class PieChartKey {
    constructor(style, palette) {
        this.style = style;
        this.palette = palette;
    }
    equals(o) { return o instanceof PieChartKey && this.style === o.style && this.palette === o.palette; }
}

export class PieChart {
    static get Model() { return PieChartModel; }

    constructor() {
        this.model = new PieChartModel();
        this.sectors = [];
        this.total = 0;
        this.hovered = null;
        this.bubble = null;
        this.fade = new PieChartFade();
        this.roll = null;
        this.drift = new PieChartDrift();
        this.countUp = new PieChartCountUp();
        this.hover = new PieChartHover();
        this.size = CGSize.zero;
        this.key = null;
        this.dismissed = null;
        this.pointer = null;
        this.label = null;
        this.totalText = null;
    }

    static of(e) {
        const chart = e.renderObject instanceof PieChart ? e.renderObject : new PieChart();
        e.renderObject = chart;
        return chart;
    }

    get layout() { return new PieChartLayout(this.size, this.model.strokeWidth); }

    update(e, palette, generation, size, pointer, still, time) {
        const key = new PieChartKey(e.styleStamp, generation);
        this.size = size;
        if (!key.equals(this.key)) {
            const previous = this.model, started = this.key !== null;
            this.key = key;
            this.model = PieChart.model(e, palette);
            if (!still) this.countUp.begin(this.model, previous, started, time);
        }
        if (still) this.countUp.cancel();
        else this.countUp.advance(this.model, time);
        const ids = this.model.items.map(item => item.id);
        if (!eqStrings(this.hover.ids, ids)) this.hover.retarget(ids, this.hovered, time);
        this.lay(time);
        if (!eqPoint(pointer, this.dismissed)) this.dismissed = null;
        this.pointer = pointer;
        const item = pointer == null ? null : this.model.item(pointer, size, id => this.slice(id));
        if ((item?.id ?? null) !== this.hovered) {
            this.hovered = item?.id ?? null;
            this.hover.retarget(ids, this.hovered, time);
        }
        const badge = this.dismissed === null ? item?.badge ?? null : null;
        if (badge != null) {
            const slice = item == null ? null : this.slice(item.id);
            if (slice != null) this.bubble = { badge, origin: this.layout.tooltipOrigin(slice) };
        }
        this.fade.show(badge != null, time);
        if (this.fade.value(time) === 0 && badge == null && !this.fade.isRunning(time)) this.bubble = null;
    }

    static model(e, palette) {
        const s = e.style;
        const model = new PieChartModel(PieChartModel.items(s.steps, ref => palette.ink$_$_(ref, 'accent'), x => x, x => x));
        model.text = s.text;
        model.stroke = palette.ink$_$_(s.borderColor, 'background');
        model.strokeWidth = s.lineWidth ?? 1;
        model.textColor = palette.ink$_$_(s.foreground, 'text');
        model.labelColor = palette.ink$_$_(s.tint, 'white');
        return model;
    }

    lay(time) {
        const frame = this.hover.frame(time);
        const laid = this.layout.sectors(this.model, this.countUp.counts, index => this.hover.shrink(index, frame));
        this.sectors = laid.sectors;
        this.total = laid.total;
    }

    slice(id) {
        for (let i = this.sectors.length - 1; i >= 0; i--) {
            const sector = this.sectors[i];
            if (this.model.items[sector.index].id === id) return new LoomPieChartSimulation.SliceRange(id, sector.start, sector.end);
        }
        return null;
    }

    click(point) {
        this.dismissed = this.pointer;
        return this.model.click(point, this.size, id => this.slice(id));
    }

    isMoving(time) {
        return this.countUp.isRunning || this.hover.isRunning(time) || this.fade.isRunning(time) || this.roll !== null;
    }

    fittedTotal(type) {
        const text = this.model.text, limit = this.layout.innerRadius * 2;
        const known = this.totalText;
        if (known !== null && known.text === text && known.limit === limit && known.generation === type.generation) return known.line;
        const ink = new Ink(0, 0, 0);
        const line = PieChartTotal.fitting(limit, (size, width) => {
            const face = Painter.pieFace(size);
            let digits = 0;
            for (let d = 0; d <= 9; d++) digits = Math.max(digits, Math.ceil(type.line(`${d}`, face, ink).size.width));
            return new PieChartTotal(text, size, width, digits, type.line('0', face, ink).size.height, (character, room) => {
                const block = type.line(character, face, ink, Math.max(0, room));
                return { glyph: block, width: Math.ceil(block.size.width) };
            });
        });
        this.totalText = { text, limit, generation: type.generation, line };
        return line;
    }

    show(text, line, still, time) {
        try {
            if ((this.roll !== null && this.roll.isRunning(time) === false) || still) this.roll = null;
            const label = this.label;
            if (label === null || label.text === text) return;
            const from = label.line;
            if (still || from == null || line == null) {
                this.roll = null;
                return;
            }
            const next = this.roll?.clone() ?? new LoomCounterRoll(from);
            next.change(line, false, time);
            this.roll = next;
        } finally {
            this.label = { text, line };
        }
    }
}

function eqStrings(a, b) { return a.length === b.length && a.every((x, i) => x === b[i]); }
function eqPoint(a, b) { return a == null || b == null ? a == null && b == null : a.equals(b); }

let shadeSteps = 4;

export class PieChartShade {
    static get steps() { return shadeSteps; }

    static shade(radius) {
        const place = radius / 100;
        return place < 0.65 ? Math.min(1, (0.65 - place) / 0.15) : Math.max(0, Math.min(1, (place - 0.85) / 0.15));
    }

    static bands(outer) {
        const parts = [];
        for (let i = 0; i <= shadeSteps; i++) parts.push(15 * i / shadeSteps);
        const edges = parts.map(p => 50 + p).concat(parts.map(p => 85 + p));
        const radii = edges.filter(e => e < outer).concat([outer]);
        const out = [];
        for (let i = radii.length - 1; i >= 0; i--) {
            const middle = i === 0 ? radii[i] : (radii[i - 1] + radii[i]) / 2;
            out.push({ radius: radii[i], shade: PieChartShade.shade(middle) });
        }
        return out;
    }

    static holds(sector, angle, distance, reach) {
        if (!(distance + reach <= sector.radius)) return false;
        const margin = reach / distance, start = sector.start + margin, end = sector.end - margin;
        if (!(sector.end - sector.start < 2 * Math.PI - 1e-6)) return true;
        if (!(start < end)) return false;
        for (let turn = -1; turn <= 2; turn++) {
            const place = angle + 2 * Math.PI * turn;
            if (place >= start && place <= end) return true;
        }
        return false;
    }
}

export function install() {
    Object.assign(Canvas.prototype, {
        sweep(x, y, radius, from, to) {
            const count = Math.max(1, Math.trunc(Math.ceil(Math.abs(to - from) / (Math.PI / 4)))), step = (to - from) / count, k = 4.0 / 3 * Math.tan(step / 4) * radius;
            for (let i = 0; i < count; i++) {
                const a = from + i * step, b = a + step;
                this.cubic(x + Math.cos(a) * radius - Math.sin(a) * k, y + Math.sin(a) * radius + Math.cos(a) * k,
                    x + Math.cos(b) * radius + Math.sin(b) * k, y + Math.sin(b) * radius - Math.cos(b) * k, x + Math.cos(b) * radius, y + Math.sin(b) * radius);
            }
        },
    });

    Painter.pieFace = size => new Face(Palette.rounded, size, Palette.weight('bold'));

    Object.assign(Painter.prototype, {
        pieChart(e, c, bounds) {
            if (!(bounds.width > 1 && bounds.height > 1)) return;
            const chart = PieChart.of(e);
            chart.update(e, this.palette, this.type.generation, bounds.size, this.hovered === e ? this.chartPointer : null, this.reducesMotion || this.isFixture, this.time);
            const layout = chart.layout, model = chart.model, moved = c.moved(layout.chartFrame.minX, layout.chartFrame.minY, 1);
            for (const sector of chart.sectors) this.slice(sector, model, layout, moved);
            const drifts = !this.reducesMotion && this.glass.keyWindow() && model.items.some(item => item.particle != null && this.images.art(item.particle) !== null);
            const drifted = this.reducesMotion ? 0 : chart.drift.time(this.time, drifts);
            if (drifts) this.again(1.0 / 60);
            for (const sector of chart.sectors) {
                const name = model.items[sector.index].particle;
                if (name != null) this.drift(name, sector, layout, moved, drifted);
                const text = layout.percentage(sector.count, chart.total);
                if (text == null) continue;
                const [size, center] = layout.label(sector.middle, sector.radius), block = this.type.line(text, Painter.pieFace(size), model.labelColor ?? new Ink(1, 1, 1));
                moved.text(block, center.x - block.size.width / 2, center.y - block.size.height / 2, block.size.width, Align.start);
            }
            this.sum(chart, e, c, bounds);
            const bubble = chart.bubble;
            if (bubble !== null) this.badge(bubble.badge, bubble.origin, e, c.moved(0, 0, chart.fade.value(this.time)));
            if (chart.isMoving(this.time)) this.again(1.0 / 60);
        },

        slice(sector, model, layout, c) {
            const x = layout.center.x, y = layout.center.y, start = sector.start, end = sector.end;
            const inner = layout.innerRadius, outer = sector.radius, ink = model.items[sector.index].color;
            const ring = (radius, ink) => {
                if (!(radius > inner)) return;
                H.loom_path_begin();
                c.move(x + Math.cos(start) * radius, y + Math.sin(start) * radius);
                c.sweep(x, y, radius, start, end);
                c.line(x + Math.cos(end) * inner, y + Math.sin(end) * inner);
                c.sweep(x, y, inner, end, start);
                H.loom_path_close();
                H.loom_path_fill(u32(ink.faded(c.alpha).packed), bool(false));
            };
            if (ink.a * c.alpha < 1) {
                ring(outer, ink);
            } else {
                for (const band of PieChartShade.bands(outer)) ring(band.radius, ink.mixed(ink.shaded(0.96), band.shade));
            }
            const stroke = model.stroke;
            if (stroke == null || !(model.strokeWidth > 0)) return;
            const half = model.strokeWidth / 2, width = f32(half * c.t.magnitude), packed = stroke.faded(c.alpha).packed;
            for (const [angle, side] of [[start, 1.0], [end, -1.0]]) {
                const dx = -Math.sin(angle) * side * half / 2, dy = Math.cos(angle) * side * half / 2;
                H.loom_path_begin();
                c.move(x + Math.cos(angle) * inner + dx, y + Math.sin(angle) * inner + dy);
                c.line(x + Math.cos(angle) * outer + dx, y + Math.sin(angle) * outer + dy);
                H.loom_path_stroke(u32(packed), width, u32(0), u32(0));
            }
            H.loom_path_begin();
            c.move(x + Math.cos(start) * (outer - half / 2), y + Math.sin(start) * (outer - half / 2));
            c.sweep(x, y, outer - half / 2, start, end);
            H.loom_path_stroke(u32(packed), width, u32(0), u32(1));
        },

        drift(name, sector, layout, c, now) {
            const art = this.images.art(name), base = this.images.size(name);
            if (art === null || base === null) return;
            const turn = 2 * Math.PI / PieChartParticles.instances;
            for (let copy = 0; copy < PieChartParticles.instances; copy++) {
                for (const track of PieChartParticles.tracks) {
                    const { life, distance } = track.at(now + PieChartParticles.lead - copy * PieChartParticles.delay);
                    const size = new CGSize(base.width * life.scale, base.height * life.scale), reach = Math.max(size.width, size.height) / 2;
                    const angle = copy * turn + Math.atan2(track.direction.y, track.direction.x);
                    if (!PieChartShade.holds(sector, angle, distance, reach)) continue;
                    const inner = c.clone();
                    inner.alpha *= life.alpha;
                    inner.t = Affine.translation(-layout.center.x, -layout.center.y).then(Affine.rotation(copy * turn))
                        .then(Affine.translation(layout.center.x, layout.center.y)).then(inner.t);
                    const place = track.point(distance), rect = new CGRect(place.x - size.width / 2, place.y - size.height / 2, size.width, size.height);
                    switch (art.$) {
                        case 'vector': inner.vector(art._0, rect, this.palette.ink$_$_(null, 'text'), null); break;
                        case 'bitmap': inner.image(art._0, rect, rect, new Radii(), this.time, null); break;
                    }
                }
            }
        },

        sum(chart, e, c, bounds) {
            const text = chart.model.text, ink = chart.model.textColor ?? this.palette.ink$_$_(null, 'text'), total = chart.fittedTotal(this.type);
            const origin = new CGPoint(rounded((bounds.width - total.size.width) / 2), rounded((bounds.height - total.size.height) / 2));
            const cells = total.cells, lastCell = cells.length > 0 ? cells[cells.length - 1] : null;
            const edges = cells.map(cell => cell.x).concat([lastCell === null ? 0 : lastCell.x + lastCell.advance]);
            chart.show(text, LoomCounterRoll.Line.init$segments$edges$width$origin(total.segments, edges, total.size.width, origin.x), this.reducesMotion, this.time);
            const roll = chart.roll;
            if (roll === null) {
                for (const cell of cells) c.text(cell.glyph, origin.x + cell.x, origin.y, cell.advance, Align.start, ink);
                return;
            }
            const face = Painter.pieFace(total.fontSize), content = new Typesetter.Content([new Span('0', face, 0, ink)], [], [], [], [], ink);
            const placed = new Typesetter.Placed(content, this.type.line('0', face, new Ink(0, 0, 0)), Align.start, total.size.width, origin);
            for (const glyph of roll.glyphs(this.time)) if (glyph.pose.opacity > 0) this.draw$_$of$_(glyph, placed, c);
        },

        badge(value, center, e, c) {
            if (!(c.alpha > 0)) return;
            const placed = this.type.badge(value);
            if (placed == null) return;
            const bubble = new PieChartBubble(PieChartBubble.label(placed.block.size.width, placed.block.size.height));
            const box = bubble.frame(center), radii = Radii.init$_(PieChartBubble.cornerRadius).clamped(bubble.size);
            const look = Backdrop.init$_$_(Value.record(new Map([['material', Value.string('window')], ['tint', Value.string(PieChartBubble.tint.string)]])), this.palette);
            if (!(look !== null && c.backdrop(look, box, radii) === true)) c.fill$_$_$_$gradient$border$borderInk$dash(box, radii, this.palette.ink$_$_(null, 'card').faded(0.95));
            this.draw$_$_$_(placed, e, c.moved(box.minX + bubble.textPosition.x, box.minY + bubble.textPosition.y, 1));
        },
    });
}
