import { LoomScalarTrack, LoomScalarTrackCurve } from './Layers.js';
import { rounded } from '../core/swift.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

export function install() {
    Object.defineProperty(LoomScalarTrack.prototype, 'isValid', {
        configurable: true,
        get() {
            if (!(Number.isFinite(this.duration) && this.duration > 0)) return false;
            const values = this.values;
            switch (values.$) {
                case 'tween':
                    return Number.isFinite(values._0) && Number.isFinite(values._1);
                case 'keyframes': {
                    const keys = values._0;
                    if (!(keys.length > 0 && keys[0].at === 0 && keys[keys.length - 1].at === 1)) return false;
                    let previous = -1.0;
                    for (const key of keys) {
                        if (!(key.at > previous && Number.isFinite(key.value))) return false;
                        previous = key.at;
                    }
                    return true;
                }
            }
            return false;
        },
    });

    Object.assign(LoomScalarTrack.prototype, {
        sample(elapsed) {
            if (!(Number.isFinite(elapsed) && this.isValid)) return null;
            const time = smax(0, elapsed);
            const duration = this.duration;
            let phase;
            if (this.repeats) {
                const nearest = rounded(time / duration);
                const atBoundary = nearest < 2 ** 53 && nearest * duration === time;
                phase = atBoundary ? 0 : (time % duration) / duration;
            } else {
                phase = smin(1, time / duration);
            }
            const t = this.curve.progress(phase);
            const values = this.values;
            switch (values.$) {
                case 'tween':
                    return (1 - t) * values._0 + t * values._1;
                case 'keyframes': {
                    const keys = values._0;
                    for (let i = 1; i < keys.length; i++) {
                        if (!(keys[i].at >= t)) continue;
                        const a = keys[i - 1], b = keys[i];
                        const u = (t - a.at) / (b.at - a.at);
                        return (1 - u) * a.value + u * b.value;
                    }
                    return keys.length > 0 ? keys[keys.length - 1].value : null;
                }
            }
            return null;
        },
    });

    Object.assign(LoomScalarTrackCurve.prototype, {
        progress(x) {
            if (this === LoomScalarTrackCurve.linear || !(x > 0) || !(x < 1)) return x;
            const x1 = this === LoomScalarTrackCurve.easeOut ? 0.0 : 0.42;
            let low = 0.0, high = 1.0;
            for (let i = 0; i < 24; i++) {
                const t = (low + high) * 0.5, u = 1 - t;
                const position = 3 * u * t * (u * x1 + t * 0.58) + t * t * t;
                if (position < x) low = t; else high = t;
            }
            const t = (low + high) * 0.5;
            return t * t * (3 - 2 * t);
        },
    });
}
