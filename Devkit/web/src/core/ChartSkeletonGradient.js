export class ChartSkeletonGradient {
    constructor(phase) {
        this.phase = phase;
    }

    stops(rect, width) {
        const from = rect.minX / width;
        const to = rect.maxX / width;
        if (!(Number.isFinite(from) && Number.isFinite(to) && from < to)) return [];
        const stop = (location) => {
            const x = (location * width) / width;
            return { position: (location - from) / (to - from), intensity: Math.max(0, 1 - Math.abs(x - this.phase) * 2) };
        };
        const stops = [stop(from)];
        for (const bend of [this.phase - 0.5, this.phase, this.phase + 0.5]) {
            if (bend > from && bend < to) stops.push(stop(bend));
        }
        stops.push(stop(to));
        return stops;
    }
}
