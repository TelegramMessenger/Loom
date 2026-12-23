import { Range, ClosedRange, idiv, rounded, toFixed, parseInt64 } from './swift.js';
import { ChartSeries } from './ChartData.js';
import {
    ChartType, ChartXFormat, ChartPoint, ChartBarBucket, ChartVerticalScale, ChartYTick, ChartXTick, ChartHitResult, ChartPieSlice,
} from './ChartTypes.js';
import { ChartPreviewInteraction } from './ChartPreviewInteraction.js';
import { Foundation } from './StandardLibrary.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

class StackExtrema {
    constructor() {
        this.low = Infinity;
        this.high = -Infinity;
        this.firstLow = 0;
        this.firstHigh = 0;
    }

    include(height, index) {
        if (height < this.low) {
            this.low = height;
            this.firstLow = index;
        }
        if (height > this.high) {
            this.high = height;
            this.firstHigh = index;
        }
    }
}

export class ChartMath {
    static visibleIndexWindow(x, range, bleed = 1, leadingInterval = 0) {
        const n = x.length;
        if (!(n > 0)) return new Range(0, 0);
        if (n === 1) return new Range(0, 1);
        const xMin = x[0] - leadingInterval;
        const xMax = x[n - 1];
        const span = xMax - xMin;
        if (span <= 0 || !Number.isFinite(span)) return new Range(0, n);
        const loX = xMin + range.lowerBound * span;
        const hiX = xMin + range.upperBound * span;
        const start = ChartMath.lowerBound(x, loX);
        const end = ChartMath.upperBound(x, hiX);
        const clampedLo = smax(0, smin(n - 1, start - bleed));
        const clampedHi = smax(clampedLo + 1, smin(n, end + bleed));
        return new Range(clampedLo, clampedHi);
    }

    static verticalScaleWindow(x, range, leadingInterval = 0) {
        if (x.length === 0) return new Range(0, 0);
        const first = x[0], last = x[x.length - 1];
        const start = first - leadingInterval;
        const span = last - start;
        const lower = start + range.lowerBound * span;
        const upper = start + range.upperBound * span;
        let lowerIndex;
        let upperIndex;
        if (leadingInterval > 0) {
            lowerIndex = ChartMath.lowerBound(x, lower);
            upperIndex = ChartMath.upperBound(x, upper);
        } else {
            const firstAtOrAfter = ChartMath.lowerBound(x, lower);
            const firstAfter = ChartMath.upperBound(x, upper);
            lowerIndex = firstAtOrAfter < x.length && x[firstAtOrAfter] === lower ? firstAtOrAfter : smax(0, firstAtOrAfter - 1);
            upperIndex = firstAfter > 0 && x[firstAfter - 1] === upper ? firstAfter - 1 : firstAfter;
        }
        const firstIndex = smin(x.length - 1, lowerIndex);
        const lastIndex = smax(firstIndex, smin(x.length - 1, upperIndex));
        return new Range(firstIndex, lastIndex + 1);
    }

    static lowerBound(sorted, target) {
        let lo = 0;
        let hi = sorted.length;
        while (lo < hi) {
            const mid = (lo + hi) >> 1;
            if (sorted[mid] < target) lo = mid + 1;
            else hi = mid;
        }
        return lo;
    }

    static upperBound(sorted, target) {
        let lo = 0;
        let hi = sorted.length;
        while (lo < hi) {
            const mid = (lo + hi) >> 1;
            if (sorted[mid] <= target) lo = mid + 1;
            else hi = mid;
        }
        return lo;
    }

