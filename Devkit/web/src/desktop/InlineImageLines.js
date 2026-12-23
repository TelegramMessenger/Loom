import { Range } from '../core/swift.js';

export class Mark {
    constructor(start, end, link = null, image = null, height = null, spoiler = false, shown = 1.0) {
        this.start = start;
        this.end = end;
        this.link = link;
        this.image = image;
        this.height = height;
        this.spoiler = spoiler;
        this.shown = shown;
    }

    clone() { return new Mark(this.start, this.end, this.link, this.image, this.height, this.spoiler, this.shown); }

    equals(o) {
        return o instanceof Mark && o.start === this.start && o.end === this.end && o.link === this.link && o.image === this.image
            && o.height === this.height && o.spoiler === this.spoiler && o.shown === this.shown;
    }

    static imageFragments(marks, lines, bounds, visit) {
        let line = 0, cached = null;
        for (const mark of marks) {
            const image = mark.image;
            if (image == null || !(mark.shown > 0) || !(mark.start < mark.end)) continue;
            while (line < lines) {
                const r = cached ?? bounds(line);
                cached = r;
                if (r.lowerBound >= mark.end) break;
                const a = Math.max(mark.start, r.lowerBound), b = Math.min(mark.end, r.upperBound);
                if (a < b) {
                    visit(image, line, new Range(a, b), r.upperBound, mark.shown, mark.height);
                    break;
                }
                line += 1;
                cached = null;
            }
            if (line === lines) return;
        }
    }
}
