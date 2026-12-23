import { eq, hashString, hashCombine, fatal, Int32 } from './swift.js';
import { LoomRecord } from './Record.js';
import { Expr } from './Expr.js';
import { ListTarget, ListKeyExtractor, LoomKeyedListSlot } from './ListOps.js';

export function enumEquals(a, b) {
    if (a === b) return true;
    if (a == null || b == null) return false;
    if (Array.isArray(a)) {
        if (!Array.isArray(b) || a.length !== b.length) return false;
        for (let i = 0; i < a.length; i++) if (!enumEquals(a[i], b[i])) return false;
        return true;
    }
    if (typeof a === 'object' && typeof a.equals !== 'function' && typeof a.$ === 'string') {
        if (typeof b !== 'object' || b.$ !== a.$) return false;
        const ka = Object.keys(a), kb = Object.keys(b);
        if (ka.length !== kb.length) return false;
        for (const k of ka) if (!enumEquals(a[k], b[k])) return false;
        return true;
    }
    return eq(a, b);
}

export function enumHash(x, h = 0x811c9dc5) {
    if (x == null) return hashCombine(h, 0);
    if (typeof x === 'number') return hashString(String(x), h);
    if (typeof x === 'string') return hashString(x, h);
    if (typeof x === 'boolean') return hashCombine(h, x ? 1 : 2);
    if (Array.isArray(x)) {
        h = hashCombine(h, x.length);
        for (const e of x) h = enumHash(e, h);
        return h;
    }
    if (typeof x.hash === 'function') return hashCombine(h, x.hash());
    if (typeof x.$ === 'string') {
        h = hashString(x.$, h);
        for (const k of Object.keys(x)) if (k !== '$') h = enumHash(x[k], h);
        return h;
    }
    if (typeof x.rawValue === 'number') return hashCombine(h, x.rawValue);
    return h;
}

const NODE_KIND_CASES = [
    'vstack', 'hstack', 'zstack', 'text', 'image', 'spacer', 'divider', 'button', 'toggle', 'textField',
    'slider', 'progress', 'scroll', 'list', 'grid', 'conditional', 'forEach', 'rect', 'circle', 'group',
    'wrap', 'spinner', 'stepSlider', 'media', 'scene3D', 'particles', 'segments', 'fits', 'bind', 'svg',
    'hscroll', 'radialProgress', 'infiniteProgress', 'hlist', 'voiceBlob', 'pieChart', 'searchField',
    'tokenField', 'fireTimer', 'timePicker', null, 'colorPicker', 'codeField', 'chart', 'chartPreview',
    'chartLegend', null, 'keyEntry', 'glassWave'
];

export class NodeKind {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }

    static fromRaw(n) { return nodeKindByRaw[n] ?? null; }

    static named(name) {
        switch (name) {
            case 'VStack': return NodeKind.vstack;
            case 'HStack': return NodeKind.hstack;
            case 'ZStack': case 'Physics': return NodeKind.zstack;
            case 'Text': return NodeKind.text;
            case 'Image': return NodeKind.image;
            case 'Spacer': return NodeKind.spacer;
            case 'Divider': return NodeKind.divider;
            case 'Button': return NodeKind.button;
            case 'Toggle': return NodeKind.toggle;
            case 'TextField': return NodeKind.textField;
            case 'Slider': return NodeKind.slider;
            case 'Progress': case 'ProgressBar': return NodeKind.progress;
            case 'ScrollView': case 'Scroll': return NodeKind.scroll;
            case 'Pager': return NodeKind.hscroll;
            case 'List': case 'LazyVStack': case 'LazyGrid': case 'LazyVGrid': return NodeKind.list;
            case 'HList': case 'LazyHStack': return NodeKind.hlist;
            case 'Grid': return NodeKind.grid;
            case 'Rect': case 'Rectangle': case 'Path': case 'MetalView': case 'Tilemap': case 'Sprite': return NodeKind.rect;
            case 'Circle': return NodeKind.circle;
            case 'Group': return NodeKind.group;
            case 'Wrap': case 'Flow': return NodeKind.wrap;
            case 'Spinner': return NodeKind.spinner;
            case 'StepSlider': return NodeKind.stepSlider;
            case 'Media': return NodeKind.media;
            case 'Scene3D': return NodeKind.scene3D;
            case 'Particles': return NodeKind.particles;
            case 'Segments': case 'SegmentedControl': return NodeKind.segments;
            case 'ViewThatFits': return NodeKind.fits;
            case 'Svg': case 'SVG': return NodeKind.svg;
            case 'RadialProgress': return NodeKind.radialProgress;
            case 'InfiniteProgress': case 'ArcProgress': return NodeKind.infiniteProgress;
            case 'VoiceBlob': return NodeKind.voiceBlob;
            case 'PieChart': return NodeKind.pieChart;
            case 'SearchField': return NodeKind.searchField;
            case 'TokenField': return NodeKind.tokenField;
            case 'FireTimer': return NodeKind.fireTimer;
            case 'TimePicker': return NodeKind.timePicker;
            case 'ColorPicker': return NodeKind.colorPicker;
            case 'CodeField': return NodeKind.codeField;
            case 'Chart': return NodeKind.chart;
            case 'ChartPreview': return NodeKind.chartPreview;
            case 'ChartLegend': return NodeKind.chartLegend;
            case 'GlassWave': return NodeKind.glassWave;
            case 'KeyEntry': return NodeKind.keyEntry;
            default: return null;
        }
    }

    get isFieldInput() {
        return this === NodeKind.searchField || this === NodeKind.tokenField || this === NodeKind.timePicker || this === NodeKind.codeField || this === NodeKind.keyEntry;
    }

    get isTransparent() { return this === NodeKind.conditional || this === NodeKind.forEach || this === NodeKind.group || this === NodeKind.bind; }

    get isScroll() { return this === NodeKind.scroll || this === NodeKind.hscroll; }

    hash() { return this.rawValue; }
    equals(o) { return this === o; }
    toString() { return this.name; }
}
const nodeKindByRaw = NODE_KIND_CASES.map((name, i) => name === null ? null : (NodeKind[name] = new NodeKind(name, i)));
NodeKind.allCases = Object.freeze(nodeKindByRaw.filter(k => k !== null));