    static visibleYRange(data, type, visible, weights = null, window, dualAxis) {
        if (!(!data.isEmpty && window.lowerBound < window.upperBound)) {
            return { left: new ClosedRange(0, 1), right: dualAxis ? new ClosedRange(0, 1) : null };
        }
        if (type === ChartType.percent) return { left: new ClosedRange(0, 100), right: null };
        if (type === ChartType.pie) return { left: new ClosedRange(0, 1), right: null };

        const series = data.series;
        const w = weights ?? series.map((_, i) => ((i < visible.length ? visible[i] : true) ? 1.0 : 0.0));

        if (type === ChartType.stackedBars || type === ChartType.stackedArea) {
            const activeIndices = [];
            for (let i = 0; i < series.length; i++) if (i < w.length && w[i] > 0.001) activeIndices.push(i);
            if (activeIndices.length === 1) {
                const only = activeIndices[0];
                const s = series[only];
                const weight = w[only];
                const mm = s.minMax(window);
                if (mm !== null) return { left: ChartMath.rangeFromZero(mm.max * weight), right: null };
                return { left: new ClosedRange(0, 1), right: null };
            }
            let maxSum = 0.0;
            const lo = smax(0, window.lowerBound);
            const hi = smin(data.count, window.upperBound);
            if (activeIndices.length !== 0) {
                const size = ChartSeries.blockSize;
                const useBounds = hi - lo >= size * 4 && activeIndices.every(si => series[si].blockMaxs.length > idiv(hi - 1, size));
                let i = lo;
                while (i < hi) {
                    let end;
                    if (useBounds) {
                        const block = idiv(i, size);
                        end = smin(hi, (block + 1) * size);
                        let bound = 0.0;
                        for (const si of activeIndices) {
                            const peak = series[si].blockMaxs[block];
                            if (peak > 0) bound += peak * w[si];
                            if (bound > maxSum) break;
                        }
                        if (bound <= maxSum) {
                            i = end;
                            continue;
                        }
                    } else {
                        end = hi;
                    }
                    while (i < end) {
                        let sum = 0.0;
                        for (const si of activeIndices) {
                            const v = series[si].values[i];
                            if (v > 0) sum += v * w[si];
                        }
                        if (sum > maxSum) maxSum = sum;
                        i += 1;
                    }
                }
            }
            return { left: ChartMath.rangeFromZero(maxSum), right: null };
        }

        if (type === ChartType.bars || (type === ChartType.step && !dualAxis)) {
            let maxVal = 0.0;
            for (let si = 0; si < series.length; si++) {
                if (!(si < w.length && w[si] > 0.001)) continue;
                const mm = series[si].minMax(window);
                if (mm !== null) maxVal = smax(maxVal, mm.max * w[si]);
            }
            return { left: ChartMath.rangeFromZero(maxVal), right: null };
        }

        if (dualAxis && series.length >= 2) {
            const r0 = series[0].minMax(window) ?? { min: 0, max: 1 };
            const r1 = series[1].minMax(window) ?? { min: 0, max: 1 };
            if (type === ChartType.step) {
                return { left: ChartMath.rangeFromZero(r0.max), right: ChartMath.rangeFromZero(r1.max) };
            }
            return { left: ChartMath.normalizeSpan(r0.min, r0.max), right: ChartMath.normalizeSpan(r1.min, r1.max) };
        }

        let loVal = Infinity;
        let hiVal = -Infinity;
        for (let si = 0; si < series.length; si++) {
            if (!(si < w.length && w[si] > 0.001)) continue;
            const mm = series[si].minMax(window);
            if (mm !== null) {
                if (mm.min < loVal) loVal = mm.min;
                if (mm.max > hiVal) hiVal = mm.max;
            }
        }
        if (!Number.isFinite(loVal) || !Number.isFinite(hiVal)) {
            return { left: new ClosedRange(0, 1), right: null };
        }
        if (type === ChartType.area && loVal > 0) loVal = 0;
        return { left: ChartMath.normalizeSpan(loVal, hiVal), right: null };
    }

    static rangeFromZero(top) {
        return new ClosedRange(0, top > 0 ? top : 1);
    }

    static normalizeSpan(lo, hi) {
        if (hi <= lo) {
            if (lo === 0) return new ClosedRange(0, 1);
            return lo < 0 ? new ClosedRange(lo * 2, 0) : new ClosedRange(0, hi * 2);
        }
        return new ClosedRange(lo, hi);
    }

    static pixelColumnSamples$x$y$window$lowerX$upperX$columns$into(x, y, window, lowerX, upperX, columns, indices) {
        indices.length = 0;
        const lo = smax(0, window.lowerBound);
        const hi = smin(smin(x.length, y.length), window.upperBound);
        if (!(lo < hi)) return;
        const span = upperX - lowerX;
        if (!(columns > 0 && span > 0 && Number.isFinite(span) && hi - lo > columns)) {
            for (let i = lo; i < hi; i++) indices.push(i);
            return;
        }

        const scale = columns / span;
        indices.push(lo);
        let column = -2;
        let minIndex = lo;
        let maxIndex = lo;
        let minimum = y[lo];
        let maximum = minimum;

        const appendExtrema = () => {
            const first = smin(minIndex, maxIndex);
            const last = smax(minIndex, maxIndex);
            if (indices[indices.length - 1] !== first) indices.push(first);
            if (last !== first) indices.push(last);
        };

        for (let i = lo; i < hi; i++) {
            const next = ChartMath.pixelColumn(x[i], lowerX, scale, columns);
            const value = y[i];
            if (next !== column) {
                if (column !== -2) appendExtrema();
                column = next;
                minIndex = i;
                maxIndex = i;
                minimum = value;
                maximum = value;
            } else if (value < minimum) {
                minIndex = i;
                minimum = value;
            } else if (value > maximum) {
                maxIndex = i;
                maximum = value;
            }
        }
        appendExtrema();
        if (indices[indices.length - 1] !== hi - 1) indices.push(hi - 1);
    }

    static pixelColumnRuns(x, window, lowerX, upperX, columns, runs) {
        runs.length = 0;
        const lo = smax(0, window.lowerBound);
        const hi = smin(x.length, window.upperBound);
        const span = upperX - lowerX;
        if (!(columns > 0 && span > 0 && Number.isFinite(span) && hi - lo > columns)) return;
        const scale = columns / span;
        let start = lo;
        let column = ChartMath.pixelColumn(x[lo], lowerX, scale, columns);
        for (let i = lo + 1; i < hi; i++) {
            const next = ChartMath.pixelColumn(x[i], lowerX, scale, columns);
            if (next !== column) {
                runs.push(new Range(start, i));
                start = i;
                column = next;
            }
        }
        runs.push(new Range(start, hi));
    }

