import { rounded, intTrunc, idiv, eq, hashString, parseDouble } from './swift.js';

const f32 = Math.fround;
function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }
function seqMin(a) { if (a.length === 0) return null; let r = a[0]; for (let i = 1; i < a.length; i++) if (a[i] < r) r = a[i]; return r; }
function mapKey(m) { return [...m].map(([k, v]) => `${k}=${Array.isArray(v) ? v.join(',') : v}`).sort().join(';'); }

const exponentView = new DataView(new ArrayBuffer(4));
function floatExponent(a) {
    exponentView.setFloat32(0, a);
    return ((exponentView.getUint32(0) >>> 23) & 0xff) - 127;
}

export class MetalGlassHalf {
    static round(x) {
        x = f32(x);
        if (!Number.isFinite(x) || x === 0) return x;
        const a = Math.abs(x);
        const quantum = a < 6.103515625e-05 ? 5.960464477539063e-08 : 2 ** (floatExponent(a) - 10);
        const r = f32(rounded(a / quantum, 'toNearestOrEven') * quantum);
        const v = r > 65504 ? Infinity : r;
        return x < 0 ? -v : v;
    }
}

const SERVER_DEFAULTS = new Map(Object.entries({
    InnerRefractionAmount: -150, InnerRefractionHeight: 60,
    OuterRefractionAmount: 100, OuterRefractionHeight: 50,
    RefractionDistance0: -11, RefractionDistance1: -3, RefractionOpacity: 0.75,
    BlurRadius: 30,
    BlurOpacity0: 1, BlurOpacity1: 0.1, BlurOpacity2: 0.1, BlurOpacity3: 0.4,
    BlurDistance0: -450, BlurDistance1: -3, BlurDistance2: 0, BlurDistance3: 0,
    BleedAmount: 400, BleedHeight: 500, BleedBlurRadius: 100,
    BleedDistance0: -400, BleedDistance1: -42, BleedOpacity: 0.2, BleedDarkenBlend: 0,
    BleedColorMatrixWhite: 1, BleedColorMatrixBlack: 0, BleedColorMatrixSaturation: 1,
    FaceOpacity: 1,
    FaceColorMatrixWhite: 1, FaceColorMatrixBlack: 0, FaceColorMatrixSaturation: 1,
    FaceColorMatrixMaxLuma: 1, FaceColorMatrixMaxLumaSDR: 1,
    ShadowColorMatrixWhite: 1, ShadowColorMatrixBlack: 0, ShadowColorMatrixSaturation: 1,
    ShadowAmount: 200, ShadowHeight: 250, ShadowRadius: 25, ShadowBlurRadius: 25,
    ShadowOpacity: 1, ShadowDistanceOffset: -50, ShadowVibrancyContribution: 1,
    SDRShadowOpacity: 0,
    RingShadowOffset: 0, RingShadowStrokeWidth: 0, RingShadowBlurRadius: 0,
    RingShadowOpacity: 0, RingShadowMask: 1,
    KeyFillHighlightHeight: 0, KeyFillHighlightAngle: 0, KeyFillHighlightSpread: 0,
    KeyFillHighlightAmount: 0, KeyFillHighlightEffectOffset: 0, KeyFillHighlightColorBias: 0,
    BlurFillLightenOpacity: 0, BlurFillDarkenOpacity: 0, BlurFillNormalOpacity: 0,
    BlurFillBlurRadius: 0,
    AberrationAmount: 0, AberrationHeight: 20, AberrationOffset: 0, AberrationAngle: 0,
    SDRHoldingToneEnabled: 0, SDRHoldingToneWhite: 0.97,
    SDRGradientDistance0: -2.5, SDRGradientDistance1: -1.5,
    MaxHeadroom: 1.2, Clamp: 0, ClampPreserveHue: 0,
}));

export class MetalGlassInputs {
    constructor(numbers = new Map(), colors = new Map(), shadowOffset = null) {
        this.numbers = numbers;
        this.colors = colors;
        this.shadowOffset = shadowOffset;
    }

    clone() {
        return new MetalGlassInputs(new Map(this.numbers), new Map([...this.colors].map(([k, v]) => [k, v.slice()])), this.shadowOffset === null ? null : this.shadowOffset.slice());
    }
    equals(o) { return o instanceof MetalGlassInputs && eq(this.numbers, o.numbers) && eq(this.colors, o.colors) && eq(this.shadowOffset, o.shadowOffset); }
    hash() { return hashString(`${mapKey(this.numbers)}|${mapKey(this.colors)}|${this.shadowOffset?.join(',') ?? 'nil'}`); }

    static get serverDefaults() { return SERVER_DEFAULTS; }

    has(key) { return this.numbers.has(key); }

    num(key) {
        const v = this.numbers.get(key);
        if (v !== undefined) return v;
        if (key === 'KeyFillHighlightSpreadSDR') return this.num('KeyFillHighlightSpread');
        return SERVER_DEFAULTS.get(key) ?? 0;
    }

    color(key) { return this.colors.get(key) ?? null; }

    get(key) { return this.num(key); }
    set(key, newValue) { this.numbers.set(key, newValue); }
}

export class MetalGlassElement {
    constructor(frame, cornerRadius, continuous = true, gradientOvalization = 0.5) {
        this.frame = frame;
        this.cornerRadius = cornerRadius;
        this.continuous = continuous;
        this.gradientOvalization = gradientOvalization;
    }
    clone() { return new MetalGlassElement(this.frame.slice(), this.cornerRadius, this.continuous, this.gradientOvalization); }
    equals(o) {
        return o instanceof MetalGlassElement && eq(this.frame, o.frame) && this.cornerRadius === o.cornerRadius
            && this.continuous === o.continuous && this.gradientOvalization === o.gradientOvalization;
    }
    hash() { return hashString(`${this.frame.join(',')}|${this.cornerRadius}|${this.continuous}|${this.gradientOvalization}`); }
}

const RIM_KEYS = ['keyAngle', 'fillAngle', 'keySpread', 'fillSpread', 'keyHeight', 'fillHeight', 'keyAmount', 'fillAmount', 'curvature',
    'diffuseAmountScale', 'diffuseHeightScale', 'diffuseSpreadScale', 'keyColor', 'fillColor', 'opacity', 'matrix', 'clamp', 'backdropAware'];

export class MetalGlassRim {
    constructor() {
        this.keyAngle = 0;
        this.fillAngle = Math.PI;
        this.keySpread = 1.4944381720201447;
        this.fillSpread = 1.4944381720201447;
        this.keyHeight = 1;
        this.fillHeight = 1;
        this.keyAmount = 0.5;
        this.fillAmount = 0.5;
        this.curvature = 0.75;
        this.diffuseAmountScale = 0.15;
        this.diffuseHeightScale = 8;
        this.diffuseSpreadScale = 0.65;
        this.keyColor = [1, 1, 1, 1];
        this.fillColor = [1, 1, 1, 1];
        this.opacity = 1;
        this.matrix = [1.1202, -0.1894, -0.019, 0, 0.1471, -0.0563, 0.9871, -0.0191, 0, 0.1471,
            -0.0563, -0.1893, 1.1574, 0, 0.1471, 0, 0, 0, 1, 0];
        this.clamp = 1;
        this.backdropAware = false;
    }
    clone() {
        const r = Object.assign(new MetalGlassRim(), this);
        r.keyColor = this.keyColor.slice();
        r.fillColor = this.fillColor.slice();
        r.matrix = this.matrix.slice();
        return r;
    }
    equals(o) { return o instanceof MetalGlassRim && RIM_KEYS.every(k => eq(this[k], o[k])); }
    hash() { return hashString(RIM_KEYS.map(k => String(this[k])).join('|')); }
}

export class MetalGlassTint {
    constructor(matrix, clamp = 1.2, distances = [-1, 0, 10], alphas = [1, 1, 0], fillOffset = -0.5) {
        this.matrix = matrix;
        this.clamp = clamp;
        this.distances = distances;
        this.alphas = alphas;
        this.fillOffset = fillOffset;
        this.bezier = [0.60938, 0.00663, 0.47124, 0.99115];
    }
    clone() {
        const t = new MetalGlassTint(this.matrix.slice(), this.clamp, this.distances.slice(), this.alphas.slice(), this.fillOffset);
        t.bezier = this.bezier.slice();
        return t;
    }
    equals(o) {
        return o instanceof MetalGlassTint && eq(this.matrix, o.matrix) && this.clamp === o.clamp && eq(this.distances, o.distances)
            && eq(this.alphas, o.alphas) && this.fillOffset === o.fillOffset && eq(this.bezier, o.bezier);
    }
    hash() { return hashString(`${this.matrix.join(',')}|${this.clamp}|${this.distances.join(',')}|${this.alphas.join(',')}|${this.fillOffset}|${this.bezier.join(',')}`); }
}

