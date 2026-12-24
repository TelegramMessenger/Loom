import { CGSize } from '../core/geometry.js';
import { eq } from '../core/swift.js';

export class LoomGlassLensStackPolicyBinding {
    constructor(name) {
        this.name = name;
        this.field = name + 'Field';
        Object.freeze(this);
    }

    path(input) { return `filters.${this.name}.${input}`; }
}

export class LoomGlassLensStackPolicyTarget {
    constructor(name) { this.name = name; Object.freeze(this); }
    static backdrop = new LoomGlassLensStackPolicyTarget('backdrop');
    static backdropField = new LoomGlassLensStackPolicyTarget('backdropField');
    static background = new LoomGlassLensStackPolicyTarget('background');
    static content = new LoomGlassLensStackPolicyTarget('content');
    static contentField = new LoomGlassLensStackPolicyTarget('contentField');
    static foreground = new LoomGlassLensStackPolicyTarget('foreground');
    toString() { return this.name; }
}

const Binding = LoomGlassLensStackPolicyBinding;
const Target = LoomGlassLensStackPolicyTarget;

export class LoomGlassLensStackPolicy {
    static Binding = Binding;
    static Target = Target;

    static backdrop = new Binding('lensBackdrop');
    static background = new Binding('lensBackground');
    static content = new Binding('lensContent');
    static foreground = new Binding('lensForeground');
    static highlightName = 'lensHighlight';
    static unlensedContentName = 'lensUnlensedContent';
    static contentFieldZPosition = -1;
    static get shadowOffset() { return new CGSize(0, 7); }
    static backdropLayer = 'CABackdropLayer';
    static fieldLayer = 'CASDFLayer';
    static elementLayer = 'CASDFElementLayer';
    static elementMode = 'bounds';
    static elementOperation = 'union';
    static displacementEffect = 'CASDFGlassDisplacementEffect';
    static displacementDefaults = Object.freeze([Object.freeze(['curvature', 1.0]), Object.freeze(['angle', 0.0]), Object.freeze(['maskOffset', 0.0])]);
    static outputEffect = 'CASDFOutputEffect';
    static highlightEffect = 'CASDFKeyFillHighlightEffect';

    static outputDefaults(renderOutset) {
        return [['minimum', -10000], ['maximum', renderOutset]];
    }

    static backgroundFilter = 'glassBackground';
    static foregroundFilter = 'glassForeground';
    static highlightFilter = 'vibrantColorMatrix';
    static highlightInputs = new Set(['inputColorMatrix', 'inputClamp']);
    static inputClamp = 1.0;
    static displacementFilter = 'displacementMap';
    static sourceInput = 'inputSourceSublayerName';
    static amountInput = 'inputAmount';
    static displacementInputs = new Set(['inputAmount', 'inputSourceSublayerName']);
    static initialAmount = 0.0;

    static backdropAmount = LoomGlassLensStackPolicy.backdrop.path('inputAmount');
    static refractionAmount = LoomGlassLensStackPolicy.background.path('inputInnerRefractionAmount');
    static refractionHeight = LoomGlassLensStackPolicy.background.path('inputInnerRefractionHeight');
    static shadowAmount = LoomGlassLensStackPolicy.background.path('inputShadowAmount');
    static contentAmount = LoomGlassLensStackPolicy.content.path('inputAmount');
    static aberrationAmount = LoomGlassLensStackPolicy.foreground.path('inputAberrationAmount');
    static aberrationOffset = LoomGlassLensStackPolicy.foreground.path('inputAberrationOffset');
    static edgeStart = LoomGlassLensStackPolicy.foreground.path('inputEdgeStart');

    static apply(layout) {
        const P = LoomGlassLensStackPolicy;
        return [
            { target: Target.backdrop, keyPath: P.backdropAmount, value: layout.backdropDisplacement },
            { target: Target.backdropField, keyPath: 'effect.height', value: layout.backdropEffectHeight },
            { target: Target.background, keyPath: P.refractionAmount, value: layout.innerRefractionAmount },
            { target: Target.background, keyPath: P.refractionHeight, value: layout.innerRefractionHeight },
            { target: Target.background, keyPath: P.shadowAmount, value: layout.shadowAmount },
            { target: Target.content, keyPath: P.contentAmount, value: layout.contentDisplacement },
            { target: Target.contentField, keyPath: 'effect.height', value: layout.contentEffectHeight },
            { target: Target.foreground, keyPath: P.aberrationAmount, value: layout.aberrationAmount },
            { target: Target.foreground, keyPath: P.aberrationOffset, value: layout.aberrationOffset },
            { target: Target.foreground, keyPath: P.edgeStart, value: layout.edgeStart },
        ];
    }
}

const PlanProto = {
    equals(o) { return o != null && o.$ === this.$ && this.fromValuePresent === o.fromValuePresent; },
};
function plan(fields) { return Object.freeze(Object.assign(Object.create(PlanProto), fields)); }

export const LoomGlassLensAnimationUpdatePlan = Object.freeze({
    clearAnimationAndStop: plan({ $: 'clearAnimationAndStop' }),
    noOp: plan({ $: 'noOp' }),
    setImmediateWithoutAnimation: plan({ $: 'setImmediateWithoutAnimation' }),
    animate(fromValuePresent) { return plan({ $: 'animate', fromValuePresent }); },

    duration(duration) { return duration >= 0 ? duration : 0; },

    previous(hasExistingAnimation, presentation, existingFromValue, current) {
        return hasExistingAnimation ? (presentation() ?? existingFromValue()) : current();
    },

    update(current, next, duration, previous) {
        if (current !== null && current !== undefined && next !== null && next !== undefined && eq(current, next)) {
            return { action: duration === null ? LoomGlassLensAnimationUpdatePlan.clearAnimationAndStop : LoomGlassLensAnimationUpdatePlan.noOp, previous: null };
        }
        const from = previous();
        if (!(duration !== null && duration > 0 && from !== null && from !== undefined)) {
            return { action: LoomGlassLensAnimationUpdatePlan.setImmediateWithoutAnimation, previous: null };
        }
        return { action: LoomGlassLensAnimationUpdatePlan.animate(true), previous: from };
    },
});
