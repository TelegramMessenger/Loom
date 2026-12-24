export class LoomListAnchor {
    static stable(ranks) {
        return firstLongest(ranks.length, i => ranks[i] ?? null, (a, b) => a < b);
    }

    static stablePosition(count, position) {
        return firstLongest(count, position, (a, b) => a <= b);
    }
}

function firstLongest(count, value, precedes) {
    let first = null;
    let previous = null;
    for (let i = 0; i < count; i++) {
        const current = value(i);
        if (current === null || current === undefined) continue;
        if (previous !== null && !precedes(previous, current)) {
            return firstAfterReorder(count, value, precedes);
        }
        if (first === null) first = i;
        previous = current;
    }
    return first;
}

function firstAfterReorder(count, value, precedes) {
    const starts = [];
    let first = null;
    for (let i = count - 1; i >= 0; i--) {
        const current = value(i);
        if (current === null || current === undefined) continue;
        let low = 0, high = starts.length;
        while (low < high) {
            const mid = Math.floor((low + high) / 2);
            if (precedes(current, starts[mid])) low = mid + 1; else high = mid;
        }
        if (low === starts.length) {
            starts.push(current);
        } else {
            starts[low] = current;
        }
        if (low === starts.length - 1) first = i;
    }
    return first;
}