const PROP_KEY_CASES = [
    'text', 'spacing', 'align', 'padding', 'paddingH', 'paddingV', 'paddingTop', 'paddingBottom',
    'paddingLeading', 'paddingTrailing', 'width', 'height', 'minWidth', 'maxWidth', 'minHeight', 'maxHeight',
    'grow', 'background', 'foreground', 'cornerRadius', 'borderColor', 'borderWidth', 'opacity', 'shadow',
    'font', 'fontSize', 'fontWeight', 'lineLimit', 'textAlign', 'image', 'value', 'minValue', 'maxValue',
    'placeholder', 'columns', 'onTap', 'onChange', 'binding', 'condition', 'items', 'key', 'hidden', 'clip',
    'animation', 'offsetX', 'offsetY', 'scale', 'rotation', 'id', 'accessibilityLabel', 'tint', 'transition',
    'aspect', 'monospaced', 'strikethrough', 'underline', 'selectable', 'priority', 'disabled', 'pressColor',
    'justify', 'onMenu', 'tapOnPress', 'secure', 'limit', 'steps', 'markers', 'markdown', 'onLink',
    'accessibilityRole', 'accessibilityValue', 'accessibilityHelp', 'keyframes', 'matchedGeometry', 'onDrag',
    'gradient', 'shadowStyle', 'blur', 'rotation3D', 'mask', 'pathData', 'pressScale', 'particles',
    'replicate', 'transform', 'anchor', 'blend', 'backdrop', 'stroke', 'dash', 'lineCap', 'lineJoin',
    'fillRule', 'speed', 'timeOffset', 'beginTime', 'scrub', 'maskContent', 'compact', 'pixelCenter', 'margin',
    'marginH', 'marginV', 'marginTop', 'marginBottom', 'marginLeading', 'marginTrailing', 'lineHeight',
    'lineHeightPoints', 'corners', 'borderSides', 'alignSelf', 'svg', 'rasterize', 'onMove', 'hoverColor',
    'pressOpacity', 'onLongPress', 'progress', 'lineWidth', 'twist', 'clockwise', 'cancelIcon', 'iconOffset',
    'inset', 'spans', 'contentMode', 'crossfade', 'step', 'accessibilityAction', 'onAccessibilityAction',
    'counter', 'counterCount', 'counterKerned', 'counterReversed', 'shader', 'sticky', 'reveal', 'onReveal',
    'truncation', 'checkmark', 'cutout', 'badge', 'animated', 'force', 'smoothFonts', 'scaleX', 'scaleY',
    'colorAnimation', 'contentTransition', 'hardEdges', 'placeholderLines', 'physics', 'body', 'offTint',
    'disabledTint', 'rich', 'onSwipe', 'blobs', 'joint', 'onHover', 'allow', 'scene3d', 'node3d',
    'preventsCapture', 'panel3d', 'prefix', 'onRemove', 'hold', 'linear', 'playback', 'onScrub', 'fontDesign',
    'roll', 'zIndex', 'suffix', 'moveDisabled', 'hoverImage', 'pressImage', 'hoverTint', 'pressTint', 'cursor',
    'backface', 'cube', 'onDrop', 'onDropHover', 'dropKinds', 'ceilShares', 'vertical', 'tooltip', null,
    null, 'pager', 'position', 'onPage', 'rowSpacing', 'minCellWidth', 'cellHeight', 'section', 'glassGroup',
    'onDoubleTap', 'aboveNatives', 'knob', 'origin', 'onFocus', 'loading', 'chartType', 'series', 'axisX',
    'chartRange', 'chartVisible', 'chartOptions', 'onZoom', 'onZoomOut', null, 'strikeStyle',
    'firstLineIndent', 'loadMore', 'accessibilitySelected', 'game', 'sound', 'audio',
    'accessibilityUnclippedFrame', 'onAccessibilityPress', 'overlapping', 'elastic', 'hitThrough',
    'stripWheel', 'scrollBinding', 'geometryBinding', 'menuPoint', 'tapPoint', 'onMagnify', 'onRotate',
    'onPress', 'onScroll', 'scrollIndicators', 'belowNatives', 'yieldsToControls', 'takesFocus', 'controlled',
    'secretField', 'blocksPaging', 'swallowsScroll', 'secretText', 'contentInsets', 'scrollerInsets', 'onLook',
    'bendsBottom', 'alphaMorphology', 'pointerTransform', 'sampling', 'pixelSnap', 'dragThreshold',
    'focusable', 'onAccessibilityAdjust', 'fontFeatures', 'layoutDirection', 'flipsForRightToLeft', 'busy',
    'fit', 'glassSize', 'alignsOverflow', 'onTextAction', 'snapshotSource', 'alongPath', 'longPressDelay',
    'onAppear', 'onDisappear', 'embedState', 'symbol', 'kerning', 'glyphRange', 'flightSource', 'flightTarget',
    'onFlight', 'changeOf', 'onChangeOf', 'hitShape', 'glassWave', 'holdsFirst', 'grayscale', 'renderingMode',
    'greyTint', 'windowPointerPress', 'caretColor', 'secretFormat', 'morphRadius', 'ripple', 'hoverPoint',
    'rowHeight', 'contentType', 'rowPin'
];

