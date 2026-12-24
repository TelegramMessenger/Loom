import { LoomScrollRequest, LoomScrollTargeting } from './ScrollRequest.js';
import { LoomFocusTraversal } from './FocusTraversal.js';
import { NodeKind } from './Document.js';

const smax = (x, y) => (y >= x ? y : x);

export class LoomScrollDestination {
    constructor(scroll, offset, sticksToBottom) {
        this.scroll = scroll;
        this.offset = offset;
        this.sticksToBottom = sticksToBottom;
    }
}

function edge(scroll, isEnd) {
    if (scroll.kind !== NodeKind.hscroll) {
        return new LoomScrollDestination(scroll, isEnd ? scroll.maxScrollOffset : 0, isEnd);
    }
    const end = smax(0, scroll.contentSize.width - scroll.frame.width);
    return new LoomScrollDestination(scroll, scroll.leadingScrollOffset(isEnd ? end : 0), false);
}

function nearest(element, matches) {
    let ancestor = element.layoutParent ?? null;
    while (ancestor !== null && !matches(ancestor)) ancestor = ancestor.layoutParent ?? null;
    return ancestor;
}

export function install() {
    Object.assign(LoomScrollRequest.prototype, {
        destination$from$goal(element, goal = null) {
            return this.destination$from$goal$frame(element, goal, e => LoomFocusTraversal.absoluteFrame(e));
        },

        destination$from$goal$frame(element, goal, frame) {
            const target = this.target;
            switch (target.$) {
                case 'offset':
                    if (!element.kind.isScroll) return null;
                    return new LoomScrollDestination(element, element.leadingScrollOffset(target._0), false);
                case 'by': {
                    if (!element.kind.isScroll) return null;
                    const position = goal ?? (element.kind === NodeKind.hscroll ? element.scrollOffset.x : element.scrollOffset.y);
                    const current = element.kind === NodeKind.hscroll ? element.leadingScrollOffset(position) : position;
                    return new LoomScrollDestination(element, element.leadingScrollOffset(current + target._0), false);
                }
                case 'anchor': {
                    const anchor = target._0;
                    if (element.kind.isScroll) return edge(element, LoomScrollTargeting.isEndAnchor(anchor));
                    const scroll = nearest(element, e => e.kind.isScroll);
                    if (scroll === null) return null;
                    const offset = LoomScrollTargeting.elementTargetOffset(
                        frame(element), frame(scroll), scroll.scrollOffset, scroll.frame.size,
                        scroll.contentInsetTop, scroll.contentInsetBottom, scroll.kind === NodeKind.hscroll,
                        scroll.rightToLeft, scroll.isPager, anchor, target.offset);
                    if (offset === null) return null;
                    return new LoomScrollDestination(scroll, offset, false);
                }
                case 'reveal': {
                    const scroll = nearest(element, e => e.kind === NodeKind.scroll);
                    if (scroll === null) return null;
                    const offset = LoomScrollTargeting.revealRowOffset(
                        frame(element), frame(scroll), scroll.scrollOffset.y,
                        scroll.contentInsetTop, scroll.contentInsetBottom, target.gap);
                    if (offset === null) return null;
                    return new LoomScrollDestination(scroll, offset, false);
                }
            }
            return null;
        },
    });
}
