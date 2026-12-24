import { ColorRef } from './Style.js';
import { Value, K } from './Value.js';

function colorRef(v) { return v == null ? null : ColorRef.init$_(v); }

export class LoomSwipeOptionFields {
    constructor(fields) {
        this.id = fields.get('id')?.text ?? '';
        this.title = fields.get('title')?.text ?? this.id;
        this.icon = fields.get('icon')?.asString ?? '';
        this.color = colorRef(fields.get('color'));
        this.iconColor = colorRef(fields.get('iconColor'));
        this.textColor = colorRef(fields.get('textColor'));
        this.destructive = fields.get('destructive')?.isTruthy ?? false;
        this.fill = fields.get('fill')?.isTruthy ?? false;
        this.closeOnUpdate = fields.get('closeOnUpdate')?.isTruthy ?? false;
        this.animationGroup = fields.get('animationGroup')?.asString ?? null;
    }
    static init$_(value) {
        if (value == null || value.k !== K.record) return null;
        return new LoomSwipeOptionFields(value.v);
    }

    equals(o) {
        const same = (a, b) => (a == null ? b == null : b != null && a.equals(b));
        return o instanceof LoomSwipeOptionFields && this.id === o.id && this.title === o.title && this.icon === o.icon
            && same(this.color, o.color) && same(this.iconColor, o.iconColor) && same(this.textColor, o.textColor)
            && this.destructive === o.destructive && this.fill === o.fill && this.closeOnUpdate === o.closeOnUpdate
            && this.animationGroup === o.animationGroup;
    }

    get group() { return this.animationGroup ?? this.id; }

    static list(value) {
        const out = [];
        for (const item of value?.asList ?? []) {
            const f = LoomSwipeOptionFields.init$_(item);
            if (f != null) out.push(f);
        }
        return out;
    }
}

export class LoomSwipeOptionLists {
    constructor(fields) {
        this.leading = fields.get('leading') ?? Value.null;
        this.trailing = fields.get('trailing') ?? Value.null;
    }
    equals(o) { return o instanceof LoomSwipeOptionLists && this.leading.equals(o.leading) && this.trailing.equals(o.trailing); }

    options(direction, rightToLeft) {
        const options = LoomSwipeOptionFields.list(LoomSwipeOptionLists.isLeading(direction, rightToLeft) ? this.leading : this.trailing);
        return rightToLeft ? options.reverse() : options;
    }

    static isLeading(direction, rightToLeft) { return (direction > 0) !== rightToLeft; }

    static drags(fields) { return fields.get('drag')?.isTruthy === true; }

    static allowsDrag(fields, direction, rightToLeft) {
        return fields.get(LoomSwipeOptionLists.isLeading(direction, rightToLeft) ? 'leading' : 'trailing')?.isTruthy === true;
    }

    static isOffered(fields) {
        if (LoomSwipeOptionLists.drags(fields)) return fields.get('leading')?.isTruthy === true || fields.get('trailing')?.isTruthy === true;
        const leading = fields.get('leading')?.asList, trailing = fields.get('trailing')?.asList;
        return (leading != null && leading.length !== 0) || (trailing != null && trailing.length !== 0);
    }

    static edgeClaims(fields, place) {
        const edge = fields.get('edge')?.asDouble;
        if (!(edge != null && edge > 0)) return true;
        const { x, width } = place();
        return x <= edge || x >= width - edge;
    }
}