    static pixelColumnSamples$y$runs$into(y, runs, indices) {
        indices.length = 0;
        if (runs.length === 0) return;
        const first = runs[0].lowerBound;
        const last = runs[runs.length - 1].upperBound;
        if (!(last <= y.length)) return;
        indices.push(first);
        for (const run of runs) {
            let minIndex = run.lowerBound;
            let maxIndex = run.lowerBound;
            let minimum = y[run.lowerBound];
            let maximum = minimum;
            if (!(run.lowerBound + 1 <= run.upperBound)) throw new Error('Loom fatal: Range requires lowerBound <= upperBound');
            for (let i = run.lowerBound + 1; i < run.upperBound; i++) {
                const value = y[i];
                if (value < minimum) {
                    minIndex = i;
                    minimum = value;
                } else if (value > maximum) {
                    maxIndex = i;
                    maximum = value;
                }
            }
            ChartMath.appendExtrema(minIndex, maxIndex, indices);
        }
        if (indices[indices.length - 1] !== last - 1) indices.push(last - 1);
    }

    static pixelColumn(x, lowerX, scale, columns) {
        const offset = (x - lowerX) * scale;
        if (Number.isNaN(offset)) return -1;
        return offset < 0 ? -1 : (offset >= columns ? columns : Math.trunc(offset));
    }

    static appendExtrema(a, b, indices) {
        const first = smin(a, b);
        const last = smax(a, b);
        if (indices[indices.length - 1] !== first) indices.push(first);
        if (last !== first) indices.push(last);
    }

    static decimateLine(x, y, window, maxBuckets) {
        const lo = smax(0, window.lowerBound);
        const hi = smin(smin(x.length, y.length), window.upperBound);
        if (!(hi > lo)) return [];
        const count = hi - lo;
        const buckets = smax(16, maxBuckets);
        if (buckets >= idiv(count + 1, 2)) {
            const all = [];
            for (let i = lo; i < hi; i++) all.push(new ChartPoint(x[i], y[i]));
            return all;
        }

        const out = [];
        const xStart = x[lo];
        const xEnd = x[hi - 1];
        const span = xEnd - xStart;
        const useXAxis = span > 0 && Number.isFinite(span);

        let i = lo;
        let currentBucket = -1;
        let firstIdx = lo;
        let minIdx = lo;
        let maxIdx = lo;
        let lastIdx = lo;
        let minVal = Infinity;
        let maxVal = -Infinity;

        const flushBucket = () => {
            if (!(currentBucket >= 0)) return;
            let i0 = firstIdx, i1 = minIdx, i2 = maxIdx;
            const i3 = lastIdx;
            if (i1 > i2) [i1, i2] = [i2, i1];
            out.push(new ChartPoint(x[i0], y[i0]));
            let prev = i0;
            if (i1 !== prev) {
                out.push(new ChartPoint(x[i1], y[i1]));
                prev = i1;
            }
            if (i2 !== prev) {
                out.push(new ChartPoint(x[i2], y[i2]));
                prev = i2;
            }
            if (i3 !== prev) {
                out.push(new ChartPoint(x[i3], y[i3]));
            }
        };

        while (i < hi) {
            let b;
            if (useXAxis) {
                const fraction = smax(0, smin(1, (x[i] - xStart) / span));
                b = smin(buckets - 1, Math.trunc(fraction * buckets));
            } else {
                b = idiv((i - lo) * buckets, count);
            }
            const v = y[i];
            if (b !== currentBucket) {
                flushBucket();
                currentBucket = b;
                firstIdx = i;
                minIdx = i;
                maxIdx = i;
                lastIdx = i;
                minVal = v;
                maxVal = v;
            } else {
                lastIdx = i;
                if (v < minVal) { minVal = v; minIdx = i; }
                if (v > maxVal) { maxVal = v; maxIdx = i; }
            }
            i += 1;
        }
        flushBucket();
        return out;
    }

    static decimateBars(x, series, weights, window, maxBuckets, stepInterval) {
        const lo = smax(0, window.lowerBound);
        const hi = smin(x.length, window.upperBound);
        const count = hi - lo;
        if (!(count > 0 && series.length !== 0)) return [];
        const buckets = smax(8, maxBuckets);
        const sCount = series.length;

        if (count <= buckets) {
            const out = [];
            let i = lo;
            while (i < hi) {
                const vals = new Array(sCount).fill(0);
                for (let s = 0; s < sCount; s++) {
                    const w = s < weights.length ? weights[s] : 1;
                    vals[s] = w > 0.001 ? smax(0, series[s].values[i]) * w : 0;
                }
                let bw;
                if (i > 0) {
                    bw = smax(1e-9, x[i] - x[i - 1]);
                } else if (i + 1 < x.length) {
                    bw = smax(1e-9, x[i + 1] - x[i]);
                } else {
                    bw = stepInterval;
                }
                out.push(new ChartBarBucket(x[i], bw, i, vals));
                i += 1;
            }
            return out;
        }

        const out = [];
        const stride = count / buckets;
        const sums = new Array(smin(256, Math.ceil(stride) + 1)).fill(0);
        for (let b = 0; b < buckets; b++) {
            const bLo = lo + Math.trunc(b * stride);
            const bHi = b === buckets - 1 ? hi : lo + Math.trunc((b + 1) * stride);
            if (!(bLo < bHi)) continue;
            let bestIdx = bLo;
            let bestSum = -1.0;
            let i = bLo;
            while (i < bHi) {
                const length = smin(bHi - i, sums.length);
                for (let s = 0; s < sCount; s++) {
                    const weight = s < weights.length ? weights[s] : 1;
                    if (!(weight > 0.001)) continue;
                    const values = series[s].values;
                    for (let offset = 0; offset < length; offset++) {
                        sums[offset] += smax(0, values[i + offset]) * weight;
                    }
                }
                for (let offset = 0; offset < length; offset++) {
                    if (sums[offset] > bestSum) {
                        bestSum = sums[offset];
                        bestIdx = i + offset;
                    }
                    sums[offset] = 0;
                }
                i += length;
            }
            const vals = new Array(sCount).fill(0);
            for (let s = 0; s < sCount; s++) {
                const w = s < weights.length ? weights[s] : 1;
                vals[s] = w > 0.001 ? smax(0, series[s].values[bestIdx]) * w : 0;
            }
            const rightX = x[bHi - 1];
            const leftX = bLo > 0 ? x[bLo - 1] : (x[bLo] - stepInterval);
            out.push(new ChartBarBucket(rightX, smax(1e-9, rightX - leftX), bestIdx, vals));
        }
        return out;
    }

