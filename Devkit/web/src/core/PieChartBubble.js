import { CGPoint, CGSize, CGRect } from './geometry.js';
import { rounded } from './swift.js';
import { ColorRef } from './Style.js';
import { LoomTextBaseline } from './TextBaseline.js';

const padding = new CGSize(16, 10);
const bleed = new CGSize(10, 5);
let tint = null;

export class PieChartBubble {
    static cornerRadius = 10;
    static get tint() { return tint ??= ColorRef.alpha(ColorRef.token('card'), 0.8); }

    constructor(label) {
        this.size = new CGSize(label.width + padding.width, label.height + padding.height);
        this.textPosition = new CGPoint(rounded((this.size.width - label.width) / 2), rounded((this.size.height - label.height) / 2));
    }

    clone() { return Object.assign(Object.create(PieChartBubble.prototype), { size: this.size.clone(), textPosition: this.textPosition.clone() }); }
    equals(o) { return o instanceof PieChartBubble && this.size.equals(o.size) && this.textPosition.equals(o.textPosition); }

    get materialSize() { return new CGSize(this.size.width + bleed.width * 2, this.size.height + bleed.height * 2); }
    get materialOrigin() { return new CGPoint(-bleed.width, -bleed.height); }

    static label(width, lineHeight) {
        return new CGSize(Math.ceil(width), lineHeight + LoomTextBaseline.spacing(lineHeight));
    }

    frame(center) {
        return new CGRect(center.x - this.size.width / 2, center.y - this.size.height / 2, this.size.width, this.size.height);
    }
}