const FOREGROUND_KEYS = ['refractionAmount', 'refractionHeight', 'refractionOffset', 'refractionAngle', 'aberrationAmount', 'aberrationHeight',
    'aberrationOffset', 'aberrationAngle', 'edgeStart', 'edgeEnd', 'edgeOpacityStart', 'edgeOpacityEnd'];

export class MetalGlassForeground {
    constructor() {
        this.refractionAmount = -150;
        this.refractionHeight = 100;
        this.refractionOffset = -10;
        this.refractionAngle = 0;
        this.aberrationAmount = -15;
        this.aberrationHeight = 20;
        this.aberrationOffset = 0;
        this.aberrationAngle = 0;
        this.edgeStart = -4.5;
        this.edgeEnd = -3;
        this.edgeOpacityStart = 0;
        this.edgeOpacityEnd = 1;
    }
    clone() { return Object.assign(new MetalGlassForeground(), this); }
    equals(o) { return o instanceof MetalGlassForeground && FOREGROUND_KEYS.every(k => this[k] === o[k]); }
    hash() { return hashString(FOREGROUND_KEYS.map(k => String(this[k])).join('|')); }

    static get contentLensing() {
        const f = new MetalGlassForeground();
        f.refractionAmount = -16;
        f.refractionHeight = 16;
        f.refractionOffset = -3.3;
        f.refractionAngle = 0;
        f.aberrationAmount = -5;
        f.aberrationHeight = 6.6;
        f.aberrationOffset = 0;
        f.aberrationAngle = Math.PI / 2;
        f.edgeStart = 0;
        f.edgeEnd = 0;
        f.edgeOpacityStart = 0;
        f.edgeOpacityEnd = 1;
        return f;
    }

    static contentOffscreen(r) {
        const x0 = intTrunc(Math.floor(r[0])) - 23, y0 = intTrunc(Math.floor(r[1])) - 23;
        const w = intTrunc(Math.ceil(r[2])) + 46, h = intTrunc(Math.ceil(r[3])) + 46;
        return [x0, y0, idiv(w + 63, 64) * 64, idiv(h + 63, 64) * 64];
    }

    static get none() {
        const f = new MetalGlassForeground();
        f.refractionAmount = 0;
        f.aberrationAmount = 0;
        f.edgeStart = 0; f.edgeEnd = 0; f.edgeOpacityStart = 0; f.edgeOpacityEnd = 0;
        return f;
    }
}

const OPTION_KEYS = ['captureFormat', 'pyramid', 'captureKernel', 'captureSnap', 'pyramidTexelScale', 'pyramidImpl', 'pyramidApronK', 'pyramidEdgeMode',
    'pyramidExtraOutset', 'pyramidYUp', 'pyramidCaptureFormat', 'pyramidNoBaseMip', 'pyramidLossy', 'captureLossy', 'compressionRule', 'drawRim',
    'drawGlass', 'headroom', 'caYUp', 'targetGamma'];

export class MetalGlassOptions {
    constructor() {
        this.captureFormat = 'rgba16f';
        this.pyramid = 'diamond13';
        this.captureKernel = 'bilinear';
        this.captureSnap = 'down';
        this.pyramidTexelScale = 1;
        this.pyramidImpl = 'apple';
        this.pyramidApronK = Math.sqrt(3.0);
        this.pyramidEdgeMode = 2;
        this.pyramidExtraOutset = 0;
        this.pyramidYUp = true;
        this.pyramidCaptureFormat = 'auto';
        this.pyramidNoBaseMip = -1;
        this.pyramidLossy = true;
        this.captureLossy = false;
        this.compressionRule = true;
        this.drawRim = true;
        this.drawGlass = true;
        this.headroom = 1;
        this.caYUp = true;
        this.targetGamma = 2.2;
    }
    clone() { return Object.assign(new MetalGlassOptions(), this); }
    equals(o) { return o instanceof MetalGlassOptions && OPTION_KEYS.every(k => this[k] === o[k]); }
    hash() { return hashString(OPTION_KEYS.map(k => String(this[k])).join('|')); }
}

export class MetalGlassScene {
    constructor(name, canvas = [400, 300], scale = 2, backdropScale = 0.5, marginWidth, smoothness = 8, elements, inputs,
        rim = new MetalGlassRim(), tint = null, renderOptions = new MetalGlassOptions()) {
        this.name = name;
        this.canvas = canvas;
        this.scale = scale;
        this.backdropScale = backdropScale;
        this.marginWidth = marginWidth;
        this.smoothness = smoothness;
        this.elements = elements;
        this.inputs = inputs;
        this.rim = rim;
        this.tint = tint;
        this.foreground = null;
        this.contentFill = null;
        this.renderOptions = renderOptions;
        this.shapeTransform = null;
        this.originPx = [0, 0];
    }

    clone() {
        const s = Object.create(MetalGlassScene.prototype);
        s.name = this.name;
        s.canvas = this.canvas.slice();
        s.scale = this.scale;
        s.backdropScale = this.backdropScale;
        s.marginWidth = this.marginWidth;
        s.smoothness = this.smoothness;
        s.elements = this.elements.map(e => e.clone());
        s.inputs = this.inputs.clone();
        s.rim = this.rim === null ? null : this.rim.clone();
        s.tint = this.tint === null ? null : this.tint.clone();
        s.foreground = this.foreground === null ? null : this.foreground.clone();
        s.contentFill = this.contentFill === null ? null : this.contentFill.clone();
        s.renderOptions = this.renderOptions.clone();
        s.shapeTransform = this.shapeTransform === null ? null : this.shapeTransform.slice();
        s.originPx = this.originPx.slice();
        return s;
    }

    equals(o) {
        return o instanceof MetalGlassScene && this.name === o.name && eq(this.canvas, o.canvas) && this.scale === o.scale
            && this.backdropScale === o.backdropScale && this.marginWidth === o.marginWidth && this.smoothness === o.smoothness
            && eq(this.elements, o.elements) && this.inputs.equals(o.inputs) && eq(this.rim, o.rim) && eq(this.tint, o.tint)
            && eq(this.foreground, o.foreground) && eq(this.contentFill, o.contentFill) && this.renderOptions.equals(o.renderOptions)
            && eq(this.shapeTransform, o.shapeTransform) && eq(this.originPx, o.originPx);
    }
    hash() { return hashString(`${this.name}|${this.canvas.join(',')}|${this.scale}|${this.elements.map(e => e.hash()).join(',')}|${this.inputs.hash()}`); }

    get unionFrame() {
        let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
        for (const e of this.elements) {
            x0 = smin(x0, e.frame[0]); y0 = smin(y0, e.frame[1]);
            x1 = smax(x1, e.frame[0] + e.frame[2]); y1 = smax(y1, e.frame[1] + e.frame[3]);
        }
        return [x0, y0, x1 - x0, y1 - y0];
    }

    offset(dx, dy, size) {
        const s = this.clone();
        s.canvas = size.slice();
        s.elements = this.elements.map(e => {
            const m = e.clone();
            m.frame = [e.frame[0] - dx, e.frame[1] - dy, e.frame[2], e.frame[3]];
            return m;
        });
        const X = this.shapeTransform;
        if (X !== null && X.length === 4) s.shapeTransform = [X[0] - dx, X[1] - dy, X[2], X[3]];
        return s;
    }
}

class RecipeStyle {
    constructor(name) {
        this.name = name;
        this.rawValue = name;
        Object.freeze(this);
    }
    static fromRaw(raw) { return RecipeStyle[raw] instanceof RecipeStyle ? RecipeStyle[raw] : null; }
    hash() { return hashString(this.rawValue); }
    toString() { return this.name; }
}
RecipeStyle.regular = new RecipeStyle('regular');
RecipeStyle.clear = new RecipeStyle('clear');

export class MetalGlassRecipe {
    constructor(dark = false, style = RecipeStyle.regular, keyWindow = true, subdued = false, interacting = false, tint = null, smoothness = 8) {
        this.dark = dark;
        this.style = style;
        this.keyWindow = keyWindow;
        this.subdued = subdued;
        this.interacting = interacting;
        this.tint = tint;
        this.smoothness = smoothness;
    }

    clone() {
        return new MetalGlassRecipe(this.dark, this.style, this.keyWindow, this.subdued, this.interacting, this.tint === null ? null : this.tint.clone(), this.smoothness);
    }
    equals(o) {
        return o instanceof MetalGlassRecipe && this.dark === o.dark && this.style === o.style && this.keyWindow === o.keyWindow
            && this.subdued === o.subdued && this.interacting === o.interacting && eq(this.tint, o.tint) && this.smoothness === o.smoothness;
    }

    static rimSpread(m) { return (80 + 10 * smin(1, smax(0, (m - 96) / 96))) * Math.PI / 180; }

