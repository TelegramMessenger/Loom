import { CGPoint, CGRect, CGSize } from '../core/geometry.js';
import { rounded } from '../core/swift.js';
import { NodeKind } from '../core/Document.js';
import { Align, ColorRef } from '../core/Style.js';
import { LoomSearchFieldIcon } from '../core/SearchFieldIcon.js';
import { Affine } from './Affine.js';
import { Radii } from './Canvas.js';
import { Face, Ink, Palette } from './Theme.js';
import { Typesetter } from './Typesetter.js';
import { Painter } from './Painter.js';
import { Access } from './Access.js';

class Token {
    constructor(id, part, title, label, frame, text, clear) {
        this.id = id;
        this.part = part;
        this.title = title;
        this.label = label;
        this.frame = frame;
        this.text = text;
        this.clear = clear;
    }
}

class Hit {
    constructor(token, clears) {
        this.token = token;
        this.clears = clears;
    }
}

const Step = {
    select: (_0) => ({ $: 'select', _0 }),
    remove: (_0, next) => ({ $: 'remove', _0, next }),
};

const UInt32Max = 0xffffffff;

function oneLine(text) {
    return text.split(/\r\n|[\n\r\u000b\u000c\u0085\u2028\u2029]/).filter(s => s.length !== 0).join(' ');
}

export class TokenList {
    static Token = Token;
    static Hit = Hit;
    static Step = Step;

    static tallest = 108;
    static row = 22;
    static get gap() { return new CGSize(5, 4); }
    static chrome = 34;
    static titleInset = 9;
    static clearInset = 8;
    static clearSide = 13;

    constructor(e, type, width, old) {
        this.query = '';
        this.typed = null;
        this.removed = new Set();
        this.source = e.style.steps;
        this.width = width;
        const mirrored = e.rightToLeft;
        this.mirrored = mirrored;
        const gap = TokenList.gap, row = TokenList.row;
        const items = TokenList.read(this.source), face = new Face(Palette.system, 14, Palette.weight('regular'));
        const room = Math.max(0, width - gap.width * 2 - TokenList.chrome);
        const labels = items.map(item => {
            const whole = type.line(item.title, face, new Ink(0, 0, 0));
            return whole.size.width <= room ? whole : type.line(item.title, face, new Ink(0, 0, 0), room);
        });
        const known = new Map();
        for (const token of (old?.tokens ?? []).slice().reverse()) {
            const group = known.get(token.id);
            if (group === undefined) known.set(token.id, [token]);
            else group.push(token);
        }
        let last = old?.lastPart ?? 0;
        const parts = items.map(item => {
            const part = known.get(item.id)?.pop()?.part;
            if (part !== undefined) return part;
            last = last === UInt32Max ? 1 : last + 1;
            return last;
        });
        this.lastPart = last;
        const placed = rect => mirrored ? new CGRect(width - rect.maxX, rect.minY, rect.width, rect.height) : rect;
        const widths = labels.map(l => l.size.width + TokenList.chrome), places = TokenList.place(widths, width);
        this.tokens = items.map((item, i) => {
            const at = places.origins[i], text = labels[i].size;
            return new Token(item.id, parts[i], item.title, labels[i], placed(new CGRect(at.x, at.y, widths[i], row)),
                placed(new CGRect(at.x + TokenList.titleInset, at.y + rounded((row - text.height) / 2), text.width, text.height)).origin,
                placed(new CGRect(at.x + widths[i] - TokenList.clearInset - TokenList.clearSide, at.y + (row - TokenList.clearSide) / 2, TokenList.clearSide, TokenList.clearSide)));
        });
        const end = places.end;
        this.input = placed(new CGRect(end.x + gap.width, end.y, Math.max(0, width - end.x - gap.width * 2), row));
        this.height = Math.max(30, end.y + row + gap.height);
    }

    static read(value) {
        return (value.asList ?? []).map((item, index) => {
            const fields = item.fields;
            const title = fields !== null ? (fields.get('title')?.text ?? fields.get('name')?.text ?? '') : item.text;
            return { id: fields?.get('id')?.asInt ?? index, title: oneLine(title) };
        });
    }

    static place(widths, width) {
        const gap = TokenList.gap, row = TokenList.row;
        const origins = [];
        let at = new CGPoint(gap.width, gap.height);
        widths.forEach((own, index) => {
            origins.push(at.clone());
            at.x += own + gap.width;
            const next = index + 1 < widths.length ? widths[index + 1] : Math.min(80, width / 3);
            if (width - (at.x + next + gap.width) < gap.width) at = new CGPoint(gap.width, at.y + row + gap.height);
        });
        return { origins, end: at };
    }

    static hint(e) { return e.kind === NodeKind.tokenField && (e.style.steps.asList?.length ?? 0) !== 0 ? '' : e.style.placeholder; }

    static face(e, palette) {
        return e.kind === NodeKind.tokenField ? new Face(Palette.system, 13, Palette.weight('regular')) : palette.face(e.effectiveFont);
    }

    suits(e, width) { return width === this.width && e.rightToLeft === this.mirrored && e.style.steps.equals(this.source); }

    adds(old) {
        const before = new Set(old.tokens.map(t => t.id));
        return !this.tokens.every(t => before.has(t.id));
    }

    overflow(e) { return Math.max(0, this.height + e.style.padding.vertical - e.frame.height); }

    origin(e) {
        const padding = e.style.padding;
        return new CGPoint(padding.leading, padding.top - Math.min(Math.max(0, e.scrollOffset.y), this.overflow(e)));
    }

    area(e) {
        const origin = this.origin(e);
        return this.input.offsetBy(origin.x, origin.y);
    }

