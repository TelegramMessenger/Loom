export class LoomGlassTierChoice {
    static join(index) { return { $: 'join', _0: index }; }
    static make = Object.freeze({ $: 'make' });
    static refuse = Object.freeze({ $: 'refuse' });

    static limit = 3;

    static equals(a, b) { return a.$ === b.$ && (a.$ !== 'join' || a._0 === b._0); }

    static next(blends, tiers, limit, hasRoom, takes = () => true, isCovered) {
        if (blends) return tiers > 0 ? LoomGlassTierChoice.join(0) : LoomGlassTierChoice.make;
        let above = 0;
        for (let i = tiers - 1; i >= 0; i--) if (!hasRoom(i)) { above = i + 1; break; }
        let free = null;
        for (let i = above; i < tiers; i++) if (takes(i)) { free = i; break; }
        if ((free === null && tiers >= limit) || isCovered()) return LoomGlassTierChoice.refuse;
        return free !== null ? LoomGlassTierChoice.join(free) : LoomGlassTierChoice.make;
    }

    static hasRoom(frame, members, spacing, placed) {
        const gap = spacing + 0.5;
        for (const member of members) {
            const other = placed(member);
            if (!other.isNull && other.insetBy(-gap, -gap).intersects(frame)) return false;
        }
        return true;
    }
}

export class LoomGlassTiers {
    constructor() {
        this.tiers = [];
        this.frames = [];
        this.content = [];
    }

    clone() {
        const c = new LoomGlassTiers();
        c.tiers = this.tiers.map(t => t.slice());
        c.frames = this.frames.map(f => f.slice());
        c.content = this.content.slice();
        return c;
    }

    cover(frame) {
        if (!frame.isEmpty) this.content.push(frame);
    }

    add(member, frame, capacity, sharesPass) {
        const choice = LoomGlassTierChoice.next(false, this.tiers.length, LoomGlassTierChoice.limit,
            index => LoomGlassTierChoice.hasRoom(frame, this.frames[index], 0, f => f),
            index => this.frames[index].length < capacity && sharesPass(this.tiers[index][0]),
            () => this.content.some(c => c.minX < frame.maxX && frame.minX < c.maxX && c.minY < frame.maxY && frame.minY < c.maxY));
        switch (choice.$) {
            case 'refuse':
                this.cover(frame);
                return false;
            case 'join':
                this.tiers[choice._0].push(member);
                this.frames[choice._0].push(frame);
                break;
            case 'make':
                this.tiers.push([member]);
                this.frames.push([frame]);
                break;
        }
        return true;
    }
}
