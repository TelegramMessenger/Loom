import { LoomSlideMotion } from '../core/SlideMotion.js';
import { H } from './host.js';
import { Screen } from './Screen.js';

function stripLimit(e) { return Math.max(0, e.contentSize.width - e.frame.width); }

function setScrollX(e, v) {
    const o = e.scrollOffset.clone();
    o.x = v;
    e.scrollOffset = o;
}

export class Slide {
    constructor(strip, from, time) {
        this.view = strip.link;
        this.place = strip.scrollOffset.x;
        this.start = time;
        this.curve = LoomSlideMotion.curve(LoomSlideMotion.duration(strip.isPager));
        this.distance = Math.min(Math.max(0, from), stripLimit(strip)) - strip.scrollOffset.x;
    }

    get strip() { return this.view.element ?? null; }
    get moves() { return this.distance !== 0; }

    offset(time) {
        return time - this.start < this.curve.duration ? this.target + this.distance * (1 - this.curve.progress(time - this.start)) : null;
    }

    move(offset) {
        const strip = this.strip;
        if (strip === null) return;
        setScrollX(strip, Math.min(Math.max(0, offset ?? this.target), stripLimit(strip)));
        if (!strip.isPager) return;
        strip.pagerOffset = strip.pagerOffset$showing(strip.scrollOffset.x);
    }

    get target() {
        const strip = this.strip;
        if (strip === null || !strip.isPager) return this.place;
        return strip.pagerRest;
    }
}

export function install() {
    Object.assign(Screen.prototype, {
        startSlides(time) {
            let started = false;
            for (const link of this.painter.strips) {
                const strip = link.element ?? null;
                if (strip === null) continue;
                const from = strip.takeRevealAnimation();
                if (from == null) continue;
                const slide = new Slide(strip, from, time);
                this.slides.set(strip, slide);
                if (this.reducesMotion || !slide.moves) this.land(strip); else slide.move(slide.offset(time));
                started = true;
            }
            return started;
        },

        stepSlides(time) {
            for (const [id, slide] of this.slides) {
                const strip = slide.strip;
                if (strip === null || !Number.isNaN(strip.revealAnimationFrom)) {
                    this.slides.delete(id);
                    continue;
                }
                const offset = this.fieldIsVisible(strip) ? slide.offset(time) : null;
                if (offset !== null) slide.move(offset); else this.land(strip);
            }
        },

        land(strip) {
            const slide = this.slides.get(strip);
            if (slide === undefined) return;
            this.slides.delete(strip);
            slide.move(null);
            this.landed = true;
            H.loom_host_redraw();
        },
    });
}
