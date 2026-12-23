const smax = (x, y) => (y >= x ? y : x);

export class LoomWeakSet {
    constructor() {
        this.boxes = new Map();
        this.limit = 16;
    }

    clone() {
        const s = new LoomWeakSet();
        s.boxes = new Map(this.boxes);
        s.limit = this.limit;
        return s;
    }

    get live() { return [...this.boxes.values()].filter(m => m != null); }

    insert(member) {
        if (this.boxes.size >= this.limit) {
            this.boxes = new Map([...this.boxes].filter(([, m]) => m != null));
            this.limit = smax(16, this.boxes.size * 2);
        }
        this.boxes.set(member, member);
    }

    remove(member) { this.boxes.delete(member); }

    contains(member) { return this.boxes.get(member) === member; }
}