    static edgeHighlight(scale) { return (scale > 2 ? 1.6 : 1) / scale; }

    static backdropScale(r, dark, clear, scale) {
        const q = dark ? 0.9661 : 0.9181;
        if (clear || r < 2 * q) return 0.5;
        if (r >= 4 * q) return 0.25;
        return scale >= 3 && r >= 3 * q ? 1.0 / 3 : 0.5;
    }

    static systemBlueTint(dark, alpha = 1) {
        if (dark) {
            return new MetalGlassTint([0.0434, 0.146, 0.0147, 0, -0.0306, 0.0142, 0.0477, 0.0048, 0, 0.5586,
                -0.008, -0.0268, -0.0027, 0, 1.0056, 0, 0, 0, alpha, 0], 1.2, undefined, undefined, 0);
        }
        if (alpha < 1) {
            return new MetalGlassTint([0, 0, 0, 0, 0, 0.0548, 0.1845, 0.0186, 0, 0.3107, 0.085, 0.2861, 0.0289, 0, 0.6,
                0, 0, 0, alpha, 0], 1.2, undefined, undefined, -0.5);
        }
        return new MetalGlassTint([0, 0, 0, 0, 0, 0.0524, 0.1761, 0.0178, 0, 0.2871, 0.085, 0.2861, 0.0289, 0, 0.6,
            0, 0, 0, 1, 0], 1.2, undefined, undefined, -0.5);
    }

    inputs(m, scale = 2) {
        const n = new Map(Object.entries({
            BleedDistance0: 1, BleedDistance1: 0, BlurDistance1: -1, BlurDistance2: 0, BlurDistance3: 0,
            BlurOpacity2: 0.5, BlurOpacity3: 1, BlurRadius: 5, BlurFillBlurRadius: 8, BlurFillNormalOpacity: 0.5,
            ClampPreserveHue: 0, FaceOpacity: 1, KeyFillHighlightAngle: Math.PI / 2,
            KeyFillHighlightEffectOffset: -0.5, KeyFillHighlightHeight: 0.5, KeyFillHighlightAmount: 0.4,
            KeyFillHighlightColorBias: -0.25, MaxHeadroom: 9999, RefractionDistance0: -1, RefractionDistance1: 0,
            RefractionOpacity: 0.6, RingShadowBlurRadius: 5, RingShadowMask: 1, RingShadowOffset: 8,
            RingShadowOpacity: 0.06, RingShadowStrokeWidth: 4, SDRGradientDistance0: 0, SDRGradientDistance1: 0,
            SDRHoldingToneEnabled: 0, SDRHoldingToneWhite: 1, SDRShadowOpacity: 0, ShadowAmount: 0,
            ShadowBlurRadius: 0, ShadowColorMatrixBlack: 0, ShadowColorMatrixSaturation: 1, ShadowColorMatrixWhite: 1,
            ShadowDistanceOffset: 0, ShadowHeight: 0, ShadowVibrancyContribution: 0,
        }));
        const colors = new Map([['ShadowColorMatrixFillColor', [0, 0, 0, 0.3]]]);
        const set = (k, v) => n.set(k, v);
        const t = smin(1, smax(0, (m - 64) / 96));
        set('BleedAmount', 0.35 * m);
        set('BleedHeight', 0.35 * m);
        set('BlurDistance0', -m / 2);
        set('BlurOpacity0', 0.8 * t);
        set('BlurOpacity1', 0.4 * t);
        set('InnerRefractionAmount', -smin(60, m / 2));
        set('InnerRefractionHeight', smin(20, m / 4));
        set('OuterRefractionAmount', smax(16, m / 4));
        set('OuterRefractionHeight', smax(16, m / 5));
        set('ShadowRadius', 4 + 20 * t);
        if (this.dark) {
            set('BleedColorMatrixBlack', 0.125); set('BleedColorMatrixSaturation', 1); set('BleedColorMatrixWhite', 0.5);
            set('BleedDarkenBlend', 0);
            set('BleedOpacity', 0.8 * t);
            set('BlurFillDarkenOpacity', 0.9); set('BlurFillLightenOpacity', 0);
            set('Clamp', 1.30831);
            set('FaceColorMatrixBlack', 0.125); set('FaceColorMatrixSaturation', 1.3); set('FaceColorMatrixWhite', 1.125);
            const ml = smax(0.35, 0.6 - 0.6 * t);
            set('FaceColorMatrixMaxLuma', ml); set('FaceColorMatrixMaxLumaSDR', ml);
            colors.set('FaceColorMatrixFillColor', [0, 0, 0, 0]);
            set('KeyFillHighlightSpread', 1.309); set('KeyFillHighlightSpreadSDR', 1.309);
            set('ShadowOpacity', 0.04 + 0.56 * t);
        } else {
            set('BleedColorMatrixBlack', 0.9); set('BleedColorMatrixSaturation', 1.2); set('BleedColorMatrixWhite', 1);
            set('BleedDarkenBlend', 1);
            set('BleedOpacity', 0.5 * t);
            set('BlurFillDarkenOpacity', 0); set('BlurFillLightenOpacity', 0.9);
            set('Clamp', 1.06961);
            set('FaceColorMatrixBlack', 0.4); set('FaceColorMatrixSaturation', 1.2); set('FaceColorMatrixWhite', 1.03);
            set('FaceColorMatrixMaxLuma', 1); set('FaceColorMatrixMaxLumaSDR', 0.94);
            colors.set('FaceColorMatrixFillColor', [1, 1, 1, 0.2]);
            set('KeyFillHighlightSpread', 1.67552); set('KeyFillHighlightSpreadSDR', 1.85005);
            set('ShadowOpacity', 0.04 + 0.36 * t);
        }
        set('BleedBlurRadius', (n.get('BleedOpacity') ?? 0) > 0 ? smin(160, 0.35 * m) : 0);

        if (this.style === RecipeStyle.clear) {
            for (const k of ['BleedAmount', 'BleedHeight', 'BleedBlurRadius', 'BleedOpacity', 'BlurFillBlurRadius',
                'BlurFillLightenOpacity', 'BlurFillDarkenOpacity', 'BlurFillNormalOpacity', 'RefractionOpacity',
                'RingShadowBlurRadius', 'RingShadowMask', 'RingShadowOffset', 'RingShadowOpacity',
                'RingShadowStrokeWidth', 'ShadowOpacity', 'ShadowRadius']) set(k, 0);
            set('BleedColorMatrixBlack', 0.75); set('BleedColorMatrixSaturation', 1.2); set('BleedColorMatrixWhite', 1);
            set('BleedDarkenBlend', 1);
            set('BlurOpacity0', 1); set('BlurOpacity1', 0.5); set('BlurRadius', 0.75);
            set('Clamp', 1.19175);
            set('FaceColorMatrixBlack', 0.125); set('FaceColorMatrixSaturation', 1.06); set('FaceColorMatrixWhite', 1.08);
            set('FaceColorMatrixMaxLuma', 1); set('FaceColorMatrixMaxLumaSDR', 1);
            colors.set('FaceColorMatrixFillColor', [1, 1, 1, 0]);
            set('KeyFillHighlightSpread', 1.309); set('KeyFillHighlightSpreadSDR', 1.309);
            set('InnerRefractionAmount', -smin(60, 0.65 * m)); set('InnerRefractionHeight', smin(20, 0.36 * m));
            set('OuterRefractionAmount', m / 5); set('OuterRefractionHeight', m / 8);
            set('ShadowAmount', smin(75, 0.625 * m)); set('ShadowHeight', 0.4 * m); set('ShadowColorMatrixSaturation', 1.2);
            colors.set('ShadowColorMatrixFillColor', [0, 0, 0, 0.1]);
        }
        if (!this.keyWindow || this.subdued) {
            for (const k of ['BleedBlurRadius', 'BleedOpacity', 'BlurDistance0', 'BlurDistance1', 'OuterRefractionAmount',
                'OuterRefractionHeight', 'RefractionOpacity', 'RingShadowOpacity', 'ShadowOpacity', 'ShadowRadius']) set(k, 0);
            set('SDRGradientDistance0', 1); set('SDRGradientDistance1', 1);
            if (this.style === RecipeStyle.clear) {
                set('BlurOpacity1', 1); set('BlurOpacity2', 1);
                set('BlurRadius', 5 + 5 * smin(1, smax(0, (m - 48) / 72)));
                set('Clamp', 1);
                set('FaceColorMatrixBlack', this.dark ? 0.05 : 0.2); set('FaceColorMatrixSaturation', 1);
                set('FaceColorMatrixWhite', this.dark ? 0.8 : 0.95);
                colors.set('FaceColorMatrixFillColor', [1, 1, 1, this.dark ? 0.05 : 0.1]);
            } else {
                set('BlurOpacity0', 0.4 + 0.4 * t); set('BlurOpacity1', 0.4 + 0.4 * t); set('BlurOpacity2', 1);
                set('KeyFillHighlightAmount', 0.5); set('KeyFillHighlightColorBias', -0.1875);
                set('KeyFillHighlightSpread', 2.0944); set('KeyFillHighlightSpreadSDR', 2.0944);
                if (this.dark) set('FaceColorMatrixBlack', 0.08); else { set('FaceColorMatrixWhite', 0.96); set('Clamp', 1); }
            }
        }
        const edge = MetalGlassRecipe.edgeHighlight(scale);
        set('KeyFillHighlightHeight', edge); set('KeyFillHighlightEffectOffset', -edge);
        if (scale > 2) set('KeyFillHighlightColorBias', (n.get('KeyFillHighlightColorBias') ?? 0) * 1.2);
        return new MetalGlassInputs(n, colors, [0, 8]);
    }

