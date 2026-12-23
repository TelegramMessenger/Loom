import { CGRect } from '../core/geometry.js';
import { ColorRef } from '../core/Style.js';
import { LoomLinearGeometry, LoomLinearOptions, LoomLinearPlayback } from '../core/LinearProgress.js';
import { Radii } from './Canvas.js';
import { Painter } from './Painter.js';
import { SeekBar } from './SeekBar.js';

class Shown {
    constructor(container, fetching, ranges, preview, progress, scrubber, wait) {
        this.container = container;
        this.fetching = fetching;
        this.ranges = ranges;
        this.preview = preview;
        this.progress = progress;
        this.scrubber = scrubber;
        this.wait = wait;
    }
}

export class LinearBar {
    static Shown = Shown;

    constructor() {
        this.run = new LoomLinearPlayback();
        this.stamp = null;
        this.geometry = new LoomLinearGeometry();
        this.playback = null;
        this.shown = null;
    }

    static value(s) {
        const span = s.maxValue - s.minValue;
        return span > 0 ? Math.max(0, Math.min(1, (s.value - s.minValue) / span)) : 0;
    }

    show(e, scrubbed, bounds, scale, visible, time, size) {
        if (this.stamp !== e.styleStamp) {
            this.stamp = e.styleStamp;
            this.geometry = SeekBar.geometry(e);
            this.playback = LoomLinearOptions.playback(e.style.playback);
        }
        const geometry = this.geometry;
        const c = geometry.container(bounds, scale), value = scrubbed ?? LinearBar.value(e.style);
        const progress = geometry.progress(value, c, scale).clone();
        let wait = null, played = null;
        if (this.playback !== null && scrubbed === null) {
            this.run.apply(this.playback, time, 0, CGRect.zero, this.run.isRunning(time));
            const fraction = this.run.fraction(time);
            played = fraction;
            progress.size.width = LoomLinearGeometry.floor(c.width * fraction, scale);
            if (visible) wait = this.run.wait(time, c.width * scale);
        } else {
            this.run = new LoomLinearPlayback();
        }
        const preview = geometry.preview(value, c, scale);
        let knob = null;
        if (geometry.options.scrubber.length !== 0) {
            const known = size(geometry.options.scrubber);
            if (known != null) {
                const frame = geometry.scrubber(known, progress.width, c, bounds, scale).clone();
                if (played !== null) frame.origin.x = c.minX + c.width * played - known.width / 2;
                knob = frame;
            }
        }
        const made = new Shown(c, geometry.fetching(c, scale), geometry.visibleRanges(value).map(range => geometry.frame(range, c, scale)),
            preview === null || preview.hidden ? null : preview.frame, progress, knob, wait);
        this.shown = made;
        return made;
    }
}

const painterMembers = {
    linear(e, look, c, bounds, visible) {
        const bar = look.linear ?? new LinearBar(), s = e.style, palette = this.palette;
        look.linear = bar;
        const scrub = this.scrub;
        const shown = bar.show(e, scrub !== null && scrub.element === e ? scrub.fraction : null, bounds, this.scale,
            !c.t.area(bounds).shared(visible).isEmpty, this.media, name => this.images.size(name));
        const options = bar.geometry.options, track = shown.container, radius = bar.geometry.radius;
        const loaded = palette.ink$_$_(ColorRef.init$_(options.fetchingColor), 'disabledTrack'), corners = Radii.init$_(radius).clamped(track.size);
        c.clipping(track, corners, inner => {
            const fill = (rect, radius, ink) => {
                inner.fill$_$_$_$gradient$border$borderInk$dash(rect.offsetBy(track.minX, track.minY), Radii.init$_(radius).clamped(rect.size), ink);
            };
            inner.fill$_$_$_$gradient$border$borderInk$dash(track, corners, palette.ink$_(s.background));
            fill(shown.fetching, radius, loaded);
            for (const range of shown.ranges) fill(range, radius, loaded);
            if (shown.preview !== null) fill(shown.preview, 0, palette.ink$_(ColorRef.init$_(options.previewColor)));
            fill(shown.progress, bar.geometry.progressRadius, palette.ink$_$_(s.tint, 'accent'));
        });
        if (shown.scrubber !== null) {
            this.draw$_$_$_$_$mode$current$tint$blur$gray$sampling(options.scrubber, c, shown.scrubber, new Radii(), 'stretch', palette.ink$_$_(e.effectiveForeground, 'text'), null);
        }
        if (shown.wait !== null) this.again(shown.wait);
    },
};

export function install() {
    Object.assign(Painter.prototype, painterMembers);
}
