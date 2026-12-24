import { compareStrings } from '../core/swift.js';
import { Codegen } from './Codegen.js';

const labels = new Set(['level', 'max', 'crests', 'amplitude', 'travel', 'rest', 'colors', 'flat', 'animated', 'seed', 'disc']);
const sortedLabels = () => [...labels].sort(compareStrings).join(', ');

const codegenMethods = {
    glassWaveFields(args, outerLoc) {
        const fields = [];
        const seen = new Set();
        for (const a of args) {
            const loc = a.loc ?? outerLoc;
            if (a.value.$ !== 'expr' || a.label == null) {
                throw this.error(`GlassWave takes labelled values (${sortedLabels()})`, loc);
            }
            const e = a.value._0, label = a.label;
            if (!labels.has(label)) {
                throw this.error(`unknown GlassWave argument ${label} (${sortedLabels()})`, loc);
            }
            if (seen.has(label)) throw this.error(`GlassWave argument ${label} is given twice`, loc);
            seen.add(label);
            fields.push([label, e]);
        }
        return fields;
    },
};

export function install() {
    Object.assign(Codegen.prototype, codegenMethods);
    Codegen.glassWaveLabels = labels;
}