    scene(name = 'recipe', canvas = [400, 300], scale = 2, frames, layerScale = 1) {
        const m = (seqMin(frames.map(f => smin(f.frame[2], f.frame[3]))) ?? 100 * layerScale) / layerScale;
        const i = this.inputs(m, scale);
        const clear = this.style === RecipeStyle.clear;
        const flat = clear || !this.keyWindow || this.subdued;
        const ov = (flat || m <= 64) ? 0 : 0.5;
        const elements = frames.map(f => new MetalGlassElement(f.frame, f.cornerRadius, true, ov));
        const margin = (this.subdued && this.style === RecipeStyle.regular) ? 16
            : flat ? MetalGlassRecipe.edgeHighlight(scale) : (i.num('BleedOpacity') > 0 ? i.num('BleedAmount') : smax(16, m / 4));
        const rim = new MetalGlassRim();
        rim.keySpread = MetalGlassRecipe.rimSpread(m);
        rim.fillSpread = rim.keySpread;
        if (clear) {
            rim.matrix = [1.3192, -0.0478, -0.0047, 0, 0.2, -0.0142, 1.286, -0.0048, 0, 0.2, -0.0142, -0.0476, 1.329, 0, 0.2, 0, 0, 0, 1, 0];
        }
        if (!this.keyWindow || this.subdued) rim.opacity = 0;
        const fillBias = this.dark ? 0.9375 : -0.25;
        const fill = new MetalGlassTint([0.3125, 0, 0, 0, fillBias, 0, 0.3125, 0, 0, fillBias, 0, 0, 0.3125, 0, fillBias,
            0, 0, 0, this.interacting ? 0.1 : 0, 0], 0, [-1, 0, 10], [1, 1, 1], 0);
        const s = new MetalGlassScene(name, canvas, scale,
            MetalGlassRecipe.backdropScale(i.num('BlurOpacity0') * i.num('BlurRadius'), this.dark, clear, scale), margin,
            this.smoothness, elements, i, rim, this.tint);
        if (s.tint !== null && s.tint.fillOffset < 0) {
            s.tint = s.tint.clone();
            s.tint.fillOffset = -MetalGlassRecipe.edgeHighlight(scale);
        }
        s.contentFill = this.interacting ? fill : null;
        return s;
    }
}
MetalGlassRecipe.Style = RecipeStyle;

const GU = Object.freeze((() => {
    const u = {
        displacement_mat: 0, inner_refraction_amount: 4, inner_refraction_inv_height: 5, outer_refraction_amount: 6,
        outer_refraction_inv_height: 7, refraction_threshold0: 8, refraction_threshold1: 9, blur_radius: 10,
        edge_bleed_blur_radius: 11, edge_bleed_amount: 12, edge_bleed_inv_height: 13, shadow_amount: 14, shadow_inv_height: 15,
        shadow_offset: 16, shadow_blur_radius: 18, shadow_inv_radius: 19, face_cm0: 20, bleed_cm0: 32, shadow_cm0: 44,
        shadow_contribution: 56, shadow_face_opacity: 57, blur_alpha0: 58, blur_dist0: 62, edge_bleed_dist0: 66,
        edge_bleed_dist1: 67, edge_bleed_opacity: 68, face_opacity: 69, bleed_darken: 70, shadow_dist_offset: 72,
        shadow_opacity: 73, refraction_opacity: 74, holding_tone_opacity: 75, sdr_shadow_dist0: 76, sdr_shadow_inv: 77,
        ring_shadow_offset: 78, ring_shadow_stroke_width: 80, ring_shadow_radius: 81, ring_shadow_opacity: 82,
        ring_shadow_mask: 83, key_fill_highlight_dir: 84, key_fill_highlight_height: 86, key_fill_highlight_spread: 87,
        key_fill_highlight_amount: 88, key_fill_highlight_effect_offset: 89, key_fill_highlight_color_bias: 90,
        blur_fill_blur_radius: 91, blur_fill_lighten_opacity: 92, blur_fill_darken_opacity: 93, blur_fill_normal_opacity: 94,
        aberration_amount: 95, aberration_dir: 96, inv_aberration_height: 98, aberration_offset: 99, sdr_white_value: 100,
        clamp_limit: 101, face_color_matrix_max_luma_complement: 102, preserve_hue: 103, blur_fill_enabled: 104,
        stroke_mode: 105, highlight_extension: 106, wants_highlight_bias_correction: 107, sdf_arg: 108, sdf_tr: 112,
        sdf_arg2: 116, flag_c: 120, flag_r: 121, flag_e: 122, edr_scale: 123, shape_center: 124, capture_origin: 126,
        points_to_texels: 128, device_scale: 129, element_count: 130, smoothness: 131, canvas_size: 132, origin_px: 134,
        elements: 136, elementStride: 12, maxElements: 16,
    };
    u.shape_xform = u.elements + u.elementStride * u.maxElements;
    u.count = u.shape_xform + 4;
    return u;
})());

const UNIFORM_FIELD_NAMES = ['displacement_mat', 'inner_refraction_amount', 'inner_refraction_inv_height', 'outer_refraction_amount',
    'outer_refraction_inv_height', 'refraction_threshold0', 'refraction_threshold1', 'blur_radius', 'edge_bleed_blur_radius',
    'edge_bleed_amount', 'edge_bleed_inv_height', 'shadow_amount', 'shadow_inv_height', 'shadow_offset', 'shadow_blur_radius',
    'shadow_inv_radius', 'face_cm0', 'bleed_cm0', 'shadow_cm0', 'shadow_contribution', 'shadow_face_opacity', 'blur_alpha0',
    'blur_dist0', 'edge_bleed_dist0', 'edge_bleed_dist1', 'edge_bleed_opacity', 'face_opacity', 'bleed_darken',
    'shadow_dist_offset', 'shadow_opacity', 'refraction_opacity', 'holding_tone_opacity', 'sdr_shadow_dist0', 'sdr_shadow_inv',
    'ring_shadow_offset', 'ring_shadow_stroke_width', 'ring_shadow_radius', 'ring_shadow_opacity', 'ring_shadow_mask',
    'key_fill_highlight_dir', 'key_fill_highlight_height', 'key_fill_highlight_spread', 'key_fill_highlight_amount',
    'key_fill_highlight_effect_offset', 'key_fill_highlight_color_bias', 'blur_fill_blur_radius', 'blur_fill_lighten_opacity',
    'blur_fill_darken_opacity', 'blur_fill_normal_opacity', 'aberration_amount', 'aberration_dir', 'inv_aberration_height',
    'aberration_offset', 'sdr_white_value', 'clamp_limit', 'face_color_matrix_max_luma_complement', 'preserve_hue',
    'blur_fill_enabled', 'stroke_mode', 'highlight_extension', 'wants_highlight_bias_correction', 'sdf_arg', 'sdf_tr', 'sdf_arg2',
    'flag_c', 'flag_r', 'flag_e', 'edr_scale', 'shape_center', 'capture_origin', 'points_to_texels', 'device_scale',
    'element_count', 'smoothness', 'canvas_size', 'origin_px', 'elements'];

export class MetalGlassUniforms {
    static get fields() {
        return [...UNIFORM_FIELD_NAMES.map(k => [k, GU[k]]), ['element_stride', GU.elementStride], ['shape_xform', GU.shape_xform]];
    }
    static get metalDefines() {
        return MetalGlassUniforms.fields.map(f => `#define U_${f[0]} ${f[1]}`).join('\n');
    }
}
for (const [k, v] of Object.entries(GU)) MetalGlassUniforms[k] = v;

export class MetalGlassCapture {
    constructor(originPoints = [], width = 0, height = 0, texelsPerPoint = 0) {
        this.originPoints = originPoints;
        this.width = width;
        this.height = height;
        this.texelsPerPoint = texelsPerPoint;
    }