const PROP_KEY_NO_LAYOUT = [
    'sampling', 'alphaMorphology', 'elastic', 'hitThrough', 'stripWheel', 'secretField', 'blocksPaging',
    'swallowsScroll', 'controlled', 'scrollBinding', 'geometryBinding', 'menuPoint', 'tapPoint',
    'accessibilityUnclippedFrame', 'accessibilitySelected', 'reveal', 'onReveal', 'sticky', 'contentMode',
    'crossfade', 'step', 'accessibilityAction', 'onAccessibilityAction', 'corners', 'borderSides', 'particles',
    'replicate', 'transform', 'anchor', 'blend', 'backdrop', 'stroke', 'dash', 'lineCap', 'lineJoin',
    'fillRule', 'speed', 'timeOffset', 'beginTime', 'scrub', 'shader', 'disabled', 'gradient', 'shadowStyle',
    'blur', 'rotation3D', 'mask', 'pathData', 'rasterize', 'pressColor', 'pressScale', 'hoverColor', 'ripple',
    'pressOpacity', 'onLongPress', 'onMenu', 'tapOnPress', 'onLink', 'onTextAction', 'limit', 'hold',
    'background', 'foreground', 'borderColor', 'borderWidth', 'opacity', 'shadow', 'cornerRadius', 'onTap',
    'onChange', 'binding', 'clip', 'animation', 'offsetX', 'offsetY', 'scale', 'rotation', 'id',
    'accessibilityLabel', 'accessibilityRole', 'accessibilityValue', 'accessibilityHelp', 'keyframes',
    'matchedGeometry', 'onDrag', 'onMove', 'tint', 'transition', 'strikethrough', 'underline', 'selectable',
    'value', 'minValue', 'maxValue', 'scaleX', 'scaleY', 'colorAnimation', 'contentTransition', 'physics',
    'body', 'onSwipe', 'blobs', 'joint', 'onHover', 'allow', 'scene3d', 'node3d', 'preventsCapture', 'panel3d',
    'onRemove', 'linear', 'playback', 'onScrub', 'roll', 'zIndex', 'moveDisabled', 'hoverImage', 'pressImage',
    'hoverTint', 'pressTint', 'cursor', 'backface', 'cube', 'onDrop', 'onDropHover', 'dropKinds', 'tooltip',
    'position', 'onPage', 'section', 'glassGroup', 'onDoubleTap', 'onMagnify', 'onRotate',
    'onPress', 'onScroll', 'onLook', 'scrollIndicators', 'belowNatives', 'yieldsToControls', 'takesFocus',
    'dragThreshold', 'focusable', 'onAccessibilityAdjust', 'aboveNatives', 'knob', 'origin', 'onFocus',
    'loading', 'chartType', 'axisX', 'chartRange', 'chartVisible', 'onZoom', 'onZoomOut', 'loadMore', 'game',
    'sound', 'audio', 'flipsForRightToLeft', 'busy', 'snapshotSource', 'hoverPoint', 'longPressDelay',
    'onAppear', 'onDisappear', 'flightSource', 'flightTarget', 'onFlight', 'rowPin', 'symbol', 'changeOf',
    'onChangeOf', 'hitShape', 'holdsFirst', 'grayscale', 'renderingMode', 'greyTint', 'windowPointerPress',
    'caretColor', 'morphRadius'
];

export class PropKey {
    constructor(name, rawValue) {
        this.name = name;
        this.rawValue = rawValue;
        Object.freeze(this);
    }