    static decimateStacked(x, series, weights, window, maxBuckets, normalized) {
        const lo = smax(0, window.lowerBound);
        const hi = smin(x.length, window.upperBound);
        if (!(lo < hi && series.length !== 0)) return { xs: [], bands: [] };
        const buckets = smax(16, maxBuckets);
        const sCount = series.length;
        const indices = ChartMath.stackedSampleIndices(series, weights, new Range(lo, hi), buckets, normalized);
        const sampleCount = indices.length;
        const xs = indices.map(i => x[i]);
        let scale = [];
        if (normalized) {
            scale = new Array(sampleCount).fill(0);
            for (let s = 0; s < sCount; s++) {
                const w = s < weights.length ? weights[s] : 1;
                if (!(w > 0.001)) continue;
                const values = series[s].values;
                indices.forEach((i, col) => {
                    scale[col] += smax(0, values[i]) * w;
                });
            }
            for (let col = 0; col < scale.length; col++) {
                scale[col] = scale[col] > 0 ? 100 / scale[col] : 0;
            }
        }

        const bands = [];
        const heights = new Array(sampleCount).fill(0);
        for (let s = 0; s < sCount; s++) {
            const w = s < weights.length ? weights[s] : 1;
            if (w > 0.001) {
                const values = series[s].values;
                indices.forEach((i, col) => {
                    heights[col] += smax(0, values[i]) * w * (normalized ? scale[col] : 1);
                });
            }
            bands.push(heights.slice());
        }
        return { xs, bands };
    }

    static stackedSampleIndices(series, weights, window, budget, normalized) {
        if (!(window.count > budget)) return [...window];
        const active = [];
        for (let index = 0; index < series.length; index++) {
            const weight = index < weights.length ? weights[index] : 1;
            if (weight > 0.001) active.push({ values: series[index].values, weight });
        }
        const pairs = idiv(budget - 2, 2);
        const interior = window.count - 2 - budget % 2;
        const width = idiv(interior, pairs);
        const remainder = interior % pairs;
        const indices = [window.lowerBound];
        const heights = new Array(active.length).fill(0);
        const extrema = active.map(() => new StackExtrema());
        let start = window.lowerBound + 1;
        for (let pair = 0; pair < pairs; pair++) {
            const end = start + width + (pair < remainder ? 1 : 0);
            if (end - start === 2 || active.length === 0) {
                indices.push(start);
                indices.push(end - 1);
                start = end;
                continue;
            }
            for (let s = 0; s < active.length; s++) extrema[s] = new StackExtrema();
            for (let i = start; i < end; i++) {
                let total = 0.0;
                for (let s = 0; s < active.length; s++) {
                    total += smax(0, active[s].values[i]) * active[s].weight;
                    heights[s] = total;
                }
                for (let s = 0; s < active.length; s++) {
                    const height = normalized ? (total > 0 ? heights[s] / total : 0) : heights[s];
                    extrema[s].include(height, i);
                }
            }
            let envelope = extrema[active.length - 1];
            if (normalized || envelope.high === envelope.low) {
                for (const boundary of extrema) {
                    if (boundary.high - boundary.low > envelope.high - envelope.low) envelope = boundary;
                }
            }
            if (envelope.high > envelope.low) {
                ChartMath.appendExtrema(envelope.firstLow, envelope.firstHigh, indices);
            } else {
                indices.push(start);
                indices.push(end - 1);
            }
            start = end;
        }
        for (let i = start; i < window.upperBound; i++) indices.push(i);
        return indices;
    }

    static verticalScale(range, plotHeight, percent = false) {
        if (percent) {
            return new ChartVerticalScale(0, 25, 5, 4, 0);
        }

        const spacing = (range.upperBound - range.lowerBound) / (plotHeight / 85);
        if (!(Number.isFinite(spacing) && spacing > 0)) return new ChartVerticalScale();

        let offset = spacing;
        let multiplier = 1.0;
        let divisor = 1.0;
        let fractionDigits = 2;
        while (offset > 10) {
            offset /= 10;
            multiplier *= 10;
        }
        while (offset < 1) {
            offset *= 10;
            divisor *= 10;
            fractionDigits += 1;
        }

        const anchor = [8.0, 5.0, 2.5, 2.0, 1.0].find(a => offset > a) ?? 1;
        const step = anchor * multiplier / divisor;
        const start = Math.floor(range.lowerBound / step) * step;
        const intervals = Math.ceil((range.upperBound - start) / step);
        if (!(Number.isFinite(start) && Number.isFinite(step) && step > 0 && intervals > 0 && intervals <= 512)) {
            return new ChartVerticalScale();
        }
        const count = Math.trunc(intervals);
        return new ChartVerticalScale(start, step, count, count, fractionDigits);
    }

