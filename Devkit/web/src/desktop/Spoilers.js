import { U64 } from '../core/u64.js';
import { Area } from './Affine.js';
import { Specks } from './Specks.js';

const rangeEquals = (a, b) => a.location === b.location && a.length === b.length;

class Attachment {
    constructor(range, image, emoji) {
        this.range = range;
        this.image = image;
        this.emoji = emoji;
    }
    equals(o) { return rangeEquals(this.range, o.range) && this.image === o.image && this.emoji === o.emoji; }
}

const listEquals = (a, b, eq) => a.length === b.length && a.every((x, i) => eq(x, b[i]));

class Reveal {
    constructor(element, text, since) {
        this.element = element;
        this.text = text;
        this.since = since;
    }

    matches(next) {
        if (this.text.equals(next)) return true;
        if (this.text.string !== next.string) return false;
        const current = this.text.rich, replacement = next.rich;
        return listEquals(current.spoilers, replacement.spoilers, rangeEquals)
            && listEquals(Spoilers.concealedAttachments(current), Spoilers.concealedAttachments(replacement), (a, b) => a.equals(b));
    }
}

export class Spoilers {
    static duration = 0.2;

    constructor() {
        this.reveals = new Map();
        this.time = 0.0;
    }

    static concealedAttachments(rich) {
        const out = [];
        for (const run of rich.runs) {
            if (!(run.spoiler && (run.image !== null || run.emoji !== null))) continue;
            out.push(new Attachment(run.range, run.image, run.emoji));
        }
        return out;
    }

    reveal(e) {
        const text = e.textRuns;
        if (!text.hasSpoiler) return;
        this.reveals.set(e, new Reveal(e, text, this.time));
    }

    forget(e) {
        if (this.reveals.size > 0) this.reveals.delete(e);
    }

    shown(e, text, drawing) {
        const reveal = this.reveals.get(e);
        if (reveal === undefined || reveal.element !== e) return 0;
        if (text == null || !text.hasSpoiler || !reveal.matches(text)) {
            if (drawing) this.reveals.delete(e);
            return 0;
        }
        return Math.max(0, Math.min(1, (this.time - reveal.since) / Spoilers.duration));
    }
}

const GOLDEN = new U64(0x9E3779B9, 0x7F4A7C15);
const SEED2 = new U64(0xD1B54A32, 0xD192ED03);
const MIX1 = new U64(0xBF58476D, 0x1CE4E5B9);
const MIX2 = new U64(0x94D049BB, 0x133111EB);

class Random {
    constructor(seed, number) {
        this.state = U64.ofInt(seed).mul(GOLDEN).xor(U64.ofInt(number).mul(SEED2));
    }

    next() {
        this.state.add(GOLDEN);
        const z = this.state.clone();
        z.xor(z.clone().shr(30)).mul(MIX1);
        z.xor(z.clone().shr(27)).mul(MIX2);
        z.xor(z.clone().shr(31));
        return z.unit;
    }
}

const density = 0.35;
const most = 6000.0;
const speck = 10.0 / 9;
const reach = 10.0;

export class Dust {
    static Random = Random;
    static frame = 1.0 / 30;

    constructor(rects, canvas, window) {
        this.rects = rects.filter(r => canvas.place.bounds(r).intersects(window)).map(r => r.insetBy(2, 2)).filter(r => !r.isNull && r.width > 0 && r.height > 0);
        const area = this.rects.reduce((sum, r) => sum + r.width * r.height, 0);
        this.rate = Math.min(density, most / Math.max(1, area));
    }

    paint(c, ink, time) {
        this.rects.forEach((rect, index) => {
            const births = rect.width * rect.height * this.rate;
            const last = Math.floor(time * births), first = Math.floor((time - 1) * births) + 1;
            if (!(first <= last)) return;
            const place = Area.init$_(rect), line = Area.init$_(rect.insetBy(-2, -2));
            const specks = new Specks(c, ink, line);
            for (let number = first; number <= last; number++) {
                const random = new Random(index + 1, number);
                const age = time - number / births;
                const x = place.left + random.next() * place.width, y = place.top + random.next() * place.height;
                const angle = random.next() * 2 * Math.PI, travel = (random.next() * 2 - 1) * reach * age;
                const alpha = Math.min(1, random.next() + 0.5 + Dust.glow(age));
                if (!(alpha > 0)) continue;
                specks.add(x + Math.cos(angle) * travel - speck / 2, y + Math.sin(angle) * travel - speck / 2, speck, alpha);
            }
            specks.paint();
        });
    }

    static glow(age) {
        return age < 0.25 ? 0 : age < 0.5 ? (age - 0.25) * 4 : 1 - (age - 0.5) * 4;
    }
}