    static fromRaw(n) { return propKeyByRaw[n] ?? null; }

    static get byName() {
        if (propKeyByName !== null) return propKeyByName;
        const r = new Map();
        for (const k of PropKey.allCases) {
            if (!k.isSlotTarget && k !== PropKey.menuPoint && k !== PropKey.tapPoint && k !== PropKey.hoverPoint && k !== PropKey.rowHeight && k !== PropKey.changeOf && k !== PropKey.onChangeOf && k !== PropKey.greyTint && k !== PropKey.secretFormat) r.set(k.name, k);
        }
        r.set('alignment', PropKey.align);
        r.set('color', PropKey.foreground);
        r.set('fill', PropKey.background);
        r.set('radius', PropKey.cornerRadius);
        r.set('corner', PropKey.cornerRadius);
        r.set('action', PropKey.onTap);
        r.set('isOn', PropKey.binding);
        r.set('lines', PropKey.lineLimit);
        r.set('lineBreak', PropKey.truncation);
        r.set('weight', PropKey.fontWeight);
        r.set('size', PropKey.fontSize);
        r.set('design', PropKey.fontDesign);
        r.set('features', PropKey.fontFeatures);
        r.set('direction', PropKey.layoutDirection);
        r.set('label', PropKey.accessibilityLabel);
        r.set('matched', PropKey.matchedGeometry);
        r.set('min', PropKey.minValue);
        r.set('max', PropKey.maxValue);
        r.set('titles', PropKey.steps);
        r.set('selected', PropKey.value);
        r.set('level', PropKey.value);
        r.set('frameWidth', PropKey.width);
        r.set('frameHeight', PropKey.height);
        r.set('help', PropKey.tooltip);
        propKeyByName = r;
        return r;
    }

    static named(name) { return PropKey.byName.get(name) ?? null; }

    static get aliases() {
        const out = new Map();
        for (const [k, v] of PropKey.byName) if (k !== v.name) out.set(k, v);
        return out;
    }

    get isInternal() {
        return this === PropKey.changeOf || this === PropKey.onChangeOf || this === PropKey.binding || this === PropKey.condition || this === PropKey.items || this === PropKey.key || this.isSlotTarget || this === PropKey.menuPoint || this === PropKey.tapPoint || this === PropKey.hoverPoint;
    }

    get isSlotTarget() { return this === PropKey.scrollBinding || this === PropKey.geometryBinding; }

    get overlapping() {
        switch (this) {
            case PropKey.padding: case PropKey.paddingH: case PropKey.paddingV: case PropKey.paddingTop:
            case PropKey.paddingBottom: case PropKey.paddingLeading: case PropKey.paddingTrailing:
                return [PropKey.padding, PropKey.paddingH, PropKey.paddingV, PropKey.paddingTop, PropKey.paddingBottom, PropKey.paddingLeading, PropKey.paddingTrailing];
            case PropKey.margin: case PropKey.marginH: case PropKey.marginV: case PropKey.marginTop:
            case PropKey.marginBottom: case PropKey.marginLeading: case PropKey.marginTrailing:
                return [PropKey.margin, PropKey.marginH, PropKey.marginV, PropKey.marginTop, PropKey.marginBottom, PropKey.marginLeading, PropKey.marginTrailing];
            default:
                return [];
        }
    }

    get affectsLayout() { return !propKeyNoLayout.has(this); }

    hash() { return this.rawValue; }
    equals(o) { return this === o; }
    toString() { return this.name; }
}
const propKeyByRaw = PROP_KEY_CASES.map((name, i) => name === null ? null : (PropKey[name] = new PropKey(name, i)));
PropKey.allCases = Object.freeze(propKeyByRaw.filter(k => k !== null));
PropKey.valueTagBits = 2;
PropKey.valueTagMask = (1 << PropKey.valueTagBits) - 1;
PropKey.encodableCount = 1 << (16 - PropKey.valueTagBits);
let propKeyByName = null;
const propKeyNoLayout = new Set(PROP_KEY_NO_LAYOUT.map(name => PropKey[name]));

export const PropValue = Object.freeze({
    constant: v => ({ $: 'constant', _0: v }),
    expr: i => ({ $: 'expr', _0: i }),
    binding: i => ({ $: 'binding', _0: i }),
    action: i => ({ $: 'action', _0: i }),
    equals: (a, b) => enumEquals(a, b),
    hash: a => enumHash(a),
});

export class Prop {
    constructor(key, value) {
        this.key = key;
        this.value = value;
    }
    clone() { return new Prop(this.key, this.value); }
    equals(o) { return o instanceof Prop && o.key === this.key && enumEquals(this.value, o.value); }
    hash() { return enumHash(this.value, this.key.rawValue); }
}

const UInt16Max = 65535;

export class NodeChildren {
    constructor(array) {
        this.list = [];
        this.base = 0;
        this.run = 0;
        if (array !== undefined) this._assign(Array.isArray(array) ? array : Array.from(array));
    }