    static alignedVerticalScales(left, right, leftVisible, rightVisible) {
        const count = smax(leftVisible ? left.count : 0, rightVisible ? right.count : 0);
        if (!(count > 0)) return { left, right };
        left = left.clone();
        right = right.clone();
        left.count = leftVisible ? count : 0;
        right.count = rightVisible ? count : 0;
        left.intervals = count;
        right.intervals = count;
        return { left, right };
    }

    static verticalTickComponents(value, currency) {
        if (currency === 'TON') {
            return { scaled: value / 1_000_000_000, suffix: '', decimalShift: 9 };
        }
        if (currency.length === 0) {
            if (Math.abs(value) >= 1_000_000) return { scaled: value / 1_000_000, suffix: 'M', decimalShift: 6 };
            if (Math.abs(value) >= 10_000) return { scaled: value / 1_000, suffix: 'K', decimalShift: 3 };
        }
        return { scaled: value, suffix: '', decimalShift: 0 };
    }

    static formatUsdAmount(converted) {
        return '~$' + toFixed(converted, Math.abs(converted) > 1 ? 1 : 3);
    }

    static verticalTicks(scale, displayedRange, currency = '', rate = null) {
        const visibleSpan = displayedRange.upperBound - displayedRange.lowerBound;
        if (!(visibleSpan > 0 && scale.count > 0)) return [];
        const isTON = currency === 'TON';
        const lastTick = scale.start + (scale.count - 1) * scale.step;
        const largest = smax(Math.abs(scale.start), Math.abs(lastTick));
        const shift = ChartMath.verticalTickComponents(largest, currency).decimalShift;
        let fractionDigits = isTON ? 9 : scale.fractionDigits;
        if (!isTON && shift > 0 && scale.step > 0) {
            const digitsForStep = shift - Math.log10(scale.step);
            if (digitsForStep > fractionDigits) {
                fractionDigits = Math.trunc(Math.ceil(digitsForStep)) + 1;
            }
        }
        return ChartFormatters.withTickFormatter(isTON, fractionDigits, formatter => {
            const ticks = [];
            for (let index = 0; index < scale.count; index++) {
                const value = scale.start + index * scale.step;
                const isWholeNanoton = value === rounded(value);
                if (isTON && !isWholeNanoton) continue;
                let label;
                if (rate !== null) {
                    label = ChartMath.formatUsdAmount((isTON ? value / 1_000_000_000 : value) * rate);
                } else {
                    const { scaled: scaledValue, suffix } = ChartMath.verticalTickComponents(value, currency);
                    label = (formatter.string(scaledValue) ?? '') + suffix;
                }
                ticks.push(new ChartYTick(value, (value - displayedRange.lowerBound) / visibleSpan, label));
            }
            return ticks;
        });
    }

    static formatScaleNumber(value) {
        if (!Number.isFinite(value)) return '0';
        const sign = value < 0 ? '-' : '';
        const absVal = Math.abs(value);
        if (absVal < 1e-6) return '0';
        if (absVal >= 999_950_000) {
            return sign + ChartMath.trimFraction(absVal / 1_000_000_000, 1) + 'B';
        }
        if (absVal >= 999_950) {
            return sign + ChartMath.trimFraction(absVal / 1_000_000, 1) + 'M';
        }
        if (absVal >= 999.95) {
            return sign + ChartMath.trimFraction(absVal / 1_000, 1) + 'K';
        }
        if (Math.abs(absVal - rounded(absVal)) < 1e-6) {
            return sign + String(rounded(absVal));
        }
        if (absVal < 1) {
            const magnitude = ChartMath.trimFraction(absVal, 2);
            return magnitude === '0' ? magnitude : sign + magnitude;
        }
        return sign + ChartMath.trimFraction(absVal, 1);
    }

    static formatGroupedInteger(value) {
        const negative = value < 0;
        const magnitude = Math.abs(value);
        if (magnitude < 1_000) {
            return String(value + 0);
        }
        const digits = String(magnitude);
        let out = '';
        for (let j = 0; j < digits.length; j++) {
            if (j > 0 && (digits.length - j) % 3 === 0) out += ' ';
            out += digits[j];
        }
        return (negative ? '-' : '') + out;
    }

    static formatDetailNumber(value) {
        if (!Number.isFinite(value)) return '0';
        if (Math.abs(value - rounded(value)) < 1e-6 && Math.abs(value) < 9e15) {
            return ChartMath.formatGroupedInteger(rounded(value));
        }
        const text = ChartMath.trimFraction(value, 2);
        const dot = text.indexOf('.');
        const whole = dot < 0 ? text : text.slice(0, dot);
        const integer = parseInt64(whole);
        if (!(Math.abs(value) >= 999 && Math.abs(value) < 9e15 && integer !== null)) return text;
        return ChartMath.formatGroupedInteger(integer) + text.slice(whole.length);
    }

    static formatCurrencyDetail(value, currency) {
        if (currency === 'TON') {
            return ChartMath.trimFraction(value / 1_000_000_000, 9);
        }
        return ChartMath.formatDetailNumber(value);
    }

