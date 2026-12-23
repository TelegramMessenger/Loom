import { Foundation } from './StandardLibrary.js';

export class LoomSpokenHeadings {
    static find(controls, isText, label, text) {
        if (!(controls.length > 1)) return [];
        const candidates = [];
        controls.forEach((c, i) => { if (c > 0 && isText(c - 1)) candidates.push(i); });
        if (candidates.length === 0) return [];
        const labels = controls.map(c => label(c));
        const uses = new Map();
        for (const l of labels) if (l.length !== 0) uses.set(l, (uses.get(l) ?? 0) + 1);
        const out = [];
        for (const index of candidates) {
            if (!((uses.get(labels[index]) ?? 0) > 1)) continue;
            const title = text(controls[index] - 1);
            if (title === null || title === undefined || title.length === 0) continue;
            out.push({ control: controls[index], heading: title === title.toUpperCase() ? Foundation.capitalized(title) : title });
        }
        return out;
    }
}
