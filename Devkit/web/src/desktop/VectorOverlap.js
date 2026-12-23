const BLOCK = 32;

class Extent {
    constructor(r) {
        this.left = r.minX;
        this.right = r.maxX;
        this.top = r.minY;
        this.bottom = r.maxY;
    }

    get finite() { return Number.isFinite(this.left) && Number.isFinite(this.right) && Number.isFinite(this.top) && Number.isFinite(this.bottom); }

    misses(b) {
        return this.right < b.left || this.left > b.right || this.bottom < b.top || this.top > b.bottom;
    }

    include(b) {
        this.left = Math.min(this.left, b.left);
        this.right = Math.max(this.right, b.right);
        this.top = Math.min(this.top, b.top);
        this.bottom = Math.max(this.bottom, b.bottom);
    }
}

export class VectorPaintAreas {
    static block = BLOCK;

    constructor() {
        this.boxes = [];
        this.blocks = [];
        this.indexed = true;
    }

    intersectsPreviousOrAppend(box) {
        const hits = (from, to) => {
            for (let i = from; i < to; i++) if (box.intersects(this.boxes[i])) return true;
            return false;
        };
        if (this.blocks.length === 0 || !this.indexed) {
            if (hits(0, this.boxes.length)) return true;
        } else {
            const extent = new Extent(box);
            if (!extent.finite) {
                this.indexed = false;
                if (hits(0, this.boxes.length)) return true;
            } else {
                for (let i = 0; i < this.blocks.length; i++) {
                    if (this.blocks[i].misses(extent)) continue;
                    const start = i * BLOCK;
                    if (hits(start, start + BLOCK)) return true;
                }
                const pending = this.boxes.length - this.boxes.length % BLOCK;
                if (hits(pending, this.boxes.length)) return true;
            }
        }
        this.boxes.push(box);
        if (this.indexed && this.boxes.length % BLOCK === 0) this.finishBlock();
        return false;
    }

    finishBlock() {
        const start = this.boxes.length - BLOCK;
        const extent = new Extent(this.boxes[start]);
        if (!extent.finite) {
            this.indexed = false;
            return;
        }
        for (let i = start + 1; i < this.boxes.length; i++) {
            const b = new Extent(this.boxes[i]);
            if (!b.finite) {
                this.indexed = false;
                return;
            }
            extent.include(b);
        }
        this.blocks.push(extent);
    }
}