    static formatUsd(value, currency, rate) {
        if (!(rate > 0 && Number.isFinite(rate))) return '';
        const units = currency === 'TON' ? value / 1_000_000_000 : value;
        return ChartMath.formatUsdAmount(units * rate);
    }

    static trimFraction(value, digits) {
        const formatted = toFixed(value, digits);
        if (!formatted.includes('.')) return formatted;
        let end = formatted.length;
        while (end > 0) {
            const ch = formatted[end - 1];
            if (ch === '0') {
                end -= 1;
            } else {
                if (ch === '.') end -= 1;
                break;
            }
        }
        return formatted.slice(0, end);
    }

    static resolvedXFormat(xFormat, x, stepInterval) {
        if (xFormat !== ChartXFormat.auto) return xFormat;
        if (x.length === 0) return ChartXFormat.day;
        const first = x[0], last = x[x.length - 1];
        if (first >= 0 && last <= 24 && stepInterval <= 2) return ChartXFormat.timeOfDay;
        if (stepInterval > 0 && stepInterval <= 600) return ChartXFormat.minutes5;
        if (stepInterval > 0 && stepInterval < 43_200) return ChartXFormat.hour;
        return ChartXFormat.day;
    }

    static horizontalTicks(x, plotWidth, sideInset = 0, xFormat, stepInterval, range, type = ChartType.line) {
        const format = ChartMath.resolvedXFormat(xFormat, x, stepInterval);
        const indices = [];
        ChartMath.horizontalTickIndices(x, plotWidth, sideInset, format, stepInterval, range, type, indices);
        return indices.map(i => new ChartXTick(x[i], i, ChartMath.formatXLabel(x[i], format)));
    }

    static horizontalTickIndices(x, plotWidth, sideInset, format, stepInterval, range, type, indices) {
        indices.length = 0;
        if (!(x.length !== 0 && plotWidth > 0 && stepInterval > 0)) return;
        const first = x[0], last = x[x.length - 1];
        const daily = format === ChartXFormat.day || format === ChartXFormat.timeOfDay;

        const start = first - (type.usesTrailingBuckets ? stepInterval : 0);
        const span = last - start;
        const lower = start + range.lowerBound * span;
        const upper = start + range.upperBound * span;
        const visibleSpan = upper - lower;
        const maxLabels = plotWidth / (daily ? 50 : 40);
        const visibleSamples = ChartMath.samplePosition(upper, x, stepInterval)
            - ChartMath.samplePosition(lower, x, stepInterval);
        const targetStride = visibleSamples / maxLabels;
        let stride = 1;
        while (stride < targetStride && stride < x.length) {
            stride *= 2;
        }

        const bleed = (sideInset / plotWidth) * visibleSpan;
        const firstVisibleIndex = ChartMath.upperBound(x, lower - bleed);
        const anchor = x.length - 1;
        if (!(firstVisibleIndex <= anchor)) return;
        let index = anchor - idiv(anchor - firstVisibleIndex, stride) * stride;
        const minimumDistance = visibleSpan / maxLabels;
        const rightEdge = upper + bleed;
        while (index <= anchor) {
            const value = x[index];
            const next = index + stride;
            if (indices.length !== 0 && value - x[indices[indices.length - 1]] < minimumDistance) {
                if (value <= rightEdge && (next > anchor || x[next] > rightEdge)) {
                    indices[indices.length - 1] = index;
                }
            } else {
                indices.push(index);
            }
            if (value > rightEdge) break;
            index = next;
        }
    }

    static samplePosition(value, x, stepInterval) {
        const next = ChartMath.lowerBound(x, value);
        if (!(next > 0)) return (value - x[0]) / stepInterval;
        if (!(next < x.length)) return x.length - 1;
        return next - (x[next] - value) / (x[next] - x[next - 1]);
    }

    static formatXLabel(xValue, format) {
        if (format === ChartXFormat.timeOfDay || (format === ChartXFormat.auto && xValue >= 0 && xValue <= 24)) {
            const hour = Math.trunc(xValue);
            if (!(Number.isFinite(xValue) && hour >= 0 && hour <= 24)) {
                return ChartMath.formatScaleNumber(xValue);
            }
            return `${hour}:00`;
        }
        if (!Number.isFinite(xValue)) return ChartMath.formatScaleNumber(xValue);
        const text = ChartFormatters.formatDate(xValue,
            format === ChartXFormat.hour || format === ChartXFormat.minutes5 ? DateKind.time : DateKind.monthDay);
        return text.length === 0 ? ChartMath.formatScaleNumber(xValue) : text;
    }

    static formatDetailDate(xValue, zoomed = false) {
        if (!Number.isFinite(xValue)) return ChartMath.formatScaleNumber(xValue);
        const text = ChartFormatters.formatDate(xValue, zoomed ? DateKind.time : DateKind.mediumDate);
        return text.length === 0 ? ChartMath.formatScaleNumber(xValue) : text;
    }

    static formatDayTitle(xValue) {
        return ChartFormatters.formatDate(xValue, DateKind.fullDate);
    }

