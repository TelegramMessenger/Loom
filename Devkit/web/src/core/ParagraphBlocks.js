export function orderedFirstIndex(array, matches) {
    let low = 0;
    let high = array.length;
    while (low < high) {
        const middle = Math.trunc((low + high) / 2);
        if (matches(array[middle])) high = middle; else low = middle + 1;
    }
    return low;
}

function maxRange(r) { return r.location + r.length; }
function intersectionLength(a, b) {
    const loc = Math.max(a.location, b.location), end = Math.min(maxRange(a), maxRange(b));
    return end > loc ? end - loc : 0;
}
function locationInRange(location, range) { return location >= range.location && location - range.location < range.length; }

export class LoomParagraphBlocks {
    constructor(blocks) {
        this.blocks = blocks;
        let ordered = blocks.every(b => b.range.length > 0);
        for (let i = 1; ordered && i < blocks.length; i++) ordered = maxRange(blocks[i - 1].range) <= blocks[i].range.location;
        this.areOrdered = ordered;
    }

    get(index) { return this.blocks[index]; }

    block(location) {
        if (!this.areOrdered) return this.blocks.find(b => locationInRange(location, b.range)) ?? null;
        const index = orderedFirstIndex(this.blocks, b => maxRange(b.range) > location);
        return index < this.blocks.length && this.blocks[index].range.location <= location ? this.blocks[index] : null;
    }

    lastIndex(range) {
        if (!this.areOrdered) {
            for (let i = this.blocks.length - 1; i >= 0; i--) if (intersectionLength(this.blocks[i].range, range) > 0) return i;
            return null;
        }
        const index = orderedFirstIndex(this.blocks, b => b.range.location >= maxRange(range)) - 1;
        return index >= 0 && intersectionLength(this.blocks[index].range, range) > 0 ? index : null;
    }
}

export function install() {
    if (!Object.prototype.hasOwnProperty.call(Array.prototype, 'orderedFirstIndex')) {
        Object.defineProperty(Array.prototype, 'orderedFirstIndex', {
            configurable: true, writable: true, enumerable: false,
            value(matches) { return orderedFirstIndex(this, matches); },
        });
    }
}
