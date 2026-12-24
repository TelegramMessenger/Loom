import { Element } from './Runtime.js';
import { NodeKind } from './Document.js';
import { LoomSpans } from './Spans.js';
import { K, Value } from './Value.js';
import { CGPoint } from './geometry.js';
import { Insets, Align } from './Style.js';

export class ElementStyle {
    constructor(element) {
        this.element = element;
    }

    get snapshot() { return this.element.storedStyle; }

    get offsetX() {
        const x = this.element.storedStyle.offsetX;
        return (this.element.storedDirection & Element.directionMirrored) === 0 ? x : -x;
    }

    get flipsForRightToLeft() {
        const e = this.element;
        return (e.storedDirection & Element.directionRTL) !== 0 && (e.storedStyle.flipsForRightToLeft || e.kind === NodeKind.toggle || e.kind === NodeKind.stepSlider || (e.kind === NodeKind.slider && !e.storedStyle.vertical));
    }

    get text() {
        const raw = this.element.storedStyle.rawText;
        if (raw.length !== 0) return raw;
        const s = this.element.storedStyle.spans;
        return s.k === K.null ? '' : LoomSpans.plainText(s);
    }

    get padding() {
        const p = this.element.storedStyle.padding;
        if (!((this.element.storedDirection & Element.directionRTL) !== 0 && p.leading !== p.trailing)) return p;
        return new Insets(p.top, p.trailing, p.bottom, p.leading);
    }

    get logicalPadding() { return this.element.storedStyle.padding; }

    get transformAnchor() {
        const e = this.element;
        if (e.kind.isScroll) return new CGPoint(0.5, 0.5);
        const anchor = e.storedStyle.anchor;
        switch (anchor.k) {
            case K.record: {
                const r = anchor.v;
                return new CGPoint(r.get('x')?.asCoordinate ?? 0.5, r.get('y')?.asCoordinate ?? 0.5);
            }
            case K.string: {
                const leading = e.rightToLeft ? 1 : 0;
                const trailing = 1 - leading;
                switch (anchor.v) {
                    case 'leading': return new CGPoint(leading, 0.5);
                    case 'trailing': return new CGPoint(trailing, 0.5);
                    case 'top': return new CGPoint(0.5, 0);
                    case 'bottom': return new CGPoint(0.5, 1);
                    case 'topLeading': return new CGPoint(leading, 0);
                    case 'topTrailing': return new CGPoint(trailing, 0);
                    case 'bottomLeading': return new CGPoint(leading, 1);
                    case 'bottomTrailing': return new CGPoint(trailing, 1);
                    default: return new CGPoint(0.5, 0.5);
                }
            }
            default:
                return new CGPoint(0.5, 0.5);
        }
    }

    get corners() {
        const corners = this.element.storedStyle.corners;
        if (!((this.element.storedDirection & Element.directionRTL) !== 0 && !this.flipsForRightToLeft && corners.k === K.record)) return corners;
        const r = corners.v.clone();
        swapFields(r, 'topLeading', 'topTrailing');
        swapFields(r, 'bottomLeading', 'bottomTrailing');
        return Value.record(r);
    }

    get borderSides() {
        const sides = this.element.storedStyle.borderSides;
        if (!((this.element.storedDirection & Element.directionRTL) !== 0 && !this.flipsForRightToLeft && sides.k === K.record)) return sides;
        const r = sides.v.clone();
        swapFields(r, 'leading', 'trailing');
        return Value.record(r);
    }

    get hasMarkup() { return this.markdown.length !== 0 || this.spans.k !== K.null; }

    get textAlign() {
        const a = this.element.storedStyle.textAlign;
        if (!((this.element.storedDirection & Element.directionRTL) !== 0 && !this.element.storedStyle.naturalTextAlignment)) return a;
        return a === Align.start ? Align.end : (a === Align.end ? Align.start : a);
    }
}

function swapFields(r, a, b) {
    const va = r.get(a), vb = r.get(b);
    r.set(a, vb);
    r.set(b, va);
}