    static init$originPoints$width$height$texelsPerPoint(originPoints, width, height, texelsPerPoint) {
        return new MetalGlassCapture(originPoints, width, height, texelsPerPoint);
    }

    static init$scene(scene) {
        const u = scene.unionFrame;
        const m = scene.marginWidth;
        const s = scene.backdropScale * scene.scale;
        const snap = scene.renderOptions.captureSnap;
        const align = snap.startsWith('down') ? (parseDouble(snap.slice(4)) ?? 1) : 1;
        const lo = v => (snap === 'none' ? v : (snap === 'nearest' ? rounded(v) : Math.floor(v / align) * align));
        const hi = v => (snap === 'none' ? Math.ceil(v) : (snap === 'nearest' ? rounded(v) : Math.ceil(v)));
        const x0 = lo((u[0] - m) * s), y0 = lo((u[1] - m) * s);
        const x1 = hi((u[0] + u[2] + m) * s), y1 = hi((u[1] + u[3] + m) * s);
        return new MetalGlassCapture([x0 / s, y0 / s], Math.max(1, intTrunc(Math.ceil(x1 - x0))), Math.max(1, intTrunc(Math.ceil(y1 - y0))), s);
    }

    clone() { return new MetalGlassCapture(this.originPoints.slice(), this.width, this.height, this.texelsPerPoint); }
    equals(o) {
        return o instanceof MetalGlassCapture && eq(this.originPoints, o.originPoints) && this.width === o.width && this.height === o.height
            && this.texelsPerPoint === o.texelsPerPoint;
    }
    hash() { return hashString(`${this.originPoints.join(',')}|${this.width}|${this.height}|${this.texelsPerPoint}`); }
}

export class MetalGlassVariant {
    constructor(c, r, e) {
        this.c = c;
        this.r = r;
        this.e = e;
    }
    clone() { return new MetalGlassVariant(this.c, this.r, this.e); }
    equals(o) { return o instanceof MetalGlassVariant && this.c === o.c && this.r === o.r && this.e === o.e; }

    get name() {
        const { c, r, e } = this;
        if (!c && !r && !e) return 'minimal';
        if (c && !r && !e) return 'c';
        if (!c && r && !e) return 'r';
        if (!c && !r && e) return 'e';
        if (c && !r && e) return 'ce';
        if (c && r && !e) return 'cr';
        if (!c && r && e) return 're';
        return 'all';
    }
}

const RGB_TO_YCC = [[0.2126, 0.7152, 0.0722, 0, 0], [-0.1146, -0.3854, 0.5, 0, 0.5],
    [0.5, -0.4542, -0.0458, 0, 0.5], [0, 0, 0, 1, 0]];
const YCC_TO_RGB = [[1, 0, 1.5748, 0, -0.7874], [1, -0.187324, -0.468124, 0, 0.327724],
    [1, 1.8556, 0, 0, -0.9278], [0, 0, 0, 1, 0]];

export class MetalGlassColorMatrix {
    constructor(rows) { this.rows = rows; }
    clone() { return new MetalGlassColorMatrix(this.rows.map(r => r.slice())); }
    equals(o) { return o instanceof MetalGlassColorMatrix && eq(this.rows, o.rows); }

    static get identity() { return new MetalGlassColorMatrix([[1, 0, 0, 0, 0], [0, 1, 0, 0, 0], [0, 0, 1, 0, 0]]); }
    static get luma() { return [0.2126, 0.7152, 0.0722]; }
    static get rgbToYcc() { return RGB_TO_YCC.map(r => r.slice()); }
    static get yccToRgb() { return YCC_TO_RGB.map(r => r.slice()); }

    static concat(a, b) {
        const o = [0, 1, 2, 3].map(() => [0, 0, 0, 0, 0]);
        for (let i = 0; i < 4; i++) {
            for (let j = 0; j < 5; j++) {
                let v = 0.0;
                for (let k = 0; k < 4; k++) v += a[i][k] * b[k][j];
                if (j === 4) v += a[i][4];
                o[i][j] = v;
            }
        }
        return o;
    }

    static yccComposite(white, black, saturation, fill) {
        const s = saturation;
        const levels = [[white - black, 0, 0, 0, black], [0, 1, 0, 0, 0], [0, 0, 1, 0, 0], [0, 0, 0, 1, 0]];
        const sat = [[1, 0, 0, 0, 0], [0, s, 0, 0, 0.5 - 0.5 * s], [0, 0, s, 0, 0.5 - 0.5 * s], [0, 0, 0, 1, 0]];
        const concat = MetalGlassColorMatrix.concat;
        const t = concat(YCC_TO_RGB, concat(sat, concat(levels, RGB_TO_YCC)));
        if (fill !== null && fill !== undefined && fill.length >= 4) {
            const a = fill[3];
            for (let i = 0; i < 4; i++) for (let j = 0; j < 5; j++) t[i][j] *= (1 - a);
            for (let i = 0; i < 3; i++) t[i][4] += fill[i] * a;
            t[3][3] += a;
        }
        return new MetalGlassColorMatrix(t.slice(0, 3));
    }

    get shaderRows() { return this.rows.map(r => [r[0], r[1], r[2], r[4]]); }
}

export class MetalGlassPacker {
    static clamp01(x) { return smin(1, smax(0, x)); }

    static shadowVibrancyContribution(i) {
        return i.num('ShadowOpacity') <= 0 ? 0 : i.num('ShadowVibrancyContribution');
    }

    static blurFillOpacities(i) {
        const clamp01 = MetalGlassPacker.clamp01;
        let l = clamp01(i.num('BlurFillLightenOpacity'));
        let d = clamp01(i.num('BlurFillDarkenOpacity'));
        const s = l + d;
        if (s > 1) { l /= s; d /= s; }
        return { lighten: l, darken: d, normal: clamp01(i.num('BlurFillNormalOpacity')) };
    }

    static flags(i) {
        const e = i.num('BleedOpacity') !== 0 || i.num('AberrationAmount') !== 0 || MetalGlassPacker.shadowVibrancyContribution(i) !== 0;
        const ops = [i.num('BlurOpacity0'), i.num('BlurOpacity1'), i.num('BlurOpacity2'), i.num('BlurOpacity3')];
        const r = i.num('InnerRefractionAmount') !== 0 || i.num('OuterRefractionAmount') !== 0
            || (i.num('BlurRadius') !== 0 && !(ops[0] === ops[1] && ops[1] === ops[2] && ops[2] === ops[3]));
        const f = MetalGlassPacker.blurFillOpacities(i);
        const fillEnabled = f.lighten > 0 || f.darken > 0 || f.normal > 0;
        const c = i.num('RingShadowOpacity') !== 0 || fillEnabled || i.num('KeyFillHighlightHeight') !== 0;
        return new MetalGlassVariant(c, r, e);
    }

    static hdrFactor(i, headroom) {
        const mh = i.num('MaxHeadroom');
        if (!(mh > 1.0000001)) return 1;
        const h = smin(headroom, mh);
        return (h < 1 ? 0 : h - 1) / (mh - 1);
    }

    static sdfArgs(e) {
        const hw = e.frame[2] / 2, hh = e.frame[3] / 2;
        const r = smin(smax(0.01, e.cornerRadius), smin(hw, hh));
        const rr = e.continuous ? -r : r;
        const sm = h => (rr < 0 ? MetalGlassPacker.clamp01((-1.528665 - h / rr) * -1.8915572) : 1);
        return { arg: [f32(hw), f32(hh), 4, f32(e.gradientOvalization)], tr: [1, 0, 0, 1], arg2: [f32(sm(hw)), f32(sm(hh)), f32(r), 0] };
    }

    static shadowFillAlpha(i, hdr) {
        const a = i.color('ShadowColorMatrixFillColor')?.[3] ?? 0;
        const sdr = i.num('SDRShadowOpacity');
        return sdr > 0 ? a + sdr * (1 - hdr) : a;
    }

