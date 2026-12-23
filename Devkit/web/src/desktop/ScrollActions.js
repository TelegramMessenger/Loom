import { NodeKind } from '../core/Document.js';
import { LoomLibraries } from '../core/Library.js';
import { LoomScrollRequest, LoomScrollTargeting } from '../core/ScrollRequest.js';
import { LoomSlideMotion } from '../core/SlideMotion.js';
import { LoomRevealMotion } from '../core/RevealMotion.js';
import { LoomScrollNavigationPlan } from '../core/ScrollNavigationPlan.js';
import { ScrollAxis, ScrollStep } from './ScrollRouter.js';
import { H } from './host.js';

class Motion {
    constructor(scroll, target, request, displacement, to, start) {
        this.scroll = scroll;
        this.target = target;
        this.request = request;
        this.displacement = displacement;
        this.to = to;
        this.start = start;
    }
}

export class ScrollActions {
    constructor() {
        this.motions = new Map();
        this.requests = [];
    }

    install(libraries, document) {
        const actions = new Map([
            ['scroll.to', args => LoomScrollRequest.parseScrollTo(args)],
            ['scroll.by', args => LoomScrollRequest.parseScrollBy(args)],
            ['scroll.toOffset', args => LoomScrollRequest.parseScrollToOffset(args)],
            ['scroll.reveal', args => LoomScrollRequest.parseScrollReveal(args)],
        ]);
        if (!document.functions.some(name => actions.has(name))) return libraries;
        const result = new LoomLibraries().merged(libraries);
        for (const [name, parse] of actions) {
            if (!document.functions.includes(name)) continue;
            result.implementAction(name, (args, _call) => {
                const request = parse(args);
                if (request === null) return;
                this.requests.push(request);
                H.loom_host_redraw();
            });
        }
        return result;
    }

    get keptTargets() { return [...this.motions.values()].map(m => m.target).filter(t => t != null); }

    cancel(scroll) { this.motions.delete(scroll); }

    update(screen, session, size, time) {
        if (this.requests.length === 0 && this.motions.size === 0) return false;
        const pending = this.requests;
        this.requests = [];
        const kept = session.keptElements.slice();
        try {
            for (const request of pending) {
                const target = this.find(request.id, session, size);
                if (target === null) continue;
                let hidden = false;
                for (let x = target; x != null; x = x.parent) if (x.style.hidden) hidden = true;
                if (hidden) continue;
                if (target.hiddenPage != null) {
                    session.keptElements.push(target);
                    this.layOut(target, session, size);
                }
                const destination = request.destination$from$goal(target, this.goal(target));
                if (destination == null || !Number.isFinite(destination.offset)) continue;
                const scroll = destination.scroll;
                screen.endGlide();
                this.cancel(scroll);
                const current = this.position(scroll), end = this.clamp(scroll, destination.offset);
                const animates = request.animated && !screen.reducesMotion && !scroll.isPager && current !== end && screen.fieldIsVisible(target);
                let from = current, to = end;
                if (!animates || scroll.kind === NodeKind.scroll) {
                    this.move(screen, scroll, end);
                    this.settle(request, target, scroll, screen, session, size);
                    if (!animates) continue;
                    to = this.position(scroll);
                    from = this.start(scroll, current, to, time);
                    this.move(screen, scroll, from);
                    session.layout(size);
                }
                this.motions.set(scroll, new Motion(scroll, target, request, from - to, to, time));
            }
            let needsLayout = false;
            for (const [id, motion] of [...this.motions]) {
                const scroll = motion.scroll, target = motion.target;
                if (scroll == null || target == null || target.style.id !== motion.request.id || !screen.fieldIsVisible(target)) {
                    this.motions.delete(id);
                    continue;
                }
                const curve = scroll.kind === NodeKind.hscroll ? LoomSlideMotion.curve(LoomRevealMotion.duration) : LoomScrollNavigationPlan.spring(LoomRevealMotion.duration);
                const progress = screen.reducesMotion ? 1 : curve.progress(time - motion.start);
                motion.to = this.revisedOffset(motion.request, target, scroll) ?? motion.to;
                this.move(screen, scroll, this.clamp(scroll, motion.to + motion.displacement * (1 - progress)));
                if (progress === 1) {
                    this.motions.delete(id);
                    this.settle(motion.request, target, scroll, screen, session, size);
                } else {
                    this.motions.set(id, motion);
                    needsLayout = true;
                }
            }
            if (needsLayout) session.layout(size);
            return this.motions.size !== 0;
        } finally {
            session.keptElements = kept;
        }
    }

    revisedOffset(request, target, scroll) {
        switch (request.target.$) {
            case 'offset': case 'by': return null;
            case 'anchor': case 'reveal': {
                const destination = request.destination$from$goal(target);
                if (destination == null || destination.scroll !== scroll || !Number.isFinite(destination.offset)) return null;
                return this.clamp(scroll, destination.offset);
            }
        }
        return null;
    }

    settle(request, target, scroll, screen, session, size) {
        session.keptElements.push(target);
        this.layOut(target, session, size);
        for (let i = 0; i < 3; i++) {
            const end = this.revisedOffset(request, target, scroll);
            if (end === null || !(Math.abs(end - this.position(scroll)) > 0.5)) break;
            this.move(screen, scroll, end);
            this.layOut(target, session, size);
        }
    }

    layOut(target, session, size) {
        session.engine.layOutHiddenPages(target, () => { session.layout(size); });
    }

    find(id, session, size) {
        const root = session.runtime.root;
        if (root == null) return null;
        const match = node => {
            if (node.style.id === id) return node;
            for (const child of node.children) {
                if (!node.hostsChosenAlternative(child)) continue;
                const target = match(child);
                if (target !== null) return target;
            }
            return null;
        };
        const element = match(root);
        if (element !== null) return element;
        let row = null;
        let created;
        while ((created = session.runtime.realizeRow(id, row)) != null) {
            session.keptElements.push(created);
            session.layout(size);
            const found = match(root);
            if (found !== null) return found;
            row = created;
        }
        return null;
    }

    start(scroll, current, end, time) {
        const plan = LoomScrollNavigationPlan.plan(current, current, end, scroll.frame.height, scroll.maxScrollOffset, false, -current, LoomRevealMotion.duration, time);
        return -plan.startPosition(plan.far);
    }

    position(e) {
        return e.kind === NodeKind.hscroll ? e.scrollOffset.x : e.scrollOffset.y;
    }

    goal(scroll) {
        const motion = this.motions.get(scroll);
        if (motion === undefined || motion.scroll !== scroll) return null;
        const target = motion.target;
        if (target == null || target.style.id !== motion.request.id) return null;
        return this.revisedOffset(motion.request, target, scroll) ?? motion.to;
    }

    clamp(e, value) {
        return e.kind === NodeKind.hscroll
            ? LoomScrollTargeting.clampedOffset(value, e.contentSize.width, e.frame.width)
            : Math.min(e.maxScrollOffset, Math.max(0, value));
    }

    move(screen, scroll, value) {
        const step = new ScrollStep(scroll.style.id, scroll.kind === NodeKind.hscroll ? ScrollAxis.horizontal : ScrollAxis.vertical, value, value - this.position(scroll));
        screen.apply(step, scroll, true);
    }
}
