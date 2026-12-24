import { CGPoint, CGRect } from '../core/geometry.js';
import { K, Value } from '../core/Value.js';
import { ColorRef } from '../core/Style.js';
import { LoomShimmerSweep } from '../core/ShimmerSweep.js';
import { Painter } from './Painter.js';
import { Radii } from './Canvas.js';

export class Shimmer {
    constructor(base, shine, fill, sweep, cutout, outside) {
        this.base = base;
        this.shine = shine;
        this.fill = fill;
        this.sweep = sweep;
        this.cutout = cutout;
        this.outside = outside;
    }

    static init$_$_$_(value, palette, size) {
        if (value.k !== K.record) return null;
        const g = value.v;
        const colors = g.get('colors');
        if (g.get('type')?.text !== 'shimmer' || colors == null || colors.k !== K.list || !(colors.v.length >= 2)) return null;
        const inks = colors.v.map(v => palette.ink$_$_(ColorRef.init$_(v), 'clear'));
        const outsideValue = g.get('outside');
        const cutout = outsideValue != null ? outsideValue !== Value.null : false;
        return new Shimmer(
            inks[0],
            inks[1],
            inks.length > 2 ? inks[2] : inks[0],
            LoomShimmerSweep.init$_$size(g, size),
            cutout,
            cutout ? palette.ink$_(ColorRef.init$_(outsideValue ?? Value.null)) : null,
        );
    }

    nextFrame(time) {
        const moment = this.sweep.motion.moment(time);
        switch (moment.$) {
            case 'moving': return 1.0 / 60;
            case 'resting': return moment._0;
        }
        return null;
    }

    band(time) {
        const moment = this.sweep.motion.moment(time);
        if (moment.$ !== 'moving') return null;
        const way = moment._0;
        return this.sweep.frame.offsetBy(this.sweep.vertical ? 0 : way, this.sweep.vertical ? way : 0);
    }

    paint(c, bounds, radii, time) {
        const shape = this.cutout ? new Radii() : radii;
        c.fill$_$_$_$gradient$border$borderInk$dash(bounds, shape, this.base);
        const band = time == null ? null : this.band(time);
        if (band !== null && band.maxX > bounds.minX && band.minX < bounds.maxX && band.maxY > bounds.minY && band.minY < bounds.maxY) {
            const lit = this.sweep.vertical ? new CGRect(band.minX, bounds.minY, band.width, bounds.height)
                : new CGRect(bounds.minX, band.minY, bounds.width, band.height);
            if (lit.contains(bounds)) {
                this.light(c, bounds, shape, band);
            } else {
                c.clipping(lit.intersection(bounds), new Radii(), clipped => this.light(clipped, bounds, shape, band));
            }
        }
        if (this.outside !== null && !radii.isZero) c.surround(bounds, radii, this.outside);
    }

    light(c, bounds, radii, band) {
        const to = this.sweep.vertical ? new CGPoint(band.minX, band.maxY) : new CGPoint(band.maxX, band.minY);
        const draw = stops => {
            c.fill$_$_$_$gradient$border$borderInk$dash(bounds, radii, null, Painter.linear(new CGPoint(band.minX, band.minY), to, stops, bounds.size));
        };
        const fill = this.fill, base = this.base, shine = this.shine;
        if (fill.a > 0 && (!fill.equals(base) || base.a < 1)) {
            draw([{ at: 0, ink: fill.opaque(0) }, { at: 0, ink: fill }, { at: 1, ink: fill }, { at: 1, ink: fill.opaque(0) }]);
        }
        draw([{ at: 0, ink: shine.opaque(0) }, { at: 0.5, ink: shine }, { at: 1, ink: shine.opaque(0) }]);
    }
}
