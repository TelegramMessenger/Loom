import { ChartVisibility } from './ChartTypes.js';
import { ChartLegendLayout } from './ChartLegendLayout.js';

export class ChartVisibilityLegendChange {
    static invalidIndex = Object.freeze({ $: 'invalidIndex' });
    static lastVisible = Object.freeze({ $: 'lastVisible' });
    static selected(mask, ids) { return { $: 'selected', mask, ids }; }
    static equals(a, b) {
        if (a.$ !== b.$) return false;
        if (a.$ !== 'selected') return true;
        return a.mask.length === b.mask.length && a.mask.every((m, i) => m === b.mask[i])
            && a.ids.length === b.ids.length && a.ids.every((id, i) => id === b.ids[i]);
    }
}

function legendChange(index, solo, series, mask) {
    if (!(series.length === mask.length && index >= 0 && index < series.length)) return ChartVisibilityLegendChange.invalidIndex;
    const only = mask[index] && !mask.some((m, i) => i !== index && m);
    let next;
    if (solo) {
        next = series.map((_, i) => only || i === index);
    } else {
        if (only) return ChartVisibilityLegendChange.lastVisible;
        next = mask.slice();
        next[index] = !next[index];
    }
    return ChartVisibilityLegendChange.selected(next, ChartVisibility.visibleIds(series, next));
}

function hit(point, frames) {
    const i = frames.findIndex(f => f.contains(point));
    return i < 0 ? null : i;
}

export function install() {
    ChartVisibility.LegendChange = ChartVisibilityLegendChange;
    ChartVisibility.legendChange = legendChange;
    ChartLegendLayout.hit = hit;
}