    static init$_(elements) { return new NodeChildren(elements); }
    static init$run$count(first, count) {
        const c = new NodeChildren();
        c.base = first;
        c.run = count;
        return c;
    }
    static init$arrayLiteral(...elements) { return new NodeChildren(elements); }

    _assign(array) {
        this.list = [];
        this.base = 0;
        this.run = 0;
        if (array.length === 0) return;
        const first = array[0];
        if (array.length <= UInt16Max && first + array.length - 1 <= Int32.max && NodeChildren.isRun(array, first)) {
            this.base = first;
            this.run = array.length;
        } else {
            this.list = array.slice();
        }
    }

    static isRun(array, first) {
        let next = first;
        for (const c of array) {
            if (c !== next) return false;
            next = (next + 1) | 0;
        }
        return true;
    }

    clone() {
        const c = new NodeChildren();
        c.list = this.list.slice();
        c.base = this.base;
        c.run = this.run;
        return c;
    }

    get startIndex() { return 0; }
    get endIndex() { return this.list.length === 0 ? this.run : this.list.length; }
    get count() { return this.list.length === 0 ? this.run : this.list.length; }
    get length() { return this.count; }
    get isEmpty() { return this.list.length === 0 && this.run === 0; }
    get indices() { return Array.from({ length: this.count }, (_, i) => i); }
    index$after(i) { return i + 1; }
    index$before(i) { return i - 1; }

    get(position) {
        if (this.list.length === 0) {
            if (!(position >= 0 && position < this.run)) fatal('Index out of range');
            return this.base + position;
        }
        if (!(position >= 0 && position < this.list.length)) fatal('Index out of range');
        return this.list[position];
    }

    set(position, newValue) {
        this.materialize();
        this.list[position] = newValue;
    }

    get array() {
        if (this.list.length !== 0) return this.list.slice();
        const out = new Array(this.run);
        for (let i = 0; i < this.run; i++) out[i] = this.base + i;
        return out;
    }

    materialize() {
        if (!(this.list.length === 0 && this.run > 0)) return;
        this.list = this.array;
        this.base = 0;
        this.run = 0;
    }

    append(newElement) {
        if (this.list.length === 0) {
            if (this.run === 0) {
                this.base = newElement;
                this.run = 1;
                return;
            }
            if (this.run < UInt16Max && ((this.base + this.run) | 0) === newElement && this.base < Int32.max - this.run) {
                this.run += 1;
                return;
            }
            this.materialize();
        }
        this.list.push(newElement);
    }

    replaceSubrange(subrange, newElements) {
        const a = this.array;
        a.splice(subrange.lowerBound, subrange.upperBound - subrange.lowerBound, ...newElements);
        this._assign(a);
    }

    reserveCapacity(_n) {}

    get first() { return this.count === 0 ? null : this.get(0); }
    get last() { return this.count === 0 ? null : this.get(this.count - 1); }
    contains(x) {
        if (typeof x === 'function') { for (const c of this) if (x(c)) return true; return false; }
        for (const c of this) if (c === x) return true;
        return false;
    }
    firstIndex(x) {
        let i = 0;
        for (const c of this) {
            if (typeof x === 'function' ? x(c) : c === x) return i;
            i++;
        }
        return null;
    }
    map(f) { const out = []; for (const c of this) out.push(f(c)); return out; }
    filter(f) { const out = []; for (const c of this) if (f(c)) out.push(c); return out; }
    forEach(f) { for (const c of this) f(c); }
    reversed() { return this.array.reverse(); }

    *[Symbol.iterator]() {
        if (this.list.length === 0) {
            for (let i = 0; i < this.run; i++) yield this.base + i;
        } else {
            yield* this.list;
        }
    }

    equals(b) {
        if (!(b instanceof NodeChildren)) return false;
        if (this.list.length === 0 && b.list.length === 0) return this.run === b.run && (this.run === 0 || this.base === b.base);
        if (this.count !== b.count) return false;
        for (let i = 0; i < this.count; i++) if (this.get(i) !== b.get(i)) return false;
        return true;
    }

    hash() {
        let h = hashCombine(0x811c9dc5, this.count);
        for (const c of this) h = hashCombine(h, c);
        return h;
    }

    get description() { return '[' + this.array.join(', ') + ']'; }
    toString() { return this.description; }
}

export class Node {
    constructor(kind = null, props = [], children = [], locals = 0) {
        this.kind = kind;
        this.props = props;
        this.children = children instanceof NodeChildren ? children : new NodeChildren(children);
        this.locals = locals;
    }

    static init$kind$props$children$locals(kind, props = [], children = [], locals = 0) { return new Node(kind, props, children, locals); }

    clone() { return new Node(this.kind, this.props.slice(), this.children.clone(), this.locals); }

    prop(key) {
        for (const p of this.props) if (p.key === key) return p.value;
        return null;
    }

    equals(o) {
        return o instanceof Node && o.kind === this.kind && o.locals === this.locals && this.children.equals(o.children) && eq(this.props, o.props);
    }

