import { CGRect } from './geometry.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomSegmentIcons {
    static entrance = 0.2;
    static exit = 0.25;
    static smallest = 0.01;

    static reuse(current, wanted) {
        const unused = current.map((_, i) => i);
        const kept = wanted.map(name => {
            const place = unused.findIndex(i => current[i] === name);
            if (place < 0) return null;
            return unused.splice(place, 1)[0];
        });
        return { kept, unused };
    }
}

class Pose {
    constructor(name, frame, opacity) {
        this.name = name;
        this.frame = frame;
        this.opacity = opacity;
    }
    equals(o) { return o instanceof Pose && this.name === o.name && this.frame.equals(o.frame) && this.opacity === o.opacity; }
}

class Icon {
    constructor(name, frame = CGRect.zero, waits = false, since = null, isShown = false) {
        this.name = name;
        this.frame = frame;
        this.waits = waits;
        this.since = since;
        this.isShown = isShown;
    }
    clone() { return new Icon(this.name, this.frame.clone(), this.waits, this.since, this.isShown); }
}

export class LoomSegmentIconStrip {
    static Pose = Pose;

    constructor() {
        this.icons = [];
        this.leaving = [];
    }

    clone() {
        const s = new LoomSegmentIconStrip();
        s.icons = this.icons.map(i => i.clone());
        s.leaving = this.leaving.map(i => i.clone());
        return s;
    }

    get names() { return this.icons.map(i => i.name); }

    update(wanted, animated, time) {
        const icons = this.icons;
        if (icons.length === wanted.length && icons.every((icon, i) => icon.name === wanted[i])) return;
        const { kept, unused } = LoomSegmentIcons.reuse(this.names, wanted);
        if (animated) {
            for (const i of unused) {
                const icon = icons[i];
                if (icon.isShown) this.leaving.push(new Icon(icon.name, icon.frame.clone(), false, time));
            }
        }
        this.icons = wanted.map((name, i) => {
            const place = kept[i];
            return place !== null ? icons[place].clone() : new Icon(name, CGRect.zero, animated);
        });
    }

    poses(time, isReady, frame) {
        const poses = [];
        let moves = false;
        this.leaving = this.leaving.filter(icon => !(icon.since !== null ? time - icon.since >= LoomSegmentIcons.exit : true));
        for (const icon of this.leaving) {
            poses.push(LoomSegmentIconStrip.pose(icon, 1 - (time - (icon.since ?? time)) / LoomSegmentIcons.exit));
            moves = true;
        }
        for (let index = 0; index < this.icons.length; index++) {
            const icon = this.icons[index];
            icon.frame = frame(index);
            if (!icon.isShown && isReady(icon.name)) {
                icon.isShown = true;
                if (icon.waits) icon.since = time;
            }
            let progress = icon.waits && !icon.isShown ? 0 : 1.0;
            if (icon.since !== null) {
                progress = (time - icon.since) / LoomSegmentIcons.entrance;
                if (progress >= 1) icon.since = null; else moves = true;
            }
            poses.push(LoomSegmentIconStrip.pose(icon, progress));
        }
        return { icons: poses, moves };
    }

    static pose(icon, progressIn) {
        const progress = smin(1, smax(0, progressIn));
        const scale = LoomSegmentIcons.smallest + (1 - LoomSegmentIcons.smallest) * progress;
        if (!(progress < 1)) return new Pose(icon.name, icon.frame.clone(), 1);
        const frame = icon.frame.insetBy(icon.frame.width * (1 - scale) / 2, icon.frame.height * (1 - scale) / 2);
        return new Pose(icon.name, frame, progress);
    }
}
