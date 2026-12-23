import { LoomCheckboxMotionPlan } from '../core/CheckboxMotion.js';
import { Affine } from './Affine.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { PressScales } from './PressScales.js';
import { ShownContent } from './ShownContent.js';

export class Checkmark {
    constructor(e) {
        this.link = e.link;
        this.turn = -1;
        this.isOn = false;
        this.from = { opacity: 0.0, scale: 0.0 };
        this.start = -Infinity;
    }

    update(e, turn, time) {
        const selected = e.style.value !== 0, follows = turn === this.turn + 1 && this.link === e.link;
        this.link = e.link;
        this.turn = turn;
        if (!follows) {
            this.isOn = selected;
            this.start = -Infinity;
        } else if (this.isOn !== selected) {
            this.from = this.pose(time);
            this.isOn = selected;
            this.start = time;
        }
    }

    isMoving(time) { return LoomCheckboxMotionPlan.isMoving(this.isOn, time - this.start); }

    pose(time) { return LoomCheckboxMotionPlan.pose(this.from, this.isOn, time - this.start, PressScales.spring); }
}

const painterMembers = {
    checkmark(e, look, c, rect, turn) {
        const mark = look.checkmark ?? new Checkmark(e);
        look.checkmark = mark;
        mark.update(e, turn, this.time);
        if (mark.isMoving(this.time)) this.again(1.0 / 60);
        const pose = mark.pose(this.time), x = rect.midX, y = rect.midY;
        if (!(pose.opacity > 0)) return;
        const inner = c.clone();
        inner.alpha *= pose.opacity;
        inner.t = Affine.translation(-x, -y).then(Affine.scale(pose.scale, pose.scale)).then(Affine.translation(x, y)).then(inner.t);
        const [canvas, place, radii] = this.symbolPlace(e, e.style.checkmark, inner, rect, new Radii());
        this.image(e, new ShownContent.Face(e.style.checkmark, this.palette.ink$_(e.style.tint)), canvas, place, radii);
    },
};

export function install() {
    Object.assign(Painter.prototype, painterMembers);
}
