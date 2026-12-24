const kinds = new Map([
    [1, 0], [6, 1], [2, 2], [3, 3], [7, 4], [4, 5], [25, 6], [27, 7], [26, 8],
    [5, 9], [8, 10], [9, 11], [22, 12], [30, 13], [32, 14], [18, 15], [31, 16],
    [10, 17], [11, 18], [12, 19],
]);

export class LoomInputEventsPolicy {
    static get kinds() { return kinds; }

    static kindCode(rawValue) {
        return kinds.get(rawValue) ?? 20;
    }

    static eventTypes(kindCodes) {
        const out = [];
        for (const [key, value] of kinds) if (kindCodes.has(value)) out.push(key);
        return out;
    }

    static rawScrollDelta(axis2, axis1, count, fallbackX, fallbackY) {
        if (axis2 === null || axis1 === null || count === null) return { x: fallbackX, y: fallbackY, count: 0 };
        return { x: Number(axis2), y: Number(axis1), count: Number(count) };
    }

    static restoresMouseMovedEvents(wasDisabled) {
        return wasDisabled;
    }

    static losesCapture(windowResignedKey, sheetWillBegin, windowWillClose, windowMiniaturized, windowVisible, applicationResigned, applicationWillTerminate) {
        return windowResignedKey || sheetWillBegin || windowWillClose || windowMiniaturized || !windowVisible || applicationResigned || applicationWillTerminate;
    }
}