    static pack(scene, capture) {
        const clamp01 = MetalGlassPacker.clamp01;
        const i = scene.inputs;
        const u = new Array(GU.count).fill(0);
        const set = (k, v) => { u[k] = f32(v); };
        const S = capture.texelsPerPoint;
        const K = S * 1.6;
        const hdr = MetalGlassPacker.hdrFactor(i, scene.renderOptions.headroom);

        set(GU.displacement_mat + 0, S / capture.width);
        set(GU.displacement_mat + 1, 0);
        set(GU.displacement_mat + 2, 0);
        set(GU.displacement_mat + 3, S / capture.height);
        set(GU.inner_refraction_amount, i.num('InnerRefractionAmount'));
        set(GU.inner_refraction_inv_height, 1 / i.num('InnerRefractionHeight'));
        set(GU.outer_refraction_amount, i.num('OuterRefractionAmount'));
        set(GU.outer_refraction_inv_height, 1 / i.num('OuterRefractionHeight'));
        set(GU.refraction_threshold0, i.num('RefractionDistance0'));
        set(GU.refraction_threshold1, i.num('RefractionDistance1'));
        set(GU.blur_radius, i.num('BlurRadius') * K);
        const bleedBlur = i.num('BleedOpacity') > 0 ? 0.5 * i.num('BleedBlurRadius') : 0;
        set(GU.edge_bleed_blur_radius, bleedBlur * K);
        set(GU.edge_bleed_amount, i.num('BleedAmount'));
        set(GU.edge_bleed_inv_height, 1 / i.num('BleedHeight'));
        set(GU.shadow_amount, i.num('ShadowAmount'));
        set(GU.shadow_inv_height, 1 / i.num('ShadowHeight'));
        const so = i.shadowOffset ?? [0, 10];
        set(GU.shadow_offset + 0, -so[0]);
        set(GU.shadow_offset + 1, -so[1]);
        const svc = MetalGlassPacker.shadowVibrancyContribution(i);
        const shadowBlur = (i.num('ShadowOpacity') * svc) > 0 ? 0.5 * i.num('ShadowBlurRadius') : 0;
        set(GU.shadow_blur_radius, shadowBlur * K);
        set(GU.shadow_inv_radius, 1 / i.num('ShadowRadius'));

        const cm = (prefix, base, fill) => {
            const m = MetalGlassColorMatrix.yccComposite(i.num(prefix + 'White'), i.num(prefix + 'Black'),
                i.num(prefix + 'Saturation'), fill ? i.color(prefix + 'FillColor') : null);
            m.shaderRows.forEach((row, r) => { for (let c = 0; c < 4; c++) set(base + r * 4 + c, row[c]); });
        };
        cm('FaceColorMatrix', GU.face_cm0, true);
        cm('BleedColorMatrix', GU.bleed_cm0, true);
        {
            const f = (i.color('ShadowColorMatrixFillColor') ?? [0, 0, 0, 0]).slice();
            f[3] = MetalGlassPacker.shadowFillAlpha(i, hdr);
            const m = MetalGlassColorMatrix.yccComposite(i.num('ShadowColorMatrixWhite'), i.num('ShadowColorMatrixBlack'),
                i.num('ShadowColorMatrixSaturation'), f);
            m.shaderRows.forEach((row, r) => { for (let c = 0; c < 4; c++) set(GU.shadow_cm0 + r * 4 + c, row[c]); });
        }
        set(GU.shadow_contribution, svc);
        set(GU.shadow_face_opacity, MetalGlassPacker.shadowFillAlpha(i, hdr));
        const op = [0, 1, 2, 3].map(k => i.num(`BlurOpacity${k}`));
        set(GU.blur_alpha0 + 0, op[0]);
        set(GU.blur_alpha0 + 1, op[0] - op[1]);
        set(GU.blur_alpha0 + 2, op[1] - op[2]);
        set(GU.blur_alpha0 + 3, op[2] - op[3]);
        for (let k = 0; k < 4; k++) set(GU.blur_dist0 + k, i.num(`BlurDistance${k}`));
        set(GU.edge_bleed_dist0, i.num('BleedDistance0'));
        set(GU.edge_bleed_dist1, i.num('BleedDistance1'));
        set(GU.edge_bleed_opacity, clamp01(i.num('BleedOpacity')));
        set(GU.face_opacity, clamp01(i.num('FaceOpacity')));
        const darken = i.num('BleedDarkenBlend') !== 0;
        set(GU.bleed_darken + 0, darken ? 1 : -1);
        set(GU.bleed_darken + 1, darken ? 0 : 1);
        set(GU.shadow_dist_offset, i.num('ShadowDistanceOffset'));
        set(GU.shadow_opacity, clamp01(i.num('ShadowOpacity')));
        set(GU.refraction_opacity, i.num('RefractionOpacity'));
        set(GU.holding_tone_opacity, i.num('SDRHoldingToneEnabled') !== 0 ? 1 - hdr : 0);
        const g0 = i.num('SDRGradientDistance0'), g1 = i.num('SDRGradientDistance1');
        set(GU.sdr_shadow_dist0, g0);
        set(GU.sdr_shadow_inv, Math.abs(g1 - g0) < 1e-4 ? 10000 : 1 / (g1 - g0));
        set(GU.ring_shadow_offset + 0, 0);
        set(GU.ring_shadow_offset + 1, -i.num('RingShadowOffset'));
        set(GU.ring_shadow_stroke_width, i.num('RingShadowStrokeWidth'));
        set(GU.ring_shadow_radius, i.num('RingShadowBlurRadius'));
        set(GU.ring_shadow_opacity, clamp01(i.num('RingShadowOpacity')));
        set(GU.ring_shadow_mask, i.num('RingShadowMask'));
        const th = i.num('KeyFillHighlightAngle');
        set(GU.key_fill_highlight_dir + 0, Math.sin(th));
        set(GU.key_fill_highlight_dir + 1, -Math.cos(th));
        set(GU.key_fill_highlight_height, i.num('KeyFillHighlightHeight'));
        const spread = i.num('KeyFillHighlightSpreadSDR') + (i.num('KeyFillHighlightSpread') - i.num('KeyFillHighlightSpreadSDR')) * hdr;
        set(GU.key_fill_highlight_spread, Math.cos(spread));
        const amt = i.num('KeyFillHighlightAmount');
        set(GU.key_fill_highlight_amount, amt !== 0 ? 1 / amt - 2 : 0);
        const eo = i.num('KeyFillHighlightEffectOffset');
        set(GU.key_fill_highlight_effect_offset, eo);
        const bias = i.num('KeyFillHighlightColorBias');
        set(GU.key_fill_highlight_color_bias, bias);
        const f = MetalGlassPacker.blurFillOpacities(i);
        const fillEnabled = f.lighten > 0 || f.darken > 0 || f.normal > 0;
        set(GU.blur_fill_blur_radius, fillEnabled ? i.num('BlurFillBlurRadius') * K : 0);
        set(GU.blur_fill_lighten_opacity, f.lighten);
        set(GU.blur_fill_darken_opacity, f.darken);
        set(GU.blur_fill_normal_opacity, f.normal);
        set(GU.aberration_amount, i.num('AberrationAmount'));
        const phi = i.num('AberrationAngle');
        set(GU.aberration_dir + 0, Math.cos(phi));
        set(GU.aberration_dir + 1, Math.sin(phi));
        set(GU.inv_aberration_height, 1 / i.num('AberrationHeight'));
        set(GU.aberration_offset, i.num('AberrationOffset'));
        set(GU.sdr_white_value, i.num('SDRHoldingToneWhite'));
        const clampIn = i.num('Clamp');
        set(GU.clamp_limit, clampIn > 0 ? Math.pow(clampIn, 1 / scene.renderOptions.targetGamma) : 0);
        const maxLuma = i.num('FaceColorMatrixMaxLumaSDR') + (i.num('FaceColorMatrixMaxLuma') - i.num('FaceColorMatrixMaxLumaSDR')) * hdr;
        set(GU.face_color_matrix_max_luma_complement, 1 - clamp01(maxLuma));
        set(GU.preserve_hue, i.num('ClampPreserveHue') !== 0 ? 1 : 0);
        set(GU.blur_fill_enabled, fillEnabled ? 1 : 0);
        const h = i.num('KeyFillHighlightHeight');
        set(GU.stroke_mode, (eo < 0 && Math.abs(h + eo) < 0.001) ? 1 : 0);
        set(GU.highlight_extension, eo < 0 ? 1 : 0);
        set(GU.wants_highlight_bias_correction, bias !== 0 ? 1 : 0);

        const fl = MetalGlassPacker.flags(i);
        set(GU.flag_c, fl.c ? 1 : 0);
        set(GU.flag_r, fl.r ? 1 : 0);
        set(GU.flag_e, fl.e ? 1 : 0);
        set(GU.edr_scale, 1);

        const e0 = scene.elements[0];
        const s0 = MetalGlassPacker.sdfArgs(e0);
        for (let k = 0; k < 4; k++) {
            u[GU.sdf_arg + k] = s0.arg[k];
            u[GU.sdf_tr + k] = s0.tr[k];
            u[GU.sdf_arg2 + k] = s0.arg2[k];
        }
        set(GU.shape_center + 0, e0.frame[0] + e0.frame[2] / 2);
        set(GU.shape_center + 1, e0.frame[1] + e0.frame[3] / 2);
        set(GU.capture_origin + 0, capture.originPoints[0]);
        set(GU.capture_origin + 1, capture.originPoints[1]);
        set(GU.points_to_texels, S);
        set(GU.device_scale, scene.scale);
        const n = Math.min(GU.maxElements, scene.elements.length);
        const X = scene.shapeTransform;
        if (X !== null && X.length === 4 && X[2] > 0 && X[3] > 0 && (X[2] !== 1 || X[3] !== 1)) {
            for (let k = 0; k < 4; k++) set(GU.shape_xform + k, X[k]);
        }
        set(GU.element_count, n);
        set(GU.smoothness, scene.smoothness);
        scene.elements.slice(0, n).forEach((e, index) => {
            const a = MetalGlassPacker.sdfArgs(e);
            const b = GU.elements + index * GU.elementStride;
            set(b + 0, e.frame[0] + e.frame[2] / 2);
            set(b + 1, e.frame[1] + e.frame[3] / 2);
            for (let k = 0; k < 4; k++) {
                u[b + 4 + k] = a.arg[k];
                u[b + 8 + k] = a.arg2[k];
            }
        });
        set(GU.canvas_size + 0, scene.canvas[0]);
        set(GU.canvas_size + 1, scene.canvas[1]);
        set(GU.origin_px + 0, scene.originPx[0]);
        set(GU.origin_px + 1, scene.originPx[1]);
        for (let k = GU.face_cm0; k < GU.shadow_cm0 + 12; k++) u[k] = MetalGlassHalf.round(u[k]);
        for (let k = GU.blur_alpha0; k < GU.aberration_dir + 2; k++) u[k] = MetalGlassHalf.round(u[k]);
        return u;
    }
}

