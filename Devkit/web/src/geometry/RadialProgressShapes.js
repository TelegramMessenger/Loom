import { LoomPoint, LoomSize } from './LoomGeometry.js';
import { RadialProgressGlyphGeometry } from './RadialProgressGeometry.js';
import { CGRect } from '../core/geometry.js';
import { rounded } from '../core/swift.js';

export class RadialProgressCheckmark {
    constructor(diameter) {
        const small = diameter < 36;
        const start = new LoomPoint(diameter / 2 - (small ? 7 : 10), diameter / 2 + 1);
        const down = small ? new LoomPoint(4.5, 4.5) : new LoomPoint(7, 7);
        const up = small ? new LoomPoint(10, -11) : new LoomPoint(15, -16);
        const reach = (1 - 0.33) * 1.5;
        this.start = start;
        this.corner = new LoomPoint(start.x + down.x, start.y + down.y);
        this.tip = new LoomPoint(start.x + down.x + up.x * reach, start.y + down.y + up.y * reach);
        this.lineWidth = Math.abs(diameter - 32) < 0.1 ? 2 : 2.5;
    }
}

class Step {
    static line(to) { return Object.freeze({ $: 'line', to }); }
    static curve(to, control1, control2) { return Object.freeze({ $: 'curve', to, control1, control2 }); }
}

let steps = null;

export class RadialProgressPlayShape {
    static Step = Step;
    static get size() { return new LoomSize(15, 18); }
    static get start() { return new LoomPoint(1.71891969, 0.209353049); }
    static get steps() {
        return steps ??= Object.freeze([
            Step.curve(new LoomPoint(0, 1.18800046), new LoomPoint(0.769586558, -0.350676705), new LoomPoint(0, 0.0908839327)),
            Step.line(new LoomPoint(0, 16.8564753)),
            Step.curve(new LoomPoint(1.67393713, 17.7519379), new LoomPoint(0, 17.9569971), new LoomPoint(0.750549162, 18.357187)),
            Step.line(new LoomPoint(14.1073836, 9.60224049)),
            Step.curve(new LoomPoint(14.062401, 7.49100858), new LoomPoint(15.0318735, 8.99626906), new LoomPoint(15.0094718, 8.04970371)),
            Step.line(RadialProgressPlayShape.start),
        ]);
    }

    static origin(diameter) {
        const size = RadialProgressPlayShape.size;
        return new LoomPoint((diameter - size.width) / 2 + 1.5, (diameter - size.height) / 2);
    }

    static scale(diameter) { return diameter < 40 ? diameter / 50 : 1; }
}

export function install() {
    RadialProgressGlyphGeometry.iconFrame = function (diameter, size, offset) {
        return new CGRect(rounded((diameter - size.width) / 2) + offset.x, rounded((diameter - size.height) / 2) + offset.y, size.width, size.height);
    };
}
