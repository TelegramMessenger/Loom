import { characters } from '../core/swift.js';
import { Align, ColorRef } from '../core/Style.js';
import { LoomCodeDigitMotion } from '../core/CodeDigitMotion.js';
import { Affine } from './Affine.js';
import { Radii } from './Canvas.js';
import { Face, Palette } from './Theme.js';
import { Field, FieldLayout } from './Field.js';
import { Painter } from './Painter.js';

class Digit {
    constructor(text, pose) {
        this.text = text;
        this.pose = pose;
    }
}

class Leaving {
    constructor(text, opacity, start) {
        this.text = text;
        this.opacity = opacity;
        this.start = start;
    }

    pose(time) { return LoomCodeDigitMotion.leaving(time - this.start, this.opacity); }
}

class Cell {
    constructor() {
        this.text = null;
        this.start = -Infinity;
        this.leaving = [];
    }

    clone() {
        const c = new Cell();
        c.text = this.text;
        c.start = this.start;
        c.leaving = this.leaving.slice();
        return c;
    }

    pose(time) { return LoomCodeDigitMotion.entering(time - this.start); }

    show(next, time) {
        this.leaving = this.leaving.filter(l => CodeDigits.isMoving(l.start, time));
        if (this.text === next) return;
        if (this.text !== null) this.leaving.push(new Leaving(this.text, this.pose(time).opacity, time));
        this.text = next;
        this.start = time;
    }
}

export class CodeDigits {
    static Digit = Digit;

    constructor(e) {
        this.link = e.link;
        this.cells = [];
    }

    static isMoving(start, time) { return time - start < LoomCodeDigitMotion.ease.duration; }

    show(digits, e, count, time) {
        if (this.link !== e.link) {
            this.link = e.link;
            this.cells = [];
        }
        const isNew = this.cells.length === 0;
        const cells = this.cells.slice(0, count);
        while (cells.length < count) cells.push(new Cell());
        this.cells = cells;
        for (let i = 0; i < cells.length; i++) {
            const next = i < digits.length ? digits[i] : null;
            if (isNew) cells[i].text = next;
            else cells[i].show(next, time);
        }
    }

    digits(index, time) {
        const cell = this.cells[index];
        const out = cell.leaving.map(l => new Digit(l.text, l.pose(time)));
        if (cell.text !== null) out.push(new Digit(cell.text, cell.pose(time)));
        return out;
    }

    isMoving$at(time) {
        return this.cells.some(c => c.leaving.length > 0 || (c.text !== null && CodeDigits.isMoving(c.start, time)));
    }
}

const painterMembers = {
    code(e, canvas) {
        const palette = this.palette;
        const active = this.field?.element === e ? this.field : null, cells = new FieldLayout(e, this.type, active, this.texts).cells;
        const digits = this.look(e).digits ?? new CodeDigits(e);
        digits.show(characters(active?.edit.text ?? this.texts.text(e)), e, cells.length, this.time);
        if (digits.isMoving$at(this.time)) this.again(1.0 / 60);
        const face = new Face(Palette.monospaced, 24, Palette.weight('medium'));
        const ink = palette.ink$_$_(ColorRef.token(e.style.disabled ? 'secondary' : 'text'), 'text');
        cells.forEach((cell, index) => {
            const c = this.shaken(e, index, canvas);
            const current = !e.style.disabled && active !== null && index === Math.min(active.edit.caret, Field.limit(e) - 1);
            c.fill$_$_$_$gradient$border$borderInk$dash(cell, Radii.init$_(10), palette.ink$_$_(ColorRef.token('surface'), 'surface'), null, current ? 1 : 0,
                palette.ink$_$_(ColorRef.token('accent'), 'accent'));
            for (const digit of digits.digits(index, this.time)) {
                if (!(digit.pose.opacity > 0)) continue;
                const block = this.type.line(digit.text, face, ink), pose = digit.pose;
                const moved = c.clone();
                moved.alpha *= pose.opacity;
                moved.t = Affine.translation(-cell.midX, -cell.midY).then(Affine.scale(pose.scale, pose.scale))
                    .then(Affine.translation(cell.midX, cell.midY + pose.rise)).then(moved.t);
                moved.text(block, cell.minX, cell.midY - block.size.height / 2, cell.width, Align.center);
            }
        });
    },
};

export function install() {
    Object.assign(Painter.prototype, painterMembers);
}
