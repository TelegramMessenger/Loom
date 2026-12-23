import { NodeKind } from '../core/Document.js';
import { LoomChildSwap } from '../core/ContainerSwap.js';

class Old {
    constructor(element, origin, isGone) {
        this.element = element;
        this.origin = origin;
        this.isGone = isGone;
    }
}

export class SwappedChildren {
    static Old = Old;

    constructor(e) {
        this.link = e.link;
        this.turn = 0;
        this.shown = [];
        this.old = [];
        this.entered = [];
        this.swap = null;
    }

    follow(e, turn, time) {
        if (!(turn !== this.turn || this.link !== e.link)) return;
        const follows = turn === this.turn + 1 && this.link === e.link;
        this.turn = turn;
        if (this.link !== e.link) this.link = e.link;
        if (!follows || this.swap?.isRunning(time) === false) {
            this.swap = null;
            this.old = [];
            this.entered = [];
        }
        const children = [];
        SwappedChildren.gather(e, children);
        if (follows) {
            const present = new Set(children);
            const before = this.shown.map(s => new Old(s.element, s.origin, !present.has(s.element)));
            if (before.some(o => o.isGone)) {
                const known = new Set(this.shown.map(s => s.element));
                this.swap = LoomChildSwap.init$_$animation$rightToLeft$interruptsFlip$at(e.style.contentTransition, e.style.animation, e.rightToLeft, this.swap?.flips === true, time);
                this.old = this.swap === null ? [] : before.filter(o => SwappedChildren.isStill(o.element));
                this.entered = children.filter(c => !known.has(c));
            }
        }
        this.shown = children.map(c => ({ element: c, origin: c.frame.origin }));
    }

    static gather(e, children) {
        for (const child of e.children) {
            if (child.isLazy) continue;
            if (child.kind.isTransparent) SwappedChildren.gather(child, children);
            else children.push(child);
        }
    }

    static isStill(e) {
        switch (e.kind) {
            case NodeKind.media: case NodeKind.scene3D: case NodeKind.particles: case NodeKind.voiceBlob: case NodeKind.textField: case NodeKind.glassWave: case NodeKind.fireTimer:
                return false;
            default:
                return !e.kind.isFieldInput && e.style.backdrop.isNull && e.style.glassGroup < 0 && e.children.every(c => SwappedChildren.isStill(c));
        }
    }
}
