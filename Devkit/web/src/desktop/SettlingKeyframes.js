import { LoomKeyframeSettle } from '../core/KeyframeSettle.js';
import { blended } from './Animations.js';

export class SettlingKeyframes {
    constructor(settle, opacity, turn, since) {
        this.settle = settle;
        this.opacity = opacity;
        this.turn = turn;
        this.since = since;
    }

    static init$leaving$shown$at(frames, shown, time) {
        const settle = LoomKeyframeSettle.init$leaving$maximumDuration(frames);
        if (settle === null) return null;
        return new SettlingKeyframes(settle, shown.opacity, shown.turn.clone(), time);
    }

    apply(look, time) {
        const share = this.settle.share(time - this.since);
        if (share == null) return false;
        const turn = this.turn;
        look.turn = look.turn.clone();
        for (const track of this.settle.tracks) {
            switch (track) {
                case 'opacity': look.opacity = blended(this.opacity, look.opacity, share); break;
                case 'x': look.turn.x = blended(turn.x, look.turn.x, share); break;
                case 'y': look.turn.y = blended(turn.y, look.turn.y, share); break;
                case 'rotation': look.turn.angle = LoomKeyframeSettle.degrees(turn.angle, look.turn.angle, share); break;
                default: break;
            }
        }
        if (this.settle.moves('scale') || this.settle.moves('scaleX')) look.turn.sx = blended(turn.sx, look.turn.sx, share);
        if (this.settle.moves('scale') || this.settle.moves('scaleY')) look.turn.sy = blended(turn.sy, look.turn.sy, share);
        return true;
    }
}