const passThrough = [
    'tint', 'borderColor', 'borderWidth', 'shadow', 'minValue', 'maxValue', 'placeholder', 'columns',
    'onChange', 'onMenu', 'onLink', 'markdown', 'spans', 'rich', 'contentMode', 'crossfade',
    'crossfadesHosted', 'counter', 'counterCount', 'counterKerned', 'counterReversed', 'roll', 'alongPath', 'markdownInk',
    'markdownLink', 'markdownLinkInk', 'animation', 'offsetY', 'scale', 'scaleX', 'scaleY', 'colorCurve',
    'contentTransition', 'pushesContent', 'drawsInFrame', 'placeholderLines', 'rotation', 'id', 'accessibilityLabel', 'accessibilityRole',
    'accessibilityValue', 'accessibilityHelp', 'accessibilityUnclippedFrame', 'accessibilitySelected', 'animationCurve', 'animationAppear', 'keyframes', 'matchedGeometry',
    'onDrag', 'firstLineIndent', 'kerning', 'glyphRange', 'truncation', 'checkmark', 'hardEdges', 'hold',
    'smoothFonts', 'gridMode', 'rowSpacing', 'minCellWidth', 'cellHeight',
    'glassWave', 'glassGroup', 'blobs', 'linear', 'playback', 'offTint', 'disabledTint', 'reveal',
    'loadMore', 'scrollBinding', 'geometryBinding', 'menuPoint', 'tapPoint', 'hoverPoint', 'onReveal', 'onMove',
    'transition', 'zIndex', 'aspect', 'strikethrough', 'underline', 'legacyStrike', 'selectable', 'selectWhole',
    'priority', 'pressColor', 'tapOnPress', 'moveDisabled', 'pressScale', 'hoverColor', 'ripple', 'pressOpacity',
    'onLongPress', 'onSwipe', 'onHover', 'onRemove', 'onScrub', 'onPage', 'hoverImage', 'pressImage',
    'hoverTint', 'pressTint', 'cursor', 'tooltip', 'hasStateContent', 'onDrop', 'onDropHover', 'onDoubleTap',
    'onTextAction', 'onMagnify', 'onRotate', 'onPress', 'onScroll', 'onLook', 'onFocus', 'dropKinds',
    'justify', 'minWidth', 'minHeight', 'steps', 'markers', 'gradient', 'shadowStyle', 'blur',
    'alphaMorphology', 'pointerTransform', 'rotation3D', 'mask', 'pathData', 'shader', 'physics', 'body',
    'joint', 'scene3d', 'node3d', 'panel3d', 'game', 'sound', 'audio', 'snapshotSource',
    'particles', 'replicate', 'transform', 'anchor', 'blend', 'sampling', 'backdrop', 'stroke',
    'dash', 'lineCap', 'lineJoin', 'fillRule', 'speed', 'timeOffset', 'beginTime', 'scrub',
    'vector', 'rasterize', 'pixelCenter', 'fractionalFrame', 'roundCenter', 'ceilShares', 'aboveNatives', 'aboveNativesInScroll',
    'belowNatives', 'scrollIndicators', 'bendsBottom', 'yieldsToControls', 'declinesFocus', 'dragThreshold', 'longPressDelay', 'onAppear',
    'onDisappear', 'flightSource', 'flightTarget', 'flightTargetId', 'onFlight', 'embedState', 'symbol', 'skipsTab',
    'busy', 'hitThrough', 'roundHit', 'holdsFirst', 'linearGray', 'originalColors', 'greyTint', 'windowPointerPress',
    'caretColor', 'morphRadius', 'stripWheel', 'blocksPaging', 'swallowsScroll', 'controlled', 'overlapping', 'fit',
    'glassSize', 'compact', 'margin', 'widthPercent', 'heightPercent', 'contentInsets', 'rowPin', 'contentType',
    'scrollerInsets', 'alignSelf', 'layoutBox', 'alignSelfValue', 'hasBoxShape', 'progress', 'pager', 'elastic',
    'position', 'lineWidth', 'knob', 'origin', 'step', 'accessibilityAction', 'accessibilityActions', 'onAccessibilityAction',
    'onAccessibilityPress', 'onAccessibilityAdjust', 'twist', 'clockwise', 'vertical', 'cancelIcon', 'iconOffset', 'inset',
    'cutout', 'badge', 'animated', 'force', 'progressUpdateID', 'finishRingFadeOnUpdate', 'loading', 'chartType',
    'series', 'axisX', 'chartRange', 'chartVisible', 'chartOptions', 'chartRangeBinding', 'chartVisibleBinding', 'onZoom',
    'onZoomOut', 'maskContent', 'preventsCapture', 'hidesBackface', 'cube', 'hasEffects', 'hasNonShapeEffects', 'hasSurface',
    'needsLayer', 'stepCount', 'stepsTitled', 'secure', 'limit', 'secretField', 'secretText', 'secretFormat',
    'allow', 'prefix', 'suffix', 'rawText', 'spacing', 'align', 'width', 'height',
    'maxWidth', 'maxHeight', 'grow', 'background', 'foreground', 'cornerRadius', 'opacity', 'font',
    'fontSet', 'lineLimit', 'naturalTextAlignment', 'image', 'value', 'onTap', 'binding', 'hidden',
    'clip', 'disabled',
];
for (const name of passThrough) {
    Object.defineProperty(ElementStyle.prototype, name, {
        get() { return this.element.storedStyle[name]; },
        enumerable: false,
        configurable: true,
    });
}

export const PointerCensus = Object.freeze({
    hoverColor: 1,
    cursor: 2,
    markupText: 4,
    selectableText: 8,
    textActions: 16,
    of(e) {
        const style = e.style;
        let out = 0;
        if (style.hoverColor != null) out |= PointerCensus.hoverColor;
        if (style.cursor.length !== 0 || e.kind === NodeKind.stepSlider) out |= PointerCensus.cursor;
        if (style.onTextAction != null) out |= PointerCensus.textActions;
        if (e.kind === NodeKind.text) {
            if (style.hasMarkup) out |= PointerCensus.markupText;
            if (style.selectable) out |= PointerCensus.selectableText;
        }
        return out;
    },
});
