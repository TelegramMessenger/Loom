import { K } from './Value.js';

export class LoomSegmentOption {
    constructor(id, title, icons) {
        this.id = id;
        this.title = title;
        this.icons = icons;
    }

    equals(o) {
        return o instanceof LoomSegmentOption && this.id === o.id && this.title === o.title &&
            this.icons.length === o.icons.length && this.icons.every((x, i) => x === o.icons[i]);
    }

    static read(value) {
        const values = value.asList ?? [];
        return values.map((option, index) => {
            if (option.k === K.record) {
                const fields = option.v;
                const id = fields.get('id')?.asString ?? null;
                const title = fields.get('title')?.asString ?? null;
                if (id !== null && title !== null) return new LoomSegmentOption(id, title, LoomSegmentOption.icons(fields));
            }
            return new LoomSegmentOption(String(index), option.text, []);
        });
    }

    static icons(fields) {
        const list = fields.get('icons')?.asList ?? null;
        if (list !== null) return list.map(v => v.asString).filter(s => s !== null && s.length !== 0);
        const icon = fields.get('icon')?.asString ?? null;
        if (icon === null || icon.length === 0) return [];
        return [icon];
    }
}