    hash() {
        let h = hashCombine(this.kind ? this.kind.rawValue : 0, this.locals);
        for (const p of this.props) h = hashCombine(h, p.hash());
        return hashCombine(h, this.children.hash());
    }
}

export class StateSlot {
    constructor(name, initial) {
        this.name = name;
        this.initial = initial;
    }
    clone() { return new StateSlot(this.name, this.initial); }
    equals(o) { return o instanceof StateSlot && o.name === this.name && this.initial.equals(o.initial); }
    hash() { return hashCombine(hashString(this.name), this.initial.hash()); }
}

export class LoomAwaitBranch {
    constructor(fn, args) {
        this.function = fn;
        this.args = args;
    }
    clone() { return new LoomAwaitBranch(this.function, this.args.slice()); }
    equals(o) { return o instanceof LoomAwaitBranch && o.function === this.function && eq(this.args, o.args); }
    hash() { return enumHash(this.args, this.function); }
}

export const ActionOp = Object.freeze({
    set: (slot, expr) => ({ $: 'set', slot, expr }),
    append: (slot, expr) => ({ $: 'append', slot, expr }),
    remove: (slot, index) => ({ $: 'remove', slot, index }),
    toggle: slot => ({ $: 'toggle', slot }),
    emit: (name, args) => ({ $: 'emit', name, args }),
    setField: (slot, index, field, expr) => ({ $: 'setField', slot, index, field, expr }),
    animate: (duration, ops) => ({ $: 'animate', duration, ops }),
    timer: (kind, key, delay, target, ops) => ({ $: 'timer', kind, key, delay, target, ops }),
    cancelTimer: expr => ({ $: 'cancelTimer', expr }),
    ifElse: (cond, then, otherwise) => ({ $: 'ifElse', cond, then, otherwise }),
    host: (fn, args) => ({ $: 'host', function: fn, args }),
    bind: expr => ({ $: 'bind', expr }),
    setLocal: (index, expr) => ({ $: 'setLocal', index, expr }),
    setIndex: (slot, index, expr) => ({ $: 'setIndex', slot, index, expr }),
    awaitHost: (fn, args, timeout, resultLocal, resume, catchLocal, onError) => ({ $: 'awaitHost', function: fn, args, timeout, resultLocal, resume, catchLocal, onError }),
    awaitGroup: (race, branches, timeout, resultLocal, resume, catchLocal, onError) => ({ $: 'awaitGroup', race, branches, timeout, resultLocal, resume, catchLocal, onError }),
    jump: action => ({ $: 'jump', action }),
    equals: (a, b) => enumEquals(a, b),
    hash: a => enumHash(a),
});

export class Handler {
    constructor(name, parameters, action) {
        this.name = name;
        this.parameters = parameters;
        this.action = action;
    }
    clone() { return new Handler(this.name, this.parameters, this.action); }
    equals(o) { return o instanceof Handler && o.name === this.name && o.parameters === this.parameters && o.action === this.action; }
    hash() { return hashCombine(hashCombine(hashString(this.name), this.parameters), this.action); }
}

export class Source {
    constructor(slot, fn, args) {
        this.slot = slot;
        this.function = fn;
        this.args = args;
    }
    clone() { return new Source(this.slot, this.function, this.args.slice()); }
    equals(o) { return o instanceof Source && o.slot === this.slot && o.function === this.function && eq(this.args, o.args); }
    hash() { return enumHash(this.args, hashCombine(this.slot, this.function)); }
}

export class Action {
    constructor(ops = [], exclusive = false, usesV7) {
        this._ops = ops;
        this._exclusive = exclusive;
        this.isAsync = usesV7 === undefined ? exclusive || Action.containsV7(ops) : usesV7;
    }

    static init$ops$exclusive(ops, exclusive = false) { return new Action(ops, exclusive); }
    static init$ops$exclusive$usesV7(ops, exclusive, usesV7) { return new Action(ops, exclusive, usesV7); }

    get ops() { return this._ops; }
    set ops(v) { this._ops = v; this.isAsync = this._exclusive || Action.containsV7(v); }
    get exclusive() { return this._exclusive; }
    set exclusive(v) { this._exclusive = v; this.isAsync = v || Action.containsV7(this._ops); }
    get usesV7() { return this.isAsync; }

    static containsV7(ops) {
        for (const op of ops) {
            switch (op.$) {
                case 'awaitHost': case 'awaitGroup': case 'jump': return true;
                case 'animate': if (Action.containsV7(op.ops)) return true; break;
                case 'ifElse': if (Action.containsV7(op.then) || Action.containsV7(op.otherwise)) return true; break;
                case 'timer': if (Action.containsV7(op.ops)) return true; break;
                default: break;
            }
        }
        return false;
    }

    clone() { return new Action(this._ops.slice(), this._exclusive, this.isAsync); }
    equals(o) { return o instanceof Action && o._exclusive === this._exclusive && o.isAsync === this.isAsync && enumEquals(this._ops, o._ops); }
    hash() { return enumHash(this._ops, this._exclusive ? 1 : 0); }
}

