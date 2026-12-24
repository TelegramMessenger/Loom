import { DispatchQueue, DispatchTime, DispatchWorkItem } from './dispatch.js';

export const ChartLegendPressTarget = Object.freeze({
    protocol: 'ChartLegendPressTarget',
    requirements: Object.freeze(['series', 'hitChip', 'toggle', 'solo']),
});

export class ChartLegendPress {
    static get soloDelay() { return 0.4; }

    constructor(index, seriesID, windowPoint, find, choose) {
        this.index = index;
        this.seriesID = seriesID;
        this.find = find;
        this.choose = choose;
        this.windowPoint = windowPoint;
        this.soloed = false;
        this.cancelWait = () => {};
    }

    static init$on$at$windowPoint$find$choose(legend, point, windowPoint, find, choose) {
        const index = legend.hitChip(point);
        if (index == null || !(index >= 0 && index < legend.series.length)) return null;
        return new ChartLegendPress(index, legend.series[index].id, windowPoint, find, choose);
    }

    waitForSolo(schedule = ChartLegendPress.wait) {
        this.cancelWait = schedule(ChartLegendPress.soloDelay, () => this.solo());
    }

    static wait(delay, work) {
        const item = new DispatchWorkItem(work);
        DispatchQueue.main.asyncAfter(DispatchTime.now() + delay, item);
        return () => item.cancel();
    }

    cancel() {
        this.cancelWait();
    }

    move(windowPoint) {
        this.windowPoint = windowPoint;
        if (this.target() === null) this.cancel();
    }

    release(windowPoint) {
        this.cancel();
        this.windowPoint = windowPoint;
        if (this.soloed) return;
        const ids = this.target()?.toggle(this.index) ?? null;
        if (ids !== null) this.choose(ids);
    }

    solo() {
        this.soloed = true;
        const ids = this.target()?.solo(this.index) ?? null;
        if (ids !== null) this.choose(ids);
    }

    target() {
        const place = this.find(this.windowPoint);
        if (place == null) return null;
        const { legend, point } = place;
        if (!(this.index >= 0 && this.index < legend.series.length) || legend.series[this.index].id !== this.seriesID) return null;
        return legend.hitChip(point) === this.index ? legend : null;
    }
}
