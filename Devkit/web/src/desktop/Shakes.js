import { NodeKind } from '../core/Document.js';
import { LoomShakeMotion } from '../core/ShakeMotion.js';
import { Painter } from './Painter.js';
import { Screen } from './Screen.js';
import { H } from './host.js';

class Shake {
    constructor(link, cell, start) {
        this.link = link;
        this.cell = cell;
        this.start = start;
    }
}

export class Shakes {
    constructor() { this.shakes = []; }

    clone() {
        const copy = new Shakes();
        copy.shakes = this.shakes.slice();
        return copy;
    }

    get isEmpty() { return this.shakes.length === 0; }

    begin(e, cell = null, time) {
        this.shakes = this.shakes.filter(s => !(s.link.element === e && s.cell === cell));
        this.shakes.push(new Shake(e.link, cell, time));
    }

    removeSettled(time) {
        if (this.shakes.length === 0) return;
        this.shakes = this.shakes.filter(s => !(s.link.element == null || time - s.start >= LoomShakeMotion.duration));
    }

    offset(e, cell = null, time) {
        const shake = this.shakes.find(s => s.link.element === e && s.cell === cell);
        if (shake === undefined) return null;
        return LoomShakeMotion.offset(Math.max(0, time - shake.start));
    }
}

const painterMembers = {
    shaken(e, cell = null, canvas) {
        if (this.shakes.isEmpty) return canvas;
        const offset = this.shakes.offset(e, cell, this.time);
        if (offset === null) return canvas;
        const c = canvas.clone();
        c.t = c.t.moved(offset, 0);
        this.again(1.0 / 60);
        return c;
    },
};

const screenMembers = {
    wantShake(id, silent) {
        this.wantedShakes.set(id, silent);
        H.loom_host_redraw();
    },

    shake(id, silent) {
        const found = this.input(id) ?? this.element(id);
        if (found != null && found.kind === NodeKind.codeField && silent) return this.shakeEmptyCell(found);
        if (found != null && found.kind !== NodeKind.keyEntry) this.painter.shakes.begin(found, null, this.clock.now);
        if (!silent) Screen.beep();
    },
};

export function install() {
    Object.assign(Painter.prototype, painterMembers);
    Object.assign(Screen.prototype, screenMembers);
}
