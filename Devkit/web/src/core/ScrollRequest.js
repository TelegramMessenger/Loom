const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

const Target = Object.freeze({
    anchor(_0, offset) { return { $: 'anchor', _0, offset }; },
    reveal(gap) { return { $: 'reveal', gap }; },
    offset(_0) { return { $: 'offset', _0 }; },
    by(_0) { return { $: 'by', _0 }; },
});

function targetEquals(a, b) {
    if (a.$ !== b.$) return false;
    switch (a.$) {
        case 'anchor': return a._0 === b._0 && a.offset === b.offset;
        case 'reveal': return a.gap === b.gap;
        default: return a._0 === b._0;
    }
}

export class LoomScrollRequest {
    static Target = Target;

    constructor(id, target, animated) {
        this.id = id;
        this.target = target;
        this.animated = animated;
    }

    clone() { return new LoomScrollRequest(this.id, this.target, this.animated); }
    equals(o) { return o instanceof LoomScrollRequest && this.id === o.id && targetEquals(this.target, o.target) && this.animated === o.animated; }

    static parseScrollTo(args) {
        const id = args.length > 0 ? args[0].asString : null;
        if (id === null) return null;
        const anchor = args.length > 1 ? args[1].asString ?? '' : '';
        const animated = args.length > 2 ? args[2].isTruthy : true;
        const offset = args.length > 3 ? args[3].asDouble ?? 0 : 0;
        return new LoomScrollRequest(id, Target.anchor(anchor, Number.isFinite(offset) ? offset : 0), animated);
    }

    static parseScrollBy(args) {
        const id = args.length > 0 ? args[0].asString : null;
        if (id === null) return null;
        const delta = args.length > 1 ? args[1].asDouble : null;
        if (delta === null || !Number.isFinite(delta)) return null;
        const animated = args.length > 2 ? args[2].isTruthy : true;
        return new LoomScrollRequest(id, Target.by(delta), animated);
    }

    static parseScrollToOffset(args) {
        const id = args.length > 0 ? args[0].asString : null;
        if (id === null) return null;
        const offset = args.length > 1 ? args[1].asDouble : null;
        if (offset === null || !Number.isFinite(offset)) return null;
        const animated = args.length > 2 ? args[2].isTruthy : true;
        return new LoomScrollRequest(id, Target.offset(offset), animated);
    }

    static parseScrollReveal(args) {
        const id = args.length > 0 ? args[0].asString : null;
        if (id === null) return null;
        const gap = args.length > 1 ? args[1].asDouble ?? 0 : 0;
        const animated = args.length > 2 ? args[2].isTruthy : true;
        return new LoomScrollRequest(id, Target.reveal(Number.isFinite(gap) ? gap : 0), animated);
    }
}

export class LoomScrollTargeting {
    static clampedOffset(offset, contentLength, viewportLength) {
        return smin(smax(0, offset), smax(0, contentLength - viewportLength));
    }

    static isEndAnchor(anchor) {
        switch (anchor) {
            case 'bottom': case 'trailing': case 'end': return true;
            default: return false;
        }
    }

    static revealRowOffset(rowFrame, viewportFrame, scrollOffsetY, insetTop, insetBottom, gap) {
        if (rowFrame.minY >= viewportFrame.minY + insetTop && rowFrame.maxY <= viewportFrame.maxY - insetBottom) return null;
        return rowFrame.minY - viewportFrame.minY + scrollOffsetY - insetTop - gap;
    }

    static elementTargetOffset(elementFrame, viewportFrame, scrollOffset, viewportSize, insetTop, insetBottom, horizontal, rightToLeft, isPager, anchor, offset) {
        const start = horizontal
            ? elementFrame.minX - viewportFrame.minX + scrollOffset.x
            : elementFrame.minY - viewportFrame.minY + scrollOffset.y - insetTop;
        const length = horizontal ? elementFrame.width : elementFrame.height;
        const visible = horizontal ? viewportSize.width : viewportSize.height - insetTop - insetBottom;
        const current = horizontal ? scrollOffset.x : scrollOffset.y;
        const mirrored = horizontal && rightToLeft && !isPager;
        let target;
        switch (anchor) {
            case 'top': case 'leading': case 'start': target = mirrored ? start + length - visible : start; break;
            case 'center': target = start - (visible - length) / 2; break;
            case 'bottom': case 'trailing': case 'end': target = mirrored ? start : start + length - visible; break;
            default:
                if (mirrored && length > visible) target = start + length - visible;
                else if (start < current) target = start;
                else if (start + length > current + visible) target = smin(start, start + length - visible);
                else return null;
        }
        return target + (mirrored ? -offset : offset);
    }
}