    hit(p, e) {
        const origin = this.origin(e), at = new CGPoint(p.x - origin.x, p.y - origin.y);
        for (let i = this.tokens.length - 1; i >= 0; i--) {
            const token = this.tokens[i];
            if (token.frame.contains(at) && !this.removed.has(token.part)) return new Hit(token, token.clear.contains(at));
        }
        return null;
    }

    reveal(part, e) {
        const over = this.overflow(e), offset = Math.min(Math.max(0, e.scrollOffset.y), over);
        if (!(over > 0)) return;
        const gap = TokenList.gap;
        const frame = this.tokens.find(t => t.part === part)?.frame ?? this.input, top = e.style.padding.top + frame.minY - gap.height;
        e.scrollOffset = new CGPoint(e.scrollOffset.x, Math.min(over, Math.max(0, Math.min(top, Math.max(offset, top + TokenList.row + gap.height * 2 - e.frame.height)))));
    }

    step(key, selected, typed) {
        const tokens = this.removed.size === 0 ? this.tokens : this.tokens.filter(t => !this.removed.has(t.part));
        const found = selected === null ? -1 : tokens.findIndex(t => t.part === selected);
        const index = found < 0 ? null : found;
        switch (key) {
            case this.mirrored ? 'right' : 'left': {
                if (!(index !== null || !this.mirrored || !typed)) return null;
                const last = tokens.length > 0 ? tokens[tokens.length - 1] : null;
                if (last === null) return null;
                return Step.select(index !== null ? tokens[Math.max(0, index - 1)].part : last.part);
            }
            case this.mirrored ? 'left' : 'right':
                return index === null ? null : Step.select(index + 1 < tokens.length ? tokens[index + 1].part : null);
            case 'backspace': {
                if (index === null) return tokens.length > 0 ? Step.select(tokens[tokens.length - 1].part) : null;
                return Step.remove(tokens[index], index + 1 < tokens.length ? tokens[index + 1].part : null);
            }
            default: return null;
        }
    }
}

export function install() {
    Object.assign(Typesetter.prototype, {
        tokens$_$width(e, width) {
            const layout = e.textLayout;
            const old = layout instanceof TokenList ? layout : null, text = e.style.text;
            if (old !== null && old.suits(e, width)) {
                old.query = text;
                return old;
            }
            const made = new TokenList(e, this, width, old);
            made.query = text;
            e.textLayout = made;
            if (old !== null && made.adds(old)) this.grown.push({ field: e, untouched: (old.typed ?? old.query) === text, end: old.overflow(e) });
            return made;
        },

        tokens$_(e) { return this.tokens$_$width(e, Math.max(0, e.frame.width - e.style.padding.horizontal)); },
    });

    Object.assign(Painter.prototype, {
        tokens(e, c, bounds, input) {
            const list = this.type.tokens$_(e), s = e.style;
            list.typed = null;
            list.removed = new Set();
            e.contentSize = new CGSize(bounds.width, list.height + s.padding.vertical);
            if (e.scrollOffset.y > e.maxScrollOffset) e.scrollOffset = new CGPoint(e.scrollOffset.x, e.maxScrollOffset);
            if (!s.stripWheel) c.fill$_$_$_$gradient$border$borderInk$dash(bounds, Radii.init$_(10).clamped(bounds.size), this.palette.ink$_$_(ColorRef.token('surface'), 'surface'));
            const origin = list.origin(e), visible = new CGRect(-origin.x, -origin.y, bounds.width, bounds.height);
            const failed = new Set((s.markers.asList ?? []).map(v => v.asInt).filter(v => v !== null));
            const selected = this.field?.element === e ? this.field.token ?? null : null;
            const accent = this.palette.ink$_$_(ColorRef.token('accent'), 'accent'), red = this.palette.ink$_$_(ColorRef.token('red'), 'red');
            const text = this.palette.ink$_$_(ColorRef.token('accentText'), 'accentText');
            const chosen = this.palette.colors.get('accentSelect') ?? accent.shaded(0.85), chosenRed = new Ink(red.r + 0.1, red.g + 0.1, red.b + 0.1, red.a);
            c.clipping(bounds, new Radii(), clipped => {
                const inner = clipped.clone();
                inner.t = Affine.translation(origin.x, origin.y).then(clipped.t);
                for (const token of list.tokens) {
                    if (!token.frame.intersects(visible)) continue;
                    const isFailed = failed.has(token.id), isSelected = token.part === selected;
                    inner.fill$_$_$_$gradient$border$borderInk$dash(token.frame, Radii.init$_(token.frame.height / 2), isSelected ? isFailed ? chosenRed : chosen : isFailed ? red : accent);
                    inner.text(token.label, token.text.x, token.text.y, token.label.size.width, Align.start, text);
                    this.icon(LoomSearchFieldIcon.clear, inner, token.clear, text.faded(0.7));
                }
                input(clipped);
            });
        },
    });

    Object.assign(Access.prototype, {
        tokens(e) {
            const selected = this.field?.element === e ? this.field.token ?? null : null;
            const allowed = e.style.disabled ? Access.Allowed.reveal : (Access.Allowed.press | Access.Allowed.reveal);
            return this.type.tokens$_(e).tokens.map(token =>
                new Access.Node(e, this.screen, token.part, Access.Role.button, this.shown(token.frame, e), token.title, '', '', !e.style.disabled, false, null,
                    token.part === selected, null, allowed));
        },

        shown(rect, e) {
            const origin = this.type.tokens$_(e).origin(e);
            const shown = rect.offsetBy(origin.x, origin.y).intersection(new CGRect(0, 0, e.frame.size.width, e.frame.size.height));
            return shown.isEmpty ? new CGRect(0, 0, 0, 0) : this.place(e).bounds(shown);
        },
    });
}
