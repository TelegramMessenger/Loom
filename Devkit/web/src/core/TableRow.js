import { K, Value } from './Value.js';
import { LoomShape, LoomRecord } from './Record.js';
import { CGRect, CGSize, CGPoint } from './geometry.js';
import { intExactly, idiv } from './swift.js';

function smax(x, y) { return y >= x ? y : x; }

export class LoomTableSizing {
    constructor(metadata) {
        this.minimum = metadata.dimension('minimumHeight');
        this.step = metadata.dimension('heightStep');
        this.initialSize = new CGSize(metadata.dimension('initialWidth'), metadata.dimension('initialHeight'));
    }

    clone() {
        const s = Object.create(LoomTableSizing.prototype);
        s.minimum = this.minimum;
        s.step = this.step;
        s.initialSize = this.initialSize.clone();
        return s;
    }

    height(measured) {
        if (!Number.isFinite(measured)) return this.minimum;
        const aligned = this.step > 0 ? Math.ceil(measured / this.step) * this.step : measured;
        return Number.isFinite(aligned) ? smax(aligned, this.minimum) : this.minimum;
    }

    bounds(size) {
        const chosen = size.width >= this.minimum && size.height >= this.minimum ? size : this.initialSize;
        return new CGRect(CGPoint.zero, chosen);
    }
}

const KEY_UNIT = 2 ** 32;
let hostedShape = null, revisionShape = null, spacerShape = null;

export class LoomTableRow {
    static get hostedShape() { return (hostedShape ??= LoomShape.ofSorted(['h', 'k'])); }
    static get revisionShape() { return (revisionShape ??= LoomShape.ofSorted(['h', 'ins', 'k', 'r', 'upd'])); }
    static get spacerShape() { return (spacerShape ??= LoomShape.ofSorted(['h', 'k', 'spacer'])); }
    static get keyUnit() { return KEY_UNIT; }

    static hosted(height, key) {
        return Value.record(LoomRecord.make(LoomTableRow.hostedShape, [Value.double(height), Value.int(key)]));
    }

    static spacer(height, key) {
        return Value.record(LoomRecord.make(LoomTableRow.spacerShape, [Value.double(height), Value.int(key), Value.bool(true)]));
    }

    static row(height, key, revision, insert = 0, transition = Value.null) {
        return Value.record(LoomRecord.make(LoomTableRow.revisionShape, [Value.double(height), Value.int(insert), Value.int(key), Value.int(revision), transition]));
    }

    static compact(height, key, revision) {
        const points = intExactly(height);
        if (!(key > 0 && key < KEY_UNIT && points !== null && points > 0 && points < (1 << 21))) {
            return LoomTableRow.row(height, key, revision);
        }
        return Value.int(points * KEY_UNIT + key);
    }

    static hostedHeight(item) {
        if (item.k !== K.record || item.v.shape !== LoomTableRow.hostedShape) return null;
        return item.v.values[0].asFiniteDouble;
    }

    static height(item) {
        if (item.k === K.int && item.v >= KEY_UNIT) {
            return idiv(item.v, KEY_UNIT);
        }
        if (item.k !== K.record) return null;
        const record = item.v;
        if (!(record.shape === LoomTableRow.revisionShape || record.shape === LoomTableRow.spacerShape)) return null;
        return record.values[0].asFiniteDouble;
    }

    static identity(item) {
        const height = LoomTableRow.height(item);
        if (height === null) return null;
        if (item.k === K.int) return { height, key: item.v % KEY_UNIT, revision: 0 };
        if (item.k !== K.record) return null;
        const record = item.v;
        if (record.shape !== LoomTableRow.revisionShape) return null;
        const key = record.values[2], revision = record.values[3];
        if (key.k !== K.int || revision.k !== K.int) return null;
        return { height, key: key.v, revision: revision.v };
    }

    static insertion(item) {
        if (item.k !== K.record || item.v.shape !== LoomTableRow.revisionShape) return 0;
        const insert = item.v.values[1];
        return insert.k === K.int ? insert.v : 0;
    }

    static hasTransition(item) {
        if (item.k !== K.record || item.v.shape !== LoomTableRow.revisionShape) return false;
        const t = item.v.values[4];
        return t.k === K.record || (t.k === K.bool && t.v === true);
    }
}
