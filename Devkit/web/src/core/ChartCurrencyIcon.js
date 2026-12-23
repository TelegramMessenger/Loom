import { CGPoint } from './geometry.js';
import { ChartTint } from './ChartColors.js';

export class ChartCurrencyIconStep {
    static move(p) { return { $: 'move', _0: p }; }
    static line(p) { return { $: 'line', _0: p }; }
    static curve(p, control) { return { $: 'curve', _0: p, control }; }
    static close = Object.freeze({ $: 'close' });
    static equals(a, b) {
        if (a.$ !== b.$) return false;
        switch (a.$) {
            case 'move': case 'line': return a._0.equals(b._0);
            case 'curve': return a._0.equals(b._0) && a.control.equals(b.control);
            default: return true;
        }
    }
}

export class ChartCurrencyIconPaint {
    static stroke(width) { return { $: 'stroke', width }; }
    static fill(tint) { return { $: 'fill', _0: tint }; }
    static equals(a, b) {
        if (a.$ !== b.$) return false;
        return a.$ === 'stroke' ? a.width === b.width : a._0.equals(b._0);
    }
}

const Step = ChartCurrencyIconStep;

export class ChartCurrencyIcon {
    static Step = ChartCurrencyIconStep;
    static Paint = ChartCurrencyIconPaint;

    constructor(outlines, paint) {
        this.outlines = outlines;
        this.paint = paint;
    }

    clone() { return this; }
    equals(o) {
        if (!(o instanceof ChartCurrencyIcon) || !ChartCurrencyIconPaint.equals(this.paint, o.paint)) return false;
        if (this.outlines.length !== o.outlines.length) return false;
        for (let i = 0; i < this.outlines.length; i++) {
            const a = this.outlines[i], b = o.outlines[i];
            if (a.length !== b.length) return false;
            for (let j = 0; j < a.length; j++) if (!Step.equals(a[j], b[j])) return false;
        }
        return true;
    }

    static init$currency(currency) {
        switch (currency) {
            case 'TON':
                return new ChartCurrencyIcon([
                    [
                        Step.move(new CGPoint(1, 0.8)),
                        Step.line(new CGPoint(7, 0.8)),
                        Step.curve(new CGPoint(7.6, 1.8), new CGPoint(7.8, 0.8)),
                        Step.line(new CGPoint(4.3, 7.4)),
                        Step.curve(new CGPoint(3.7, 7.4), new CGPoint(4, 7.9)),
                        Step.line(new CGPoint(0.4, 1.8)),
                        Step.curve(new CGPoint(1, 0.8), new CGPoint(0.2, 0.8)),
                        Step.close,
                    ],
                    [Step.move(new CGPoint(4, 1)), Step.line(new CGPoint(4, 7.3))],
                ], ChartCurrencyIconPaint.stroke(1.1));
            case 'XTR': {
                const corners = [];
                for (let index = 0; index < 10; index++) {
                    const radius = index % 2 === 0 ? 4 : 1.75;
                    const angle = -Math.PI * 0.5 + index * Math.PI / 5;
                    corners.push(new CGPoint(4.2 + Math.cos(angle) * radius, 4.2 + Math.sin(angle) * radius));
                }
                return new ChartCurrencyIcon([[Step.move(corners[0]), ...corners.slice(1).map(Step.line), Step.close]],
                    ChartCurrencyIconPaint.fill(new ChartTint(0xFFAA00)));
            }
            default:
                return null;
        }
    }
}
