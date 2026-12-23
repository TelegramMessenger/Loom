import { Codegen } from './Codegen.js';
import { PropKey } from '../core/Document.js';
import { Value, K } from '../core/Value.js';
import { BinaryOp } from '../core/Expr.js';
import { parseDouble } from '../core/swift.js';

let numberKeysCache = null, lengthKeysCache = null, alignmentKeysCache = null;

const staticMembers = {
    get numberKeys() {
        return (numberKeysCache ??= new Set([
            PropKey.spacing, PropKey.padding, PropKey.paddingH, PropKey.paddingV, PropKey.paddingTop, PropKey.paddingBottom, PropKey.paddingLeading, PropKey.paddingTrailing,
            PropKey.margin, PropKey.marginH, PropKey.marginV, PropKey.marginTop, PropKey.marginBottom, PropKey.marginLeading, PropKey.marginTrailing,
            PropKey.cornerRadius, PropKey.borderWidth, PropKey.opacity, PropKey.shadow, PropKey.rowSpacing, PropKey.minCellWidth, PropKey.cellHeight, PropKey.offsetX, PropKey.offsetY,
            PropKey.scale, PropKey.scaleX, PropKey.scaleY, PropKey.rotation, PropKey.aspect, PropKey.priority, PropKey.pressScale, PropKey.pressOpacity, PropKey.blur, PropKey.zIndex,
            PropKey.lineHeight, PropKey.lineHeightPoints, PropKey.firstLineIndent, PropKey.kerning, PropKey.fontSize,
        ]));
    },
    get lengthKeys() {
        return (lengthKeysCache ??= new Set([PropKey.width, PropKey.height, PropKey.minWidth, PropKey.maxWidth, PropKey.minHeight, PropKey.maxHeight]));
    },
    get alignmentKeys() { return (alignmentKeysCache ??= new Set([PropKey.align, PropKey.alignSelf])); },
    lengthWords: new Set(['infinity', 'inf', 'fill']),
    alignmentWords: ['leading', 'trailing', 'top', 'bottom', 'center', 'middle', 'start', 'end', 'left', 'right', 'stretch', 'fill', 'baseline'],
    sideWords: new Set(['horizontal', 'vertical', 'top', 'bottom', 'leading', 'trailing']),

    valueLeaves(e) {
        switch (e.$) {
            case 'ternary': return Codegen.valueLeaves(e._1).concat(Codegen.valueLeaves(e._2));
            case 'binary':
                if (e._0 === BinaryOp.coalesce) return Codegen.valueLeaves(e._1).concat(Codegen.valueLeaves(e._2));
                return [];
            case 'literal': case 'enumCase': case 'record': case 'list': return [e];
            default: return [];
        }
    },

    valueProblem(key, leaf, subject) {
        let word = null;
        let shown = 'this value';
        switch (leaf.$) {
            case 'literal':
                if (leaf._0.k === K.null) return null;
                if (leaf._0.k !== K.string) return null;
                word = leaf._0.v; shown = `"${leaf._0.v}"`;
                break;
            case 'enumCase':
                word = leaf._0; shown = `.${leaf._0}`;
                break;
            case 'record': {
                const c = leaf._0.find(f => f[0] === 'case')?.[1];
                if (c !== undefined && c.$ === 'literal' && c._0.k === K.string) shown = `.${c._0.v}(…)`;
                break;
            }
            case 'list': break;
            default: return null;
        }
        if (key === PropKey.font || key === PropKey.transition) {
            const example = key === PropKey.font ? 'a style such as .title, or size: and weight: as in .font(size: 14, weight: .bold)' : 'a name such as .fade or .slide';
            return word === null ? `${subject} takes ${example}, so ${shown} has no effect` : null;
        }
        if (Codegen.numberKeys.has(key)) {
            if (word !== null && Value.string(word).asFiniteDouble !== null) return null;
            const side = word !== null && Codegen.sideWords.has(word) && (key === PropKey.padding || key === PropKey.margin) ? `; write ${subject}(${word ?? ''}: 16)` : '';
            return `${subject} needs a number, so ${shown} has no effect` + side;
        }
        if (Codegen.lengthKeys.has(key)) {
            if (word !== null && (Codegen.lengthWords.has(word) || parseDouble(word) !== null || (word.endsWith('%') && (key === PropKey.width || key === PropKey.height)))) return null;
            return `${subject} needs a number or .infinity${key === PropKey.width || key === PropKey.height ? ' or a percentage such as "50%"' : ''}, so ${shown} has no effect`;
        }
        if (Codegen.alignmentKeys.has(key)) {
            if (word === null || word.length === 0) return null;
            const lowered = word.toLowerCase();
            return Codegen.alignmentWords.some(w => lowered.includes(w)) ? null : `${subject} needs an alignment such as .leading, .center or .topTrailing, so ${shown} centres the content`;
        }
        return null;
    },
};

const members = {
    lintValue(key, e, subject, scope, loc) {
        if (!this.collectsWarnings) return;
        for (const leaf of Codegen.valueLeaves(e)) {
            const problem = Codegen.valueProblem(key, leaf, subject);
            if (problem === null) continue;
            this.reportLostInput(problem, loc, scope);
        }
    },
};

export function install() {
    for (const [key, descriptor] of Object.entries(Object.getOwnPropertyDescriptors(staticMembers))) {
        Object.defineProperty(Codegen, key, { ...descriptor, configurable: true });
    }
    Object.assign(Codegen.prototype, members);
}
