import { Value, K } from './Value.js';
import { sortBy } from './swift.js';
import { VM, EachOp } from './Expr.js';

class SortDomain {
    constructor(name) { this.name = name; }
    static numbers = Object.freeze(new SortDomain('numbers'));
    static strings = Object.freeze(new SortDomain('strings'));

    static init$_(value) {
        switch (value.k) {
            case K.int: return SortDomain.numbers;
            case K.double: return Number.isFinite(value.v) ? SortDomain.numbers : null;
            case K.string: return SortDomain.strings;
            default: return null;
        }
    }
}

function storedCostOf(cost) {
    return Number.isInteger(cost) && cost >= 0 && cost <= 255 ? cost : null;
}

function insertAll(array, at, items) {
    if (items.length === 0) return;
    if (items.length < 4096) {
        array.splice(at, 0, ...items);
        return;
    }
    const tail = array.splice(at);
    for (const x of items) array.push(x);
    for (const x of tail) array.push(x);
}

function makePage(ops) {
    if (!(ops.length > 1)) return null;
    const a = ops[0], b = ops[1];
    if (a.$ === 'insert' && b.$ === 'insert') {
        const start = a.at;
        const reversed = b.at === start;
        for (let i = 1; i < ops.length; i++) {
            const op = ops[i];
            if (!(op.$ === 'insert' && op.at === (reversed ? start : start + i))) return null;
        }
        return { $: 'insert', at: start, reversed };
    }
    if (a.$ === 'remove' && b.$ === 'remove') {
        const start = a.at;
        const descending = b.at !== start;
        for (let i = 1; i < ops.length; i++) {
            const op = ops[i];
            if (!(op.$ === 'remove' && op.at === (descending ? start - i : start))) return null;
        }
        const lower = descending ? start - ops.length + 1 : start;
        return { $: 'remove', lower, upper: lower + ops.length };
    }
    return null;
}

export class ListProjection {
    static SortDomain = SortDomain;

    constructor(operation, sourceCount, totalCost) {
        this.operation = operation;
        this.sourceCount = sourceCount;
        this.positions = [];
        this.sortKeys = [];
        this.costs = [];
        this.totalCost = totalCost;
        this.domain = null;
    }

    static init$operation$source$overhead$evaluate(operation, source, overhead, evaluate) {
        const p = new ListProjection(operation, source.length, overhead);
        if (!(source.length <= VM.collectionLimit)) return null;
        const sorting = operation === EachOp.sortBy;
        for (let position = 0; position < source.length; position++) {
            const item = source[position];
            const evaluated = evaluate(item);
            if (evaluated === null || evaluated === undefined) return null;
            const [key, cost] = evaluated;
            const storedCost = storedCostOf(cost);
            if (storedCost === null) return null;
            p.totalCost += cost;
            if (!(p.totalCost <= VM.stepLimit)) return null;
            p.costs.push(storedCost);
            if (sorting) {
                if (!p.accepts(key)) return null;
                p.sortKeys.push(key);
                p.positions.push(position);
            } else if (key.isTruthy) {
                p.positions.push(position);
            }
        }
        if (sorting) {
            const keys = p.sortKeys;
            sortBy(p.positions, (a, b) => ListProjection.precedes(a, b, keys));
        }
        return p;
    }

    clone() {
        const c = new ListProjection(this.operation, this.sourceCount, this.totalCost);
        c.positions = this.positions.slice();
        c.sortKeys = this.sortKeys.slice();
        c.costs = this.costs.slice();
        c.domain = this.domain;
        return c;
    }

    items(source) {
        if (this.operation === EachOp.filter && this.positions.length === this.sourceCount && source.length === this.sourceCount) return source;
        return this.positions.map(p => source[p]);
    }

    accepts(key) {
        const next = SortDomain.init$_(key);
        if (next === null || !(this.domain === null || this.domain === next)) return false;
        this.domain = next;
        return true;
    }

    static precedes(a, b, keys) {
        return VM.precedes(keys[a], keys[b], a < b);
    }

