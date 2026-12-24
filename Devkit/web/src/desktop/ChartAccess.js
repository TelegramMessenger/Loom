import { rounded } from '../core/swift.js';
import { NodeKind } from '../core/Document.js';
import { ChartAccessibility } from '../core/ChartAccessibility.js';
import { ChartPreviewInteraction } from '../core/ChartPreviewInteraction.js';
import { ChartState, ChartLegend } from './Charts.js';
import { Screen } from './Screen.js';

export const ChartStep = Object.freeze({
    period: period => ({ $: 'period', _0: period }),
    page: offset => ({ $: 'page', _0: offset }),
    series: index => ({ $: 'series', _0: index }),
});

export function install() {
    ChartAccessibility.init$_ = function (e) {
        switch (e.kind) {
            case NodeKind.chartPreview: return ChartAccessibility.init$range(ChartState.of(e).range);
            case NodeKind.chartLegend: {
                const legend = ChartLegend.of(e).state;
                return ChartAccessibility.init$series$visible(legend.series, legend.visibleMask);
            }
            default: {
                const chart = ChartState.of(e);
                return ChartAccessibility.init$options$type$seriesCount(chart.options, chart.shownType, chart.data.series.length);
            }
        }
    };

    Object.assign(ChartState.prototype, {
        range$after(step) {
            const range = this.range;
            switch (step.$) {
                case 'period': return step._0.range(range, this.options.minRange);
                case 'page': {
                    const pages = rounded(1 / (range.upperBound - range.lowerBound));
                    return ChartPreviewInteraction.adjacentPage(range, step._0, pages);
                }
                case 'series': return null;
            }
            return null;
        },
    });

    Object.assign(Screen.prototype, {
        chartSteps(e) {
            if (e.style.disabled) return [];
            const localized = (key, fallback) => {
                const text = this.runtime.environment?.localized(key) ?? key;
                return text === key ? fallback : text;
            };
            switch (e.kind) {
                case NodeKind.chartPreview:
                    if (ChartState.of(e).zoom !== null) {
                        return [{ name: localized('VoiceOver.Common.Previous', 'Previous'), step: ChartStep.page(-1) },
                            { name: localized('VoiceOver.Common.Next', 'Next'), step: ChartStep.page(1) }];
                    }
                    return ChartAccessibility.Period.allCases.map(period => ({ name: period.name, step: ChartStep.period(period) }));
                case NodeKind.chartLegend:
                    return ChartLegend.of(e).state.series.map((series, offset) => ({ name: series.name, step: ChartStep.series(offset) }));
                default: return [];
            }
        },
    });
}