export class LoomSlotIndex {
    constructor(state) {
        if (!(state.length > LoomSlotIndex.linearLimit)) {
            this.names = null;
            return;
        }
        const d = new Map();
        state.forEach((s, i) => { if (!d.has(s.name)) d.set(s.name, i); });
        this.names = d;
    }
    equals(_o) { return true; }
    hash() { return 0; }
}
LoomSlotIndex.linearLimit = 12;

export class LoomDocumentFacts {
    constructor() {
        this.tooltips = null;
        this.tooltipsKnown = false;
        this.scans = 0;
        this.appearances = null;
        this.appearanceScanCount = 0;
        this.targets = null;
        this.pins = null;
        this.memos = new Map();
    }

    tooltipNodes(find) {
        if (this.tooltipsKnown) return this.tooltips;
        this.scans += 1;
        this.tooltips = find();
        this.tooltipsKnown = true;
        return this.tooltips;
    }

    get tooltipScans() { return this.scans; }

    get appearanceScans() { return this.appearanceScanCount; }

    rowPins(find) {
        if (this.pins !== null) return this.pins;
        const found = find();
        this.pins = found;
        return found;
    }

    flightTargets(find) {
        if (this.targets !== null) return this.targets;
        const found = find();
        this.targets = found;
        return found;
    }

    memo(key, make) {
        if (this.memos.has(key)) return this.memos.get(key);
        const made = make();
        this.memos.set(key, made);
        return made;
    }

    appearanceHandlers(find) {
        if (this.appearances !== null) return this.appearances;
        this.appearanceScanCount += 1;
        const found = find();
        this.appearances = found;
        return found;
    }
}

export class LoomDocumentFactsBox {
    constructor() { this.facts = new LoomDocumentFacts(); }
    equals(_o) { return true; }
    hash() { return 0; }
}

export class Document {
    constructor(title = '', state = [], exprs = [], actions = [], nodes = [], root = 0, functions = [], handlers = [], sources = [], meta = new LoomRecord(), vectors = []) {
        this.vectors = vectors;
        this.sources = sources;
        this.meta = meta;
        this.functions = functions;
        this.handlers = handlers;
        this.title = title;
        this._state = state;
        this.slotIndex = new LoomSlotIndex(state);
        this._exprs = exprs.slice();
        Expr.link(this._exprs);
        this._actions = actions;
        this.hasAsyncActions = actions.some(a => a.isAsync);
        this._nodes = nodes;
        this._root = root;
        this.facts = new LoomDocumentFactsBox();
        this.symbols = null;
    }

    get state() { return this._state; }
    set state(v) { this._state = v; this.slotIndex = new LoomSlotIndex(v); }
    get exprs() { return this._exprs; }
    set exprs(v) { this._exprs = v; this.facts = new LoomDocumentFactsBox(); }
    get actions() { return this._actions; }
    set actions(v) { this._actions = v; this.hasAsyncActions = v.some(a => a.isAsync); }
    get nodes() { return this._nodes; }
    set nodes(v) { this._nodes = v; this.facts = new LoomDocumentFactsBox(); }
    get root() { return this._root; }
    set root(v) { this._root = v; this.facts = new LoomDocumentFactsBox(); }

    clone() {
        const d = Object.create(Document.prototype);
        d.vectors = this.vectors.slice();
        d.sources = this.sources.slice();
        d.meta = this.meta.clone();
        d.functions = this.functions.slice();
        d.handlers = this.handlers.slice();
        d.title = this.title;
        d._state = this._state.slice();
        d.slotIndex = this.slotIndex;
        d._exprs = this._exprs.slice();
        d._actions = this._actions.slice();
        d.hasAsyncActions = this.hasAsyncActions;
        d._nodes = this._nodes.slice();
        d._root = this._root;
        d.facts = this.facts;
        d.symbols = this.symbols;
        return d;
    }

    get cacheIdentity() { return this.facts.facts; }

    get identityToken() { return this.facts.facts; }

    memoized(key, make) { return this.facts.facts.memo(key, make); }

    get tooltipNodes() { return this.facts.facts.tooltipNodes(() => this.findTooltipNodes()); }

    get tooltipNodeScans() { return this.facts.facts.tooltipScans; }

    get hasAppearanceHandlers() {
        return this.facts.facts.appearanceHandlers(() => this._nodes.some(node => node.props.some(p => p.key === PropKey.onAppear || p.key === PropKey.onDisappear)));
    }

    get appearanceHandlerScans() { return this.facts.facts.appearanceScans; }

    get hasRowPins() {
        return this.facts.facts.rowPins(() => this._nodes.some(node => node.props.some(p => p.key === PropKey.rowPin)));
    }

    get hasFlightTargets() {
        return this.facts.facts.flightTargets(() => this._nodes.some(node => node.props.some(p => p.key === PropKey.flightTarget)));
    }