    insertionIndex(position, start = 0, limit = null) {
        let low = start;
        let high = limit ?? this.positions.length;
        const filter = this.operation === EachOp.filter;
        while (low < high) {
            const middle = (low + high) >> 1;
            const other = this.positions[middle];
            if (filter ? other < position : ListProjection.precedes(other, position, this.sortKeys)) {
                low = middle + 1;
            } else {
                high = middle;
            }
        }
        return low;
    }

    destination(position, index) {
        const positions = this.positions, keys = this.sortKeys;
        if (index > 0 && ListProjection.precedes(position, positions[index - 1], keys)) {
            if (index === 1 || !ListProjection.precedes(position, positions[index - 2], keys)) return index - 1;
            if (ListProjection.precedes(position, positions[0], keys)) return 0;
            return this.insertionIndex(position, 0, index - 2);
        }
        if (index + 1 < positions.length && ListProjection.precedes(positions[index + 1], position, keys)) {
            if (index + 2 === positions.length || !ListProjection.precedes(positions[index + 2], position, keys)) return index + 1;
            return this.insertionIndex(position, index + 3) - 1;
        }
        return index;
    }

    static bulkShiftsPerSwap = 8;

    relocate(position, index, item, items) {
        const target = this.destination(position, index);
        if (target === index) {
            items[index] = item;
            return 0;
        }
        const positions = this.positions;
        const distance = Math.abs(target - index);
        const shifts = (positions.length - 1 - index) + (positions.length - 1 - target);
        const swapCost = distance * ListProjection.bulkShiftsPerSwap;
        if (distance === 1 || swapCost <= shifts) {
            let row = item;
            let sourceIndex = position;
            const step = target < index ? 1 : -1;
            for (let i = target; i !== index; i += step) {
                [row, items[i]] = [items[i], row];
                [sourceIndex, positions[i]] = [positions[i], sourceIndex];
            }
            positions[index] = sourceIndex;
            items[index] = row;
            return distance === 1 ? 0 : swapCost;
        }
        positions.splice(index, 1);
        items.splice(index, 1);
        positions.splice(target, 0, position);
        items.splice(target, 0, item);
        return shifts;
    }

    take(position, items) {
        const index = this.insertionIndex(position);
        if (!(index >= 0 && index < this.positions.length && this.positions[index] === position)) return null;
        this.positions.splice(index, 1);
        return items.splice(index, 1)[0];
    }

    insert(position, item, items) {
        const index = this.insertionIndex(position);
        this.positions.splice(index, 0, position);
        items.splice(index, 0, item);
    }

    shiftFiltered(index, delta) {
        const positions = this.positions;
        for (let i = index; i < positions.length; i++) positions[i] = (positions[i] + delta) >>> 0;
    }

    shift(position, delta) {
        if (this.operation === EachOp.filter) {
            this.shiftFiltered(this.insertionIndex(position), delta);
            return;
        }
        const positions = this.positions;
        for (let index = 0; index < positions.length; index++) {
            if (positions[index] >= position) positions[index] = positions[index] + delta;
        }
    }

    shiftForMove(from, to) {
        if (from === to) return;
        const lower = from < to ? from + 1 : to;
        const upper = from < to ? to + 1 : from;
        const delta = from < to ? -1 : 1;
        const positions = this.positions;
        if (this.operation === EachOp.filter) {
            const a = this.insertionIndex(lower), b = this.insertionIndex(upper);
            for (let index = a; index < b; index++) positions[index] = positions[index] + delta;
        } else {
            for (let index = 0; index < positions.length; index++) {
                if (positions[index] >= lower && positions[index] < upper) positions[index] = positions[index] + delta;
            }
        }
    }

