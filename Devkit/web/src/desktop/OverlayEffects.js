import { CGRect, CGSize } from '../core/geometry.js';
import { Value } from '../core/Value.js';
import { LoomOverlayOptions } from '../core/OverlayOptions.js';
import { OverlayEffectPlan } from '../core/OverlayEffectPlan.js';
import { LoomLibraries } from '../core/Library.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { LoomImagePlacement } from '../core/ImagePlacement.js';
import { Screen } from './Screen.js';
import { H, u32, u32Result } from './host.js';

const Picture = Object.freeze({
    missing: Object.freeze({ $: 'missing' }),
    loading: Object.freeze({ $: 'loading' }),
    drawn: length => ({ $: 'drawn', length }),
});

class Request {
    constructor(name, from, target, options, then) {
        this.name = name;
        this.from = from;
        this.target = target;
        this.options = options;
        this.then = then;
    }
}

class Running {
    constructor(name, plan, then, start = null) {
        this.name = name;
        this.plan = plan;
        this.then = then;
        this.start = start;
    }
    clone() { return new Running(this.name, this.plan, this.then, this.start); }
}

export class OverlayEffects {
    static Picture = Picture;

    constructor() {
        this.requests = [];
        this.running = [];
        this.finished = [];
    }

    get count() { return this.running.length; }

    install(libraries, document) {
        this.requests = [];
        this.running = [];
        this.finished = [];
        const names = ['effects.play', 'effects.fly'].filter(name => document.functions.includes(name));
        if (names.length === 0) return libraries;
        const result = new LoomLibraries().merged(libraries);
        for (const name of names) {
            const flies = name === 'effects.fly';
            result.implementAction(name, (args, call) => {
                const target = args.length >= (flies ? 3 : 2) ? args[flies ? 2 : 1].asString : null;
                if (target === null) return;
                const options = new LoomOverlayOptions(args.length > (flies ? 3 : 2) ? args[flies ? 3 : 2] : Value.null), send = call.send;
                const then = options.then != null ? (n => () => send(n, []))(options.then) : () => {};
                this.requests.push(new Request(args[0].asString ?? '', flies ? args[1] : null, target, options, then));
                H.loom_host_redraw();
            });
        }
        return result;
    }

    start(limit, rightToLeft, still, rect) {
        if (this.requests.length === 0) return;
        for (const request of this.requests) {
            const plan = OverlayEffects.plan(request, rightToLeft, still, rect);
            if (plan === null || !(this.running.length < limit)) {
                this.finished.push(request.then);
                continue;
            }
            this.running.push(new Running(request.name, plan, request.then));
        }
        this.requests = [];
    }

    static plan(request, rightToLeft, still, rect) {
        const from = request.from;
        if (from === null) {
            const target = rect(request.target);
            return target === null ? null : OverlayEffectPlan.play(target, request.options, rightToLeft);
        }
        if (still) return null;
        const name = from.asString;
        const start = name !== null ? rect(name) : LoomOverlayOptions.rect(from);
        if (start == null) return null;
        const target = rect(request.target);
        if (target === null) return null;
        return OverlayEffectPlan.fly(start, target, request.options);
    }

    draw(time, picture) {
        let wake = null;
        const kept = [];
        for (const original of this.running) {
            const effect = original.clone();
            const elapsed = Math.max(0, time - (effect.start ?? time)), duration = effect.plan.duration, flies = effect.plan.flight != null;
            const shown = effect.start === null || elapsed < duration ? picture(effect.name, effect.plan.frame$at(elapsed), elapsed) : Picture.missing;
            if (shown.$ === 'loading') {
                kept.push(effect);
            } else if (shown.$ === 'drawn' && (flies || (shown.length !== null ? elapsed < shown.length : true))) {
                const left = flies || shown.length !== null ? 1.0 / 60 : duration - elapsed;
                wake = Math.min(wake ?? left, left);
                effect.start = effect.start ?? time;
                kept.push(effect);
            } else {
                this.finished.push(effect.then);
            }
        }
        this.running = kept;
        return wake;
    }

    takeFinished() {
        if (this.finished.length === 0) return [];
        const out = this.finished;
        this.finished = [];
        return out;
    }
}

export function install() {
    Object.assign(Painter.prototype, {
        overlay(name, c, rect, elapsed) {
            if (this.art != null && this.art(name, c, rect) === true) return Picture.drawn(null);
            const art = name === '' ? null : this.images.art(name);
            if (art == null) return Picture.missing;
            if (art.$ !== 'bitmap') {
                this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(name, c, rect, new Radii(), 'fit', this.palette.ink$_$_(null, 'text'), null);
                return Picture.drawn(null);
            }
            const id = art._0;
            switch (u32Result(H.loom_image_state(u32(id)))) {
                case 0: return Picture.loading;
                case 1: {
                    const size = new CGSize(u32Result(H.loom_image_width(u32(id))), u32Result(H.loom_image_height(u32(id))));
                    c.image(id, rect, LoomImagePlacement.fit.rect(size, rect), new Radii(), elapsed, null);
                    return Picture.drawn(u32Result(H.loom_image_frame_count(u32(id))) > 1 ? Number(H.loom_image_duration(u32(id))) : null);
                }
                default: return Picture.missing;
            }
        },
    });

    Object.assign(Screen.prototype, {
        elementFrame(id) {
            const root = this.runtime.root;
            let found = root.style.id === id ? root : null;
            root.forEachDescendant(e => { if (found === null && e.style.id === id) found = e; });
            if (found === null) return null;
            for (let e = found; e != null; e = e.parent) if (e.style.hidden) return null;
            return this.window(found).bounds(new CGRect(0, 0, found.frame.size.width, found.frame.size.height));
        },
    });
}