    findTooltipNodes() {
        const nodes = this._nodes;
        if (!nodes.some(n => n.prop(PropKey.tooltip) !== null)) return null;
        const visited = new Set();
        const found = new Set();
        const visit = index => {
            if (!(index >= 0 && index < nodes.length) || visited.has(index)) return;
            visited.add(index);
            const node = nodes[index];
            for (const child of node.children) visit(child);
            if (node.prop(PropKey.tooltip) !== null || node.children.contains(c => found.has(c))) found.add(index);
        };
        visit(this._root);
        return found.size === 0 ? null : found;
    }

    slot(name) {
        const names = this.slotIndex.names;
        if (names !== null) return names.get(name) ?? null;
        const i = this._state.findIndex(s => s.name === name);
        return i < 0 ? null : i;
    }

    get secretSlots() {
        const out = new Set();
        for (const n of this._nodes) {
            if (n.kind !== NodeKind.textField) continue;
            let slot = null;
            let secure = false;
            for (const p of n.props) {
                if (p.key === PropKey.binding && p.value.$ === 'binding') slot = p.value._0;
                else if (p.key === PropKey.secure && p.value.$ === 'constant') secure = secure || p.value._0.isTruthy;
                else if (p.key === PropKey.secure) secure = true;
            }
            if (secure && slot !== null && slot >= 0 && slot < this._state.length) out.add(slot);
        }
        return out;
    }

    get hasKeyFields() { return this._nodes.some(n => n.kind === NodeKind.timePicker || n.kind === NodeKind.codeField || n.kind === NodeKind.keyEntry); }

    get keyedListSlots() {
        const nodes = this._nodes, exprs = this._exprs, state = this._state, root = this._root;
        if (nodes.length === 0 || !(root >= 0 && root < nodes.length)) return [];
        const candidates = new Map();
        const order = [];
        const keyOf = target => JSON.stringify([target.slot, target.field ?? null]);

        const parseTarget = node => {
            const items = node.prop(PropKey.items);
            if (items === null || items.$ !== 'expr') return null;
            const x = items._0;
            if (!(x >= 0 && x < exprs.length)) return null;
            return ListTarget.from(exprs[x], state.length);
        };

        const visit = (id, inLazy, depth) => {
            if (!(depth < 128 && id >= 0 && id < nodes.length)) return;
            const node = nodes[id];
            if (node.kind === NodeKind.forEach) {
                const target = parseTarget(node);
                if (target !== null) {
                    const key = keyOf(target);
                    const extractor = ListKeyExtractor.pure(node, exprs);
                    if (extractor !== null) {
                        const existing = candidates.get(key);
                        if (existing !== undefined) {
                            if (!enumEquals(existing.extractor, extractor)) existing.conflicted = true;
                            if (inLazy) existing.hasLazy = true;
                        } else {
                            order.push(target);
                            candidates.set(key, { extractor, hasLazy: inLazy, conflicted: false });
                        }
                    } else {
                        const existing = candidates.get(key);
                        if (existing !== undefined) {
                            existing.conflicted = true;
                        } else {
                            order.push(target);
                            candidates.set(key, { extractor: ListKeyExtractor.identity, hasLazy: false, conflicted: true });
                        }
                    }
                }
                for (const c of node.children) visit(c, false, depth + 1);
                return;
            }
            let childLazy;
            if (node.kind === NodeKind.list || node.kind === NodeKind.hlist) childLazy = true;
            else if (node.kind.isTransparent) childLazy = inLazy;
            else childLazy = false;
            for (const c of node.children) visit(c, childLazy, depth + 1);
        };

        visit(root, false, 0);
        const out = [];
        for (const target of order) {
            const c = candidates.get(keyOf(target));
            if (c === undefined || c.conflicted || !c.hasLazy) continue;
            out.push(new LoomKeyedListSlot(target.slot, state[target.slot].name, target.field, c.extractor.keyPath, true, c.extractor));
        }
        return out;
    }

    equals(o) {
        if (this === o) return true;
        if (!(o instanceof Document)) return false;
        return this.title === o.title && this._root === o._root && this.hasAsyncActions === o.hasAsyncActions
            && eq(this._state, o._state) && eq(this._exprs, o._exprs) && eq(this._actions, o._actions) && eq(this._nodes, o._nodes)
            && eq(this.functions, o.functions) && eq(this.handlers, o.handlers) && eq(this.sources, o.sources)
            && this.meta.equals(o.meta) && eq(this.vectors, o.vectors);
    }

    hash() {
        let h = hashString(this.title);
        h = hashCombine(h, this._state.length);
        h = hashCombine(h, this._exprs.length);
        h = hashCombine(h, this._actions.length);
        h = hashCombine(h, this._nodes.length);
        h = hashCombine(h, this._root);
        for (const f of this.functions) h = hashString(f, h);
        return h;
    }
}
Document.magic = Object.freeze([0x4c, 0x4f, 0x4f, 0x4d]);
Document.formatVersion = 10;