    applyFilterPage(page, ops, items, evaluate) {
        if (page.$ === 'insert') {
            const start = page.at, reversed = page.reversed;
            const addedCosts = [];
            const addedPositions = [];
            const addedItems = [];
            for (let i = 0; i < ops.length; i++) {
                const op = ops[i];
                if (op.$ !== 'insert') return false;
                const item = op.item;
                const evaluated = evaluate(item);
                if (evaluated === null || evaluated === undefined) return false;
                const [key, cost] = evaluated;
                const storedCost = storedCostOf(cost);
                if (storedCost === null) return false;
                addedCosts.push(storedCost);
                this.totalCost += cost;
                if (key.isTruthy) {
                    addedPositions.push(start + (reversed ? ops.length - 1 - i : i));
                    addedItems.push(item);
                }
            }
            if (reversed) {
                addedCosts.reverse();
                addedPositions.reverse();
                addedItems.reverse();
            }
            const index = this.insertionIndex(start);
            this.shiftFiltered(index, ops.length);
            insertAll(this.costs, start, addedCosts);
            insertAll(this.positions, index, addedPositions);
            insertAll(items, index, addedItems);
            this.sourceCount += ops.length;
        } else {
            const lower = page.lower, upper = page.upper, count = upper - lower;
            const visibleLower = this.insertionIndex(lower), visibleUpper = this.insertionIndex(upper);
            for (let i = lower; i < upper; i++) this.totalCost -= this.costs[i];
            this.costs.splice(lower, count);
            this.positions.splice(visibleLower, visibleUpper - visibleLower);
            items.splice(visibleLower, visibleUpper - visibleLower);
            this.shiftFiltered(visibleLower, -count);
            this.sourceCount -= count;
        }
        return this.totalCost <= VM.stepLimit;
    }

    mergeSorted(added) {
        if (added.length >= 16) {
            const first = added[0], last = added[added.length - 1];
            const slot = this.insertionIndex(last);
            if (slot === 0 || ListProjection.precedes(this.positions[slot - 1], first, this.sortKeys)) {
                insertAll(this.positions, slot, added);
                return;
            }
        }
        const positions = this.positions;
        let end = positions.length;
        for (const x of added) positions.push(x);
        for (let i = added.length - 1; i >= 0; i--) {
            const index = this.insertionIndex(added[i], 0, end);
            while (end > index) {
                end -= 1;
                positions[end + i + 1] = positions[end];
            }
            positions[index + i] = added[i];
        }
    }

    applySortedPage(page, ops, evaluate) {
        if (page.$ === 'insert') {
            const start = page.at, reversed = page.reversed;
            insertAll(this.costs, start, new Array(ops.length).fill(0));
            insertAll(this.sortKeys, start, new Array(ops.length).fill(Value.null));
            for (let i = 0; i < ops.length; i++) {
                const op = ops[i];
                if (op.$ !== 'insert') return false;
                const evaluated = evaluate(op.item);
                if (evaluated === null || evaluated === undefined) return false;
                const [key, cost] = evaluated;
                const storedCost = storedCostOf(cost);
                if (storedCost === null || !this.accepts(key)) return false;
                const index = start + (reversed ? ops.length - 1 - i : i);
                this.costs[index] = storedCost;
                this.sortKeys[index] = key;
                this.totalCost += cost;
            }
            if (!(this.totalCost <= VM.stepLimit)) return false;
            if (start < this.sourceCount) this.shift(start, ops.length);
            const keys = this.sortKeys;
            const added = [];
            for (let p = start; p < start + ops.length; p++) added.push(p);
            sortBy(added, (a, b) => ListProjection.precedes(a, b, keys));
            this.mergeSorted(added);
            this.sourceCount += ops.length;
        } else {
            const lower = page.lower, upper = page.upper, count = upper - lower;
            for (let i = lower; i < upper; i++) this.totalCost -= this.costs[i];
            this.costs.splice(lower, count);
            this.sortKeys.splice(lower, count);
            this.positions = this.positions.filter(p => !(p >= lower && p < upper));
            if (upper < this.sourceCount) this.shift(upper, -count);
            this.sourceCount -= count;
        }
        return true;
    }

