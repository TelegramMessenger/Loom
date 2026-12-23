import { NodeKind } from '../core/Document.js';
import { DocumentEventHost } from '../core/DocumentEvents.js';
import { H } from './host.js';
import { Screen } from './Screen.js';
import { ScrollAxis, ScrollStep } from './ScrollRouter.js';

function mixIn(target, source, skip) {
    if (source == null) return;
    for (const key of Reflect.ownKeys(source)) {
        if (skip.includes(key) || Object.prototype.hasOwnProperty.call(target, key)) continue;
        Object.defineProperty(target, key, Object.getOwnPropertyDescriptor(source, key));
    }
}

export function install() {
    if (typeof DocumentEventHost === 'function') {
        mixIn(Screen.prototype, DocumentEventHost.prototype, ['constructor']);
        mixIn(Screen, DocumentEventHost, ['length', 'name', 'prototype']);
    } else {
        mixIn(Screen.prototype, DocumentEventHost, []);
    }
    for (const [key, value] of [['wheelRest', 0.1], ['liveScrollHandler', 'liveScroll'], ['windowInputHandler', 'windowInput']]) {
        if (!(key in Screen)) Screen[key] = value;
    }
    Object.defineProperty(Screen.prototype, 'documentEventTime', {
        configurable: true,
        get() { return this.clock.now; },
    });
    Object.assign(Screen.prototype, {
        updateNow() {
            this.layoutChanges();
            H.loom_host_redraw();
        },

        scrollLive(step, e, precise) {
            if (!(step.axis === ScrollAxis.vertical && e.kind === NodeKind.scroll && this.runtime.hasHandler(Screen.liveScrollHandler))) return this.apply(step, e);
            if (this.documentLiveScroll !== e) {
                const start = e.scrollOffset.y;
                this.endLiveScroll();
                this.reportLiveScroll(e, true);
                const offset = step.newOffset + (e.scrollOffset.y - start);
                step = new ScrollStep(step.targetID, step.axis, Math.min(Math.max(0, offset), Math.max(0, e.maxScrollOffset)), step.consumed);
            }
            this.apply(step, e);
            this.reportLiveScrollStep(e);
            this.cancelLiveEnd();
            this.cancelLiveEnd = this.clock.schedule(precise ? this.scrollRouter.gestureTimeout : Screen.wheelRest, () => { this.liveScrollRests = true; });
        },

        endLiveScroll() {
            this.cancelLiveEnd();
            this.liveScrollRests = false;
            this.followLiveScroll();
            this.layoutChanges();
            this.followLiveScroll();
            const e = this.documentLiveScroll;
            if (e != null) this.reportLiveScroll(e, false);
        },

        followLiveScroll() {
            const e = this.documentLiveScroll;
            if (e != null) this.reportLiveScrollStep(e, false);
        },
    });
}