export class MetalGlassTintPacker {
    static pack(t, gamma = 1, offscreen8 = false) {
        const v = new Array(36).fill(0);
        for (let k = 0; k < Math.min(20, t.matrix.length); k++) v[k] = f32(t.matrix[k]);
        v[20] = f32(t.clamp > 0 ? Math.pow(t.clamp, 1 / gamma) : 0);
        for (let k = 0; k < 3; k++) {
            v[22 + k] = f32(t.distances[Math.min(k, t.distances.length - 1)]);
            v[25 + k] = f32(t.alphas[Math.min(k, t.alphas.length - 1)]);
        }
        v[28] = f32(t.fillOffset);
        for (let k = 0; k < 4; k++) v[29 + k] = f32(t.bezier[k]);
        v[33] = offscreen8 ? 1 : 0;
        if (offscreen8) for (let k = 0; k <= 20; k++) v[k] = MetalGlassHalf.round(v[k]);
        return v;
    }
}

export class MetalGlassForegroundPacker {
    static pack(f, scale, width, height) {
        const v = new Array(22).fill(0);
        v[0] = f32(scale / width); v[3] = f32(scale / height);
        v[4] = f32(f.refractionAmount); v[5] = f32(1 / f.refractionHeight); v[6] = f32(f.refractionOffset);
        v[7] = f32(f.aberrationAmount); v[8] = f32(1 / f.aberrationHeight); v[9] = f32(f.aberrationOffset);
        v[10] = f32(Math.cos(f.aberrationAngle)); v[11] = f32(Math.sin(f.aberrationAngle));
        v[12] = f32(f.edgeStart); v[13] = f32(f.edgeEnd);
        v[14] = f32(smin(1, smax(0, f.edgeOpacityStart))); v[15] = f32(smin(1, smax(0, f.edgeOpacityEnd)));
        v[16] = f32(Math.cos(f.refractionAngle)); v[17] = f32(Math.sin(f.refractionAngle));
        return v;
    }
}

export class MetalGlassRimPacker {
    static pack(r, effectOffset = 0, gamma = 1) {
        const v = new Array(52).fill(0);
        for (let k = 0; k < Math.min(20, r.matrix.length); k++) v[k] = f32(r.matrix[k]);
        v[20] = f32(r.clamp > 0 ? Math.pow(r.clamp, 1 / gamma) : 0);
        v[21] = 0;
        const kH = r.keyHeight, kS = r.keySpread, kA = r.keyAngle;
        const fH = r.fillHeight, fS = r.fillSpread, fA = r.fillAngle;
        const dHS = r.diffuseHeightScale, dSS = r.diffuseSpreadScale, dAS = r.diffuseAmountScale;
        const P0 = [kH, Math.cos(kS), 1 / r.keyAmount - 2, Math.sin(kA)];
        const P1 = [-Math.cos(kA), fH, Math.cos(fS), 1 / r.fillAmount - 2];
        const P2 = [Math.sin(fA), -Math.cos(fA), r.curvature, effectOffset];
        const P3 = [dHS * kH, Math.cos(dSS * kS), 1 / (dAS * r.keyAmount) - 2, dHS * fH];
        const P4 = [Math.cos(dSS * fS), 1 / (dAS * r.fillAmount) - 2, 1, 0];
        [...P0, ...P1, ...P2, ...P3, ...P4].forEach((x, k) => { v[22 + k] = f32(x); });
        for (let k = 0; k < 4; k++) {
            v[42 + k] = f32(k < 3 ? r.keyColor[k] * r.keyColor[3] : r.keyColor[3]);
            v[46 + k] = f32(k < 3 ? r.fillColor[k] * r.fillColor[3] : r.fillColor[3]);
        }
        v[50] = f32(r.opacity);
        return v;
    }
}

export class MetalGlassSDF {
    static roundedRect(p, center, half, radius) {
        const r = smax(0, smin(radius, smin(half.w, half.h)));
        const qx = Math.abs(p.x - center.x) - (half.w - r);
        const qy = Math.abs(p.y - center.y) - (half.h - r);
        const ox = smax(qx, 0), oy = smax(qy, 0);
        return Math.sqrt(ox * ox + oy * oy) + smin(smax(qx, qy), 0) - r;
    }

    static smoothUnion(a, b, k0) {
        const k = k0 * smin(1, smax(0, 0.5 - 0.5 * (a.nx * b.nx + a.ny * b.ny)));
        if (k <= 0) return a.d <= b.d ? a : b;
        const t = smin(1, smax(0, (b.d - a.d) * 0.5 / k + 0.5));
        const d = b.d + (a.d - b.d) * t - k * t * (1 - t);
        return { d, nx: b.nx + (a.nx - b.nx) * t, ny: b.ny + (a.ny - b.ny) * t };
    }

    static distance(p, elements, smoothness) {
        const roundedRect = MetalGlassSDF.roundedRect;
        const one = e => {
            const c = { x: e.frame[0] + e.frame[2] / 2, y: e.frame[1] + e.frame[3] / 2 };
            const half = { w: e.frame[2] / 2, h: e.frame[3] / 2 };
            const d = roundedRect(p, c, half, e.cornerRadius);
            const eps = 0.01;
            const dx = roundedRect({ x: p.x + eps, y: p.y }, c, half, e.cornerRadius) - d;
            const dy = roundedRect({ x: p.x, y: p.y + eps }, c, half, e.cornerRadius) - d;
            const l = smax(1e-9, Math.sqrt(dx * dx + dy * dy));
            return { d, nx: dx / l, ny: dy / l };
        };
        if (elements.length === 0) return Infinity;
        let a = one(elements[0]);
        for (const e of elements.slice(1)) a = MetalGlassSDF.smoothUnion(a, one(e), smoothness);
        return a.d;
    }
}

export class MetalGlassPyramidPlan {
    constructor(scene) {
        const opts = scene.renderOptions;
        const i = scene.inputs;
        const c = scene.scale * scene.backdropScale;
        this.c = c;
        this.cpx = 1 / scene.backdropScale;
        this.downsampleCapture = this.cpx > 2 + 1e-9;
        const eps = 1e-6;
        this.yUp = opts.pyramidYUp;
        const u = scene.unionFrame;
        if (this.yUp) u[1] = scene.canvas[1] - u[1] - u[3];
        const m = scene.marginWidth + opts.pyramidExtraOutset;
        const lo = [u[0] - m, u[1] - m], hi = [u[0] + u[2] + m, u[1] + u[3] + m];
        const win = [0, 1].map(k => intTrunc(Math.floor(scene.canvas[k] * c + eps)));
        this.windowTexels = win;
        const u0 = [0, 1].map(k => Math.max(0, intTrunc(Math.ceil((lo[k] - 2) * c - eps))));
        const u1 = [0, 1].map(k => Math.min(win[k], intTrunc(Math.floor((hi[k] + 2) * c + eps))));
        this.capOrigin = u0;
        this.capSize = [0, 1].map(k => Math.max(1, u1[k] - u0[k]));
        const ops = [0, 1, 2, 3].map(k => i.num(`BlurOpacity${k}`));
        const shadowVibrancy = i.num('ShadowOpacity') * MetalGlassPacker.shadowVibrancyContribution(i) > 0;
        this.noBaseMip = opts.pyramidNoBaseMip >= 0 ? opts.pyramidNoBaseMip === 1
            : (!shadowVibrancy && 1.6 * c * i.num('BlurRadius') * (seqMin(ops) ?? 0) >= 2);
        switch (opts.pyramidCaptureFormat) {
            case '8': this.captureHalf = false; break;
            case '16f': this.captureHalf = true; break;
            default: this.captureHalf = this.downsampleCapture && !this.noBaseMip && i.num('MaxHeadroom') < 9999;
        }
        const radiusL0 = 1.6 * c * MetalGlassPyramidPlan.maxBlurRadiusPoints(i);
        this.radiusL0 = radiusL0;
        const nTop = radiusL0 > 2 ? Math.max(1, intTrunc(Math.ceil(Math.log2(radiusL0) - 1e-9))) : 1;
        this.nTop = nTop;
        this.mips = Math.max(1, nTop + 1 - (this.noBaseMip ? 1 : 0));
        const grid = Math.max(1, intTrunc(rounded(smin(Math.pow(2, nTop + 1), 64) / Math.pow(2, Math.floor(Math.log2(this.cpx) + 1e-9)))));
        this.grid = grid;
        const apron = opts.pyramidApronK * radiusL0;
        this.apron = apron;
        const o = [0, 1].map(k => intTrunc(Math.floor((u0[k] - apron) / grid + eps)) * grid);
        this.l0Origin = o;
        const q = 64 * (this.noBaseMip ? 2 : 1);
        this.dst0 = [0, 1].map(k => {
            const ext = u1[k] + apron - o[k];
            return Math.max(q, intTrunc(Math.ceil(ext / q - eps)) * q);
        });
        this.extent = [0, 1].map(k => u1[k] + apron - o[k]);
    }

