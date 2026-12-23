const Move = Object.freeze({
    below(_0) { return { $: 'below', _0 }; },
    top: Object.freeze({ $: 'top' }),
});

export class LoomScrollPlane {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }

    static media = new LoomScrollPlane('media', 0);
    static overlay = new LoomScrollPlane('overlay', 1);
    static raised = new LoomScrollPlane('raised', 2);
    static above = new LoomScrollPlane('above', 3);

    static Move = Move;

    static ceiling(plane, planes) {
        const i = planes.findIndex(p => p === LoomScrollPlane.above || (plane === LoomScrollPlane.raised && p === LoomScrollPlane.overlay));
        return i < 0 ? null : i;
    }

    static move$_$in(plane, planes) {
        const index = planes.indexOf(plane);
        if (index < 0) return null;
        return LoomScrollPlane.move$from$below$count(index, LoomScrollPlane.ceiling(plane, planes), planes.length);
    }

    static move$from$below$count(index, ceiling, count) {
        if (ceiling === null) return index === count - 1 ? null : Move.top;
        return index === ceiling - 1 ? null : Move.below(ceiling);
    }

    static restack(planesIn) {
        const planes = planesIn.slice();
        const moves = [];
        for (const plane of [LoomScrollPlane.overlay, LoomScrollPlane.raised]) {
            const index = planes.indexOf(plane);
            if (index < 0) continue;
            const move = LoomScrollPlane.move$_$in(plane, planes);
            if (move === null) continue;
            moves.push({ from: index, move });
            planes.splice(index, 1);
            switch (move.$) {
                case 'below': planes.splice(index < move._0 ? move._0 - 1 : move._0, 0, plane); break;
                case 'top': planes.push(plane); break;
            }
        }
        return moves;
    }
}
