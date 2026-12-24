import { Arg, ArgValue } from './Syntax.js';
import { Codegen } from './Codegen.js';
import { LoomSyntax } from './SyntaxAPI.js';
import { PropKey } from '../core/Document.js';
import { LoomKeyframes } from '../core/Motion.js';
import { K } from '../core/Value.js';
import { characterCount, compareStrings } from '../core/swift.js';

let effectOptionsCache = null;
let cameraOptionsCache = null;

const staticMembers = {
    get effectOptions() {
        if (effectOptionsCache === null) {
            const animation = new Set(['value', 'duration', 'curve', 'delay', 'spring', 'response', 'bounce', 'mass', 'stiffness', 'damping', 'springDuration', 'appear']);
            const surface = new Set(['value', 'material', 'radius', 'cornerRadius', 'tint', 'tintAlpha', 'customTint', 'appearance', 'interactive', 'border', 'shadow', 'look', 'style', 'clip', 'image', 'forceBlur', 'fadesOut',
                'reuse', 'ancestorPress', 'contentLensing', 'blur', 'saturation', 'brightness', 'blending', 'followsWindow', 'edge', 'edgeSize', 'fade']);
            effectOptionsCache = new Map([
                ['shadow', new Set(['color', 'radius', 'x', 'y', 'opacity', 'path'])],
                ['rotation3D', new Set(['value', 'angle', 'axis', 'perspective'])],
                ['animation', animation],
                ['colorAnimation', animation],
                ['keyframes', LoomKeyframes.options],
                ['gradient', new Set(['type', 'colors', 'stops', 'locations', 'angle', 'start', 'end', 'startAngle', 'center', 'space', 'band', 'duration', 'at', 'within', 'outside', 'static', 'vertical', 'phase', 'rotation',
                    'pattern', 'patternSize', 'intensity', 'invert', 'canvas', 'overlay', 'samples', 'sampleAt'])],
                ['glass', surface],
                ['backdrop', surface],
            ]);
        }
        return effectOptionsCache;
    },

    similarModifiers(name) {
        const lowered = name.toLowerCase();
        const near = LoomSyntax.modifiers.filter(candidate => {
            if (!(PropKey.named(candidate) !== null || Codegen.frameModifiers.has(candidate))) return false;
            const other = candidate.toLowerCase();
            return other.startsWith(lowered) || (characterCount(other) > 3 && lowered.endsWith(other))
                || Codegen.editDistance(lowered, other) <= Math.max(1, Math.trunc(characterCount(lowered) / 4));
        });
        return near.length === 0 ? '' : ` (did you mean ${near.slice().sort(compareStrings).slice(0, 3).map(n => '.' + n).join(', ')}?)`;
    },

    get cameraOptions() {
        return (cameraOptionsCache ??= new Map([
            ['perspective', new Set(['fov', 'position', 'target'])],
            ['ortho', new Set(['size', 'position', 'target'])],
        ]));
    },
};

const members = {
    reportUnknownCameraOptions(camera, loc, scope) {
        if (!this.collectsWarnings || camera.$ !== 'record') return;
        const fields = camera._0;
        const kindField = fields.find(f => f[0] === 'case')?.[1];
        if (!(kindField !== undefined && kindField.$ === 'literal' && kindField._0.k === K.string)) return;
        const kind = kindField._0.v;
        const known = Codegen.cameraOptions.get(kind);
        if (known === undefined) return;
        const options = fields.filter(f => f[0] !== 'case' && !f[0].startsWith('_')).map(f => new Arg(f[0], ArgValue.expr(f[1])));
        this.reportUnknownOptions(options, `the camera .${kind}`, known, 'scene3d', loc, scope);
    },

    reportUnknownOptions(args, name, known, docs, loc, scope) {
        for (const a of args) {
            const label = a.label;
            if (label === null || label === undefined || known.has(label)) continue;
            let near = null;
            for (const candidate of known) {
                const distance = Codegen.editDistance(label.toLowerCase(), candidate.toLowerCase());
                if (!(distance <= Math.max(2, Math.trunc(characterCount(label) / 3)) && distance < characterCount(label))) continue;
                if (near === null || distance < near.distance || (distance === near.distance && compareStrings(candidate, near.name) < 0)) near = { name: candidate, distance };
            }
            const help = near !== null ? `did you mean ${near.name}:?` : `\`loomc docs ${docs}\` lists the options`;
            this.reportLostInput(`${name} has no ${label}:, so this argument does nothing (${help})`, a.loc ?? loc, scope);
        }
    },
};

export function install() {
    for (const [key, descriptor] of Object.entries(Object.getOwnPropertyDescriptors(staticMembers))) {
        Object.defineProperty(Codegen, key, { ...descriptor, configurable: true });
    }
    Object.assign(Codegen.prototype, members);
}