    clone() {
        const p = Object.assign(Object.create(MetalGlassPyramidPlan.prototype), this);
        for (const k of ['windowTexels', 'capOrigin', 'capSize', 'l0Origin', 'dst0', 'extent']) p[k] = this[k].slice();
        return p;
    }
    equals(o) {
        return o instanceof MetalGlassPyramidPlan && ['c', 'cpx', 'downsampleCapture', 'yUp', 'windowTexels', 'capOrigin', 'capSize', 'l0Origin', 'dst0',
            'noBaseMip', 'mips', 'nTop', 'radiusL0', 'apron', 'grid', 'captureHalf', 'extent'].every(k => eq(this[k], o[k]));
    }

    get skipsPyramid() { return this.radiusL0 <= 0; }
    get pyramidBounds() { return this.extent.map(e => intTrunc(Math.ceil(e / this.grid - 1e-6)) * this.grid); }
    static lossyBounds(b) { return b[0] % 16 === 0 && b[1] % 4 === 0; }
    get captureLossyByRule() { return !this.captureHalf && MetalGlassPyramidPlan.lossyBounds(this.capSize); }
    get pyramidLossyByRule() { return MetalGlassPyramidPlan.lossyBounds(this.noBaseMip ? this.pyramidBounds.map(b => idiv(b, 2)) : this.pyramidBounds); }

    get texCoordBase() { return [this.l0Origin[0] - this.capOrigin[0], this.l0Origin[1] - this.capOrigin[1]]; }
    get capOriginCanvas() { return this.yUp ? [this.capOrigin[0], this.windowTexels[1] - this.capOrigin[1] - this.capSize[1]] : this.capOrigin.slice(); }
    get l0OriginCanvas() { return this.yUp ? [this.l0Origin[0], this.windowTexels[1] - this.l0Origin[1] - this.dst0[1]] : this.l0Origin.slice(); }
    get texCoordBaseCanvas() {
        const l = this.l0OriginCanvas, c = this.capOriginCanvas;
        return [l[0] - c[0], l[1] - c[1]];
    }

    get storedSize() { return this.noBaseMip ? [idiv(this.dst0[0], 2), idiv(this.dst0[1], 2)] : this.dst0.slice(); }

    get geometry() {
        const c = this.c;
        if (this.skipsPyramid) {
            const o = this.capOriginCanvas;
            return new MetalGlassCapture([o[0] / c, o[1] / c], this.capSize[0], this.capSize[1], c);
        }
        const o = this.l0OriginCanvas, s = this.storedSize;
        return new MetalGlassCapture([o[0] / c, o[1] / c], s[0], s[1], this.noBaseMip ? c / 2 : c);
    }

    static maxBlurRadiusPoints(i) {
        let r = i.num('BlurRadius');
        if (i.num('BleedOpacity') > 0) r = smax(r, 0.5 * i.num('BleedBlurRadius'));
        if (i.num('ShadowOpacity') * MetalGlassPacker.shadowVibrancyContribution(i) > 0) r = smax(r, 0.5 * i.num('ShadowBlurRadius'));
        const f = MetalGlassPacker.blurFillOpacities(i);
        if (f.lighten > 0 || f.darken > 0 || f.normal > 0) r = smax(r, i.num('BlurFillBlurRadius'));
        return smax(0, r);
    }
}

const LENS_NUMBERS = new Map(Object.entries({
    BleedAmount: 0, BleedBlurRadius: 0, BleedColorMatrixBlack: 0, BleedColorMatrixSaturation: 1, BleedColorMatrixWhite: 1,
    BleedDarkenBlend: 1, BleedDistance0: 1, BleedDistance1: 0, BleedHeight: 0, BleedOpacity: 0, BlurDistance0: -10,
    BlurDistance1: 0, BlurDistance2: 0, BlurDistance3: 0, BlurFillBlurRadius: 0, BlurFillDarkenOpacity: 0,
    BlurFillLightenOpacity: 0, BlurFillNormalOpacity: 0, BlurOpacity0: 0, BlurOpacity1: 0, BlurOpacity2: 0, BlurOpacity3: 0,
    BlurRadius: 0, FaceColorMatrixBlack: 0, FaceColorMatrixMaxLuma: 1, FaceColorMatrixMaxLumaSDR: 1, FaceColorMatrixSaturation: 1,
    FaceColorMatrixWhite: 1, FaceOpacity: 1, InnerRefractionAmount: -6.6, InnerRefractionHeight: 4.4, KeyFillHighlightAmount: 0.5,
    KeyFillHighlightAngle: Math.PI / 2, KeyFillHighlightColorBias: -0.3, KeyFillHighlightEffectOffset: -1, KeyFillHighlightHeight: 1,
    KeyFillHighlightSpread: Math.PI / 2, KeyFillHighlightSpreadSDR: 2.0943951023931953, MaxHeadroom: 9999, OuterRefractionAmount: 0,
    OuterRefractionHeight: 0, RefractionDistance0: -1, RefractionDistance1: 0, RefractionOpacity: 0, RingShadowBlurRadius: 3,
    RingShadowMask: 0, RingShadowOffset: 8, RingShadowOpacity: 0.10000000149011612, RingShadowStrokeWidth: 4, SDRGradientDistance0: 0,
    SDRGradientDistance1: 0, SDRHoldingToneEnabled: 0, SDRHoldingToneWhite: 1, SDRShadowOpacity: 0, ShadowAmount: 11,
    ShadowBlurRadius: 0, ShadowColorMatrixBlack: 0, ShadowColorMatrixSaturation: 1, ShadowColorMatrixWhite: 1, ShadowDistanceOffset: 0,
    ShadowHeight: 0, ShadowOpacity: 0.0010000000474974513, ShadowRadius: 8, ShadowVibrancyContribution: 0,
}));

export class MetalGlassLens {
    static get numbers() { return LENS_NUMBERS; }

    static scene(frame, canvas, scale) {
        const h = frame[3], r = h / 2;
        const inputs = new MetalGlassInputs(new Map(LENS_NUMBERS), new Map([['BleedColorMatrixFillColor', [0, 0, 0, 0]], ['FaceColorMatrixFillColor', [1, 1, 1, 0]],
            ['ShadowColorMatrixFillColor', [0, 0, 0, 1]]]), [0, 7]);
        inputs.numbers.set('InnerRefractionAmount', -0.15 * h);
        inputs.numbers.set('InnerRefractionHeight', 0.10 * h);
        inputs.numbers.set('ShadowAmount', 0.25 * h);
        const rim = new MetalGlassRim();
        rim.keySpread = 1.3962634015954636;
        rim.fillSpread = 1.3962634015954636;
        const s = new MetalGlassScene('lens', canvas, scale, 1, 1, 8,
            [new MetalGlassElement(frame, r, true, 0)], inputs, rim);
        const f = new MetalGlassForeground();
        f.refractionAmount = 0;
        f.refractionHeight = 1e-3;
        f.refractionOffset = 0;
        f.aberrationAmount = -h / 19;
        f.aberrationAngle = -0.2617993877991494;
        f.aberrationHeight = 1e-3;
        f.aberrationOffset = r / 0.9;
        f.edgeStart = -0.4 * r;
        f.edgeEnd = 0;
        f.edgeOpacityStart = 1;
        f.edgeOpacityEnd = 0;
        s.foreground = f;
        return s;
    }
}
