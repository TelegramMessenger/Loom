export class GlassSegmentedSelection {
    constructor(selected) {
        this.applied = selected ?? null;
        this.released = null;
    }

    clone() {
        const c = new GlassSegmentedSelection(this.applied);
        c.released = this.released;
        return c;
    }

    release(index) { this.released = index; }
    forgetRelease() { this.released = null; }

    follow(selected, isPressed) {
        if (isPressed) return null;
        const result = selected !== (this.released ?? this.applied) ? { index: selected, animated: this.applied !== null } : null;
        this.released = null;
        this.applied = selected;
        return result;
    }
}