    apply(batch, previous, source, evaluate) {
        if (!(batch.oldCount === this.sourceCount && previous.length === this.positions.length)) return null;
        const sorting = this.operation === EachOp.sortBy;
        let usingSource = this.operation === EachOp.filter && !batch.structural && this.positions.length === this.sourceCount && source.length === this.sourceCount;
        let items = usingSource ? source.slice() : previous.slice();
        if (this.operation === EachOp.filter || batch.ops.length >= 16) {
            const page = makePage(batch.ops);
            if (page !== null) {
                if (sorting) {
                    if (!(this.applySortedPage(page, batch.ops, evaluate) && source.length === this.sourceCount)) return null;
                    return this.items(source);
                }
                if (!this.applyFilterPage(page, batch.ops, items, evaluate)) return null;
                return items;
            }
        }
        const shiftLimit = !batch.structural && batch.ops.length >= 64 ? 8 * this.sourceCount : Infinity;
        let shiftedRows = 0;
        let changedPositions = [];
        for (const op of batch.ops) {
            switch (op.$) {
                case 'insert': {
                    const position = op.at, item = op.item;
                    const evaluated = evaluate(item);
                    if (evaluated === null || evaluated === undefined) return null;
                    const [key, cost] = evaluated;
                    const storedCost = storedCostOf(cost);
                    if (storedCost === null) return null;
                    this.costs.splice(position, 0, storedCost);
                    this.totalCost += cost;
                    if (position < this.sourceCount) this.shift(position, 1);
                    if (sorting) {
                        if (!this.accepts(key)) return null;
                        this.sortKeys.splice(position, 0, key);
                    }
                    if (sorting || key.isTruthy) this.insert(position, item, items);
                    this.sourceCount += 1;
                    break;
                }
                case 'remove': {
                    const position = op.at;
                    this.take(position, items);
                    if (sorting) this.sortKeys.splice(position, 1);
                    this.totalCost -= this.costs.splice(position, 1)[0];
                    if (position + 1 < this.sourceCount) this.shift(position + 1, -1);
                    this.sourceCount -= 1;
                    break;
                }
                case 'move': {
                    const from = op.from, to = op.to;
                    const item = this.take(from, items);
                    if (sorting) this.sortKeys.splice(to, 0, this.sortKeys.splice(from, 1)[0]);
                    this.costs.splice(to, 0, this.costs.splice(from, 1)[0]);
                    this.shiftForMove(from, to);
                    if (item !== null && item !== undefined) this.insert(to, item, items);
                    break;
                }
                case 'update': {
                    const position = op.at, item = op.item;
                    const evaluated = evaluate(item);
                    if (evaluated === null || evaluated === undefined) return null;
                    const [key, cost] = evaluated;
                    const storedCost = storedCostOf(cost);
                    if (storedCost === null) return null;
                    this.totalCost += cost - this.costs[position];
                    this.costs[position] = storedCost;
                    if (usingSource) {
                        if (key.isTruthy) continue;
                        usingSource = false;
                    }
                    if (sorting) {
                        if (!this.accepts(key)) return null;
                        if (shiftedRows >= shiftLimit) {
                            if (changedPositions.length === 0) changedPositions = new Array(this.sourceCount).fill(false);
                            if (!this.sortKeys[position].equals(key)) {
                                changedPositions[position] = true;
                                this.sortKeys[position] = key;
                            }
                            continue;
                        }
                    }
                    const index = this.insertionIndex(position);
                    const visible = index >= 0 && index < this.positions.length && this.positions[index] === position;
                    if (sorting) {
                        if (!visible) return null;
                        if (this.sortKeys[position].equals(key)) {
                            items[index] = item;
                            continue;
                        }
                        this.sortKeys[position] = key;
                        shiftedRows += this.relocate(position, index, item, items);
                    } else if (key.isTruthy && visible) {
                        items[index] = item;
                    } else if (key.isTruthy) {
                        this.positions.splice(index, 0, position);
                        items.splice(index, 0, item);
                    } else if (visible) {
                        this.positions.splice(index, 1);
                        items.splice(index, 1);
                    }
                    break;
                }
            }
        }
        if (!(this.totalCost <= VM.stepLimit)) return null;
        if (changedPositions.length === 0) return items;
        if (source.length !== this.sourceCount) return null;
        const changed = [];
        this.positions = this.positions.filter(position => {
            if (!changedPositions[position]) return true;
            changed.push(position);
            return false;
        });
        const keys = this.sortKeys;
        sortBy(changed, (a, b) => ListProjection.precedes(a, b, keys));
        this.mergeSorted(changed);
        return this.items(source);
    }
}
