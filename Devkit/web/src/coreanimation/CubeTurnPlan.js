import { LoomResidualCurve } from './ResidualCurve.js';

let keyTimes = null;
let fractions = null;

export class LoomCubeTurnPlan {
    static samples = 60;
    static duration = 0.25;

    static get keyTimes() {
        if (keyTimes === null) {
            const samples = LoomCubeTurnPlan.samples;
            keyTimes = [];
            for (let i = 0; i <= samples; i++) keyTimes.push(i / samples);
        }
        return keyTimes;
    }

    static get fractions() {
        if (fractions === null) {
            const samples = LoomCubeTurnPlan.samples;
            fractions = [];
            for (let step = 0; step < samples; step++) {
                const midpoint = (step + 0.5) / samples;
                fractions.push(LoomResidualCurve.bezier(midpoint, 0.42, 0, 0.58, 1));
            }
        }
        return fractions;
    }

    static frames(from, to, pose) {
        return LoomCubeTurnPlan.fractions.map(fraction => pose(from + (to - from) * fraction));
    }
}