    static formatRangeTitle(x, range, xFormat, stepInterval, type = ChartType.line, dualAxis = false) {
        if (x.length === 0) return '';
        const first = x[0], last = x[x.length - 1];
        if (!(Number.isFinite(first) && Number.isFinite(last))) return '';
        const effective = ChartMath.resolvedXFormat(xFormat, x, stepInterval);
        if (effective === ChartXFormat.timeOfDay || (type === ChartType.step && !dualAxis)) return '';

        const leadingInterval = type.usesTrailingBuckets ? stepInterval : 0;
        const start = first - leadingInterval;
        const span = last - start;
        let offset;
        switch (type) {
            case ChartType.line: case ChartType.area: offset = 3600; break;
            case ChartType.bars: case ChartType.stackedBars: offset = leadingInterval; break;
            case ChartType.pie: offset = 86_401; break;
            case ChartType.step: offset = 3600; break;
            default: offset = 1;
        }
        const lower = start + range.lowerBound * span;
        const upper = start + range.upperBound * span;
        const from = lower + offset <= upper ? lower + offset : lower;
        return ChartFormatters.formatRange(from, upper);
    }

    static hitTestCartesian(x, range, normalizedX, stepInterval, stepMidpointOffset, leadingInterval = 0) {
        const n = x.length;
        if (!(n > 0)) return null;
        if (n === 1) return new ChartHitResult(0, x[0], 0.5);
        const clamped = smax(0, smin(1, normalizedX));
        const xMin = x[0] - leadingInterval;
        const xMax = x[n - 1];
        const span = xMax - xMin;
        if (!(span > 0)) return new ChartHitResult(0, x[0], 0);
        const visLo = xMin + range.lowerBound * span;
        const visHi = xMin + range.upperBound * span;
        const visSpan = smax(1e-9, visHi - visLo);
        let targetX = visLo + clamped * visSpan;
        if (stepMidpointOffset && leadingInterval > 0) {
            const index = smin(n - 1, ChartMath.lowerBound(x, targetX));
            const left = index === 0 ? xMin : x[index - 1];
            const midpoint = left + (x[index] - left) * 0.5;
            const normalized = smax(0, smin(1, (midpoint - visLo) / visSpan));
            return new ChartHitResult(index, x[index], normalized);
        }
        if (stepMidpointOffset) targetX += stepInterval * 0.5;
        const pos = ChartMath.lowerBound(x, targetX);
        let idx;
        if (pos <= 0) {
            idx = 0;
        } else if (pos >= n) {
            idx = n - 1;
        } else {
            idx = Math.abs(x[pos] - targetX) < Math.abs(x[pos - 1] - targetX) ? pos : pos - 1;
        }
        const anchorX = stepMidpointOffset ? (x[idx] - stepInterval * 0.5) : x[idx];
        const norm = smax(0, smin(1, (anchorX - visLo) / visSpan));
        return new ChartHitResult(idx, x[idx], norm);
    }

    static pieZoomWindow(index, count) {
        const width = smin(7, smax(0, count));
        const start = smax(0, smin(count - width, index - idiv(width, 2)));
        return new Range(start, start + width);
    }

    static pagedRange(index, count) {
        return ChartPreviewInteraction.pagedRange(index, count);
    }

    static pagedIndex(center, count) {
        return ChartPreviewInteraction.pagedIndex(center, count);
    }

    static pieSlices(data, visible, weights = null, range, selectedIndex = null) {
        if (data.isEmpty) return [];
        let window;
        if (selectedIndex !== null && selectedIndex >= 0 && selectedIndex < data.x.length) {
            window = new Range(selectedIndex, selectedIndex + 1);
        } else {
            window = ChartMath.visibleIndexWindow(data.x, range, 0);
        }
        if (!(window.lowerBound < window.upperBound)) return [];
        const w = weights ?? data.series.map((_, i) => ((i < visible.length ? visible[i] : true) ? 1.0 : 0.0));
        let peakValue = 0.0;
        let peakWeight = 0.0;
        const accumulate = (valueDivisor, weightDivisor) => {
            const sums = new Array(data.series.length).fill(0);
            let grandTotal = 0.0;
            for (let si = 0; si < data.series.length; si++) {
                const weight = si < w.length ? w[si] : 1;
                if (!(Number.isFinite(weight) && weight > 0.001)) continue;
                const series = data.series[si];
                const upper = smin(window.upperBound, series.values.length);
                const size = ChartSeries.blockSize;
                const useBlocks = upper - window.lowerBound >= size * 2 && series.blockMaxs.length !== 0;
                let i = window.lowerBound;
                let total = 0.0;
                let factor = weight / weightDivisor;
                let multiplier = 1.0;
                while (i < upper) {
                    const block = idiv(i, size);
                    const end = useBlocks ? smin(upper, (block + 1) * size) : upper;
                    if (useBlocks && series.blockMaxs[block] <= 0) {
                        i = end;
                        continue;
                    }
                    while (i < end) {
                        const v = series.values[i];
                        i += 1;
                        if (!(Number.isFinite(v) && v > 0)) continue;
                        peakValue = smax(peakValue, v);
                        const term = v / valueDivisor;
                        const next = total + term * multiplier;
                        if (!Number.isFinite(next) && factor < 1) {
                            multiplier = factor;
                            factor = 1;
                            total = total * multiplier + term * multiplier;
                        } else {
                            total = next;
                        }
                    }
                }
                if (total > 0) peakWeight = smax(peakWeight, weight);
                sums[si] = total * factor;
                grandTotal += sums[si];
            }
            return { sums, total: grandTotal };
        };
        const raw = accumulate(1, 1);
        const sums = raw.sums;
        const share = Number.isFinite(raw.total) ? raw : accumulate(peakValue, peakWeight);
        const shareSums = share.sums;
        const grandTotal = share.total;
        if (!(grandTotal > 0)) return [];
        const slices = [];
        let angle = Math.PI / 3;
        for (let si = 0; si < data.series.length; si++) {
            if (!(shareSums[si] > 0)) continue;
            const frac = shareSums[si] / grandTotal;
            const sweep = frac * Math.PI * 2.0;
            const pct = rounded(frac * 100.0);
            slices.push(new ChartPieSlice(si, sums[si], frac, angle, angle + sweep, `${pct}%`));
            angle += sweep;
        }
        return slices;
    }

