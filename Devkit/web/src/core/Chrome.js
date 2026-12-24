import { Value } from './Value.js';
import { LoomRecord } from './Record.js';
import { eq } from './swift.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

const KindProto = {
    get isText() { return this.$ === 'text'; },
    equals(o) { return o != null && o.$ === this.$ && o._0 === this._0; },
};

export const LoomBarButtonSpecKind = Object.freeze({
    image(name) { return Object.assign(Object.create(KindProto), { $: 'image', _0: name }); },
    text(title) { return Object.assign(Object.create(KindProto), { $: 'text', _0: title }); },
});

export class LoomBarButtonSpec {
    static get Kind() { return LoomBarButtonSpecKind; }

    constructor(id, kind, label = null, hidden = false, enabled = true, menu = false) {
        this.id = id;
        this.kind = kind;
        this.label = label;
        this.hidden = hidden;
        this.enabled = enabled;
        this.menu = menu;
    }

    clone() { return this; }

    equals(o) {
        return o instanceof LoomBarButtonSpec && this.id === o.id && eq(this.kind, o.kind) && this.label === o.label &&
            this.hidden === o.hidden && this.enabled === o.enabled && this.menu === o.menu;
    }

    static parse(value) {
        const items = value?.asList ?? null;
        if (items === null) return [];
        const specs = [];
        const seen = new Set();
        items.forEach((item, index) => {
            const record = item.asRecord;
            if (record === null) return;
            let kind;
            const title = record.get('title')?.asString ?? null;
            if (title !== null) {
                kind = LoomBarButtonSpecKind.text(title);
            } else {
                const image = record.get('image')?.asString ?? null;
                if (image !== null) {
                    kind = LoomBarButtonSpecKind.image(image);
                } else {
                    return;
                }
            }
            const id = record.get('id')?.asString ?? String(index);
            if (seen.has(id)) return;
            seen.add(id);
            specs.push(new LoomBarButtonSpec(
                id,
                kind,
                record.get('label')?.asString ?? null,
                record.get('hidden')?.isTruthy ?? false,
                record.get('enabled')?.isTruthy ?? true,
                record.get('menu')?.isTruthy ?? false,
            ));
        });
        return specs;
    }

    static sameButtons(a, b) {
        if (a.length !== b.length) return false;
        for (let i = 0; i < a.length; i++) {
            if (!(a[i].id === b[i].id && a[i].kind.isText === b[i].kind.isText && a[i].menu === b[i].menu)) return false;
        }
        return true;
    }
}

export class LoomSectionsSpec {
    constructor(titles, selected = 0, label = null, ids = null) {
        this.titles = titles;
        this.selected = titles.length === 0 ? 0 : smax(0, smin(selected, titles.length - 1));
        this.label = label;
        this.ids = ids !== null && ids.length === titles.length ? ids : null;
    }

    clone() { return this; }

    equals(o) {
        return o instanceof LoomSectionsSpec && eq(this.titles, o.titles) && this.selected === o.selected && this.label === o.label &&
            eq(this.ids, o.ids);
    }

    static parse(value) {
        const record = value?.asRecord ?? null;
        if (record === null) return null;
        const items = record.get('titles')?.asList ?? null;
        if (items === null) return null;
        const titles = [];
        for (const item of items) {
            const s = item.asString;
            if (s !== null) titles.push(s);
        }
        if (titles.length === 0) return null;
        const ids = record.get('ids')?.asList ?? null;
        return new LoomSectionsSpec(
            titles,
            record.get('selected')?.asInt ?? 0,
            record.get('label')?.asString ?? null,
            ids === null ? null : ids.map(x => x.text),
        );
    }

    static reselect(previous, selected, ids) {
        if (ids.length === 0) return 0;
        if (!(selected >= 0 && selected < previous.length)) return smin(smax(0, selected), ids.length - 1);
        for (let index = selected; index >= 0; index--) {
            const found = ids.indexOf(previous[index]);
            if (found !== -1) return found;
        }
        return ids.length - 1;
    }

    static selecting(index, value) {
        const record = value?.asRecord ?? null;
        if (record === null) return Value.record(new LoomRecord({ selected: Value.int(index) }));
        const copy = record.clone();
        copy.set('selected', Value.int(index));
        return Value.record(copy);
    }
}