    static hitTestPie(point, center, radius, slices) {
        const dx = point.x - center.x;
        const dy = point.y - center.y;
        const dist = Math.hypot(dx, dy);
        if (!(dist <= radius && slices.length !== 0)) return null;
        const firstSlice = slices[0];
        let angle = Math.atan2(dy, dx);
        if (angle < firstSlice.startAngle) angle += Math.PI * 2.0;
        for (let idx = 0; idx < slices.length; idx++) {
            const s = slices[idx];
            if (angle >= s.startAngle && angle <= s.endAngle) return idx;
        }
        return null;
    }
}

class DateKind {
    constructor(name) { this.name = name; Object.freeze(this); }
    static monthDay = new DateKind('monthDay');
    static time = new DateKind('time');
    static mediumDate = new DateKind('mediumDate');
    static fullDate = new DateKind('fullDate');
    toString() { return this.name; }
}

class TickFormatter {
    constructor(locale, isTON, fractionDigits) {
        this.usesGroupingSeparator = !isTON;
        this.base = new Foundation.NumberFormatter(locale, 'decimal', { maximumFractionDigits: Math.min(100, fractionDigits) });
        this.decimalSeparator = this.base.decimalSeparator ?? '.';
    }

    string(number) {
        const text = this.base.string(number);
        if (text === null) return null;
        const point = text.lastIndexOf(this.decimalSeparator);
        const integer = point < 0 ? text : text.slice(0, point);
        const rest = point < 0 ? '' : text.slice(point);
        const firstDigit = integer.search(/\p{Nd}/u);
        if (firstDigit < 0) return text;
        let lastDigit = integer.length;
        while (lastDigit > firstDigit && !/\p{Nd}/u.test(integer[lastDigit - 1])) lastDigit -= 1;
        const body = integer.slice(firstDigit, lastDigit);
        const digits = [...body].filter(c => /\p{Nd}/u.test(c));
        if (digits.length === [...body].length) return text;
        let grouped = '';
        for (let j = 0; j < digits.length; j++) {
            if (this.usesGroupingSeparator && j > 0 && (digits.length - j) % 3 === 0) grouped += ' ';
            grouped += digits[j];
        }
        return integer.slice(0, firstDigit) + grouped + integer.slice(lastDigit) + rest;
    }
}

const LIMIT = 64;
const tickCache = new Map();
const dateFormatters = new Map();

function currentZone() { return Foundation.timeZoneIdentifier(null); }

function makeDateFormatter(format = '', style = null) {
    const zone = currentZone();
    const formatter = new Foundation.DateFormatter(null, zone);
    formatter.setCalendar();
    formatter.dateFormat = format;
    if (style !== null) formatter.setStyles(style, 'none');
    return formatter;
}

function dateFormatter(kind) {
    let f = dateFormatters.get(kind);
    if (f === undefined) {
        switch (kind) {
            case DateKind.monthDay: f = makeDateFormatter('MMM d'); break;
            case DateKind.time: f = makeDateFormatter('HH:mm'); break;
            case DateKind.mediumDate: f = makeDateFormatter('', 'medium'); break;
            case DateKind.fullDate: f = makeDateFormatter('', 'full'); break;
        }
        dateFormatters.set(kind, f);
    }
    return f;
}

function text(formatter, date) {
    const zone = currentZone();
    if (formatter.timeZone !== zone) {
        formatter.setCalendar();
        formatter.timeZone = zone;
    }
    return formatter.string(date);
}

export class ChartFormatters {
    static DateKind = DateKind;

    static withTickFormatter(isTON, fractionDigits, body) {
        const localeIdentifier = Foundation.localeIdentifier(null);
        const key = `${localeIdentifier}\u0000${isTON}\u0000${fractionDigits}`;
        let formatter = tickCache.get(key);
        if (formatter === undefined) {
            if (tickCache.size >= LIMIT) tickCache.clear();
            formatter = new TickFormatter(localeIdentifier, isTON, fractionDigits);
            tickCache.set(key, formatter);
        }
        return body(formatter);
    }

    static formatDate(date, kind) {
        return text(dateFormatter(kind), date);
    }

    static formatRange(from, to) {
        const zone = currentZone();
        const a = Foundation.dateComponents(from, zone);
        const b = Foundation.dateComponents(to, zone);
        if (a.year === b.year && a.month === b.month && a.day === b.day) {
            return text(dateFormatter(DateKind.fullDate), from);
        }
        return text(dateFormatter(DateKind.mediumDate), from) + ' - ' + text(dateFormatter(DateKind.mediumDate), to);
    }
}
