import { NodeKind } from './Document.js';
import { Element } from './Runtime.js';
import { LoomSpokenContent } from './SpokenContent.js';

export const LoomAccessibilityText = Object.freeze({ typealias: 'LoomAccessibilityText' });

export class LoomAccessibilityRole {
    constructor(name) { this.name = name; Object.freeze(this); }
    toString() { return this.name; }

    static init$_(state) {
        return state === LoomSpokenContent.State.radioButton ? LoomAccessibilityRole.radioButton : LoomAccessibilityRole.checkBox;
    }

    static init$named(name) {
        if (name.length === 0) return null;
        const state = LoomSpokenContent.State.init$role(name);
        if (state !== null) return LoomAccessibilityRole.init$_(state);
        switch (name) {
            case 'button': case 'buttonWithChildren': return LoomAccessibilityRole.button;
            case 'staticText': case 'staticTextValue': case 'text': case 'sensitive': return LoomAccessibilityRole.staticText;
            case 'link': return LoomAccessibilityRole.link;
            case 'image': return LoomAccessibilityRole.image;
            case 'slider': return LoomAccessibilityRole.slider;
            case 'levelIndicator': return LoomAccessibilityRole.levelIndicator;
            case 'progressIndicator': return LoomAccessibilityRole.progressIndicator;
            case 'group': case 'groupWithChildren': return LoomAccessibilityRole.group;
            case 'row': return LoomAccessibilityRole.row;
            case 'menuItem': return LoomAccessibilityRole.menuItem;
            case 'tabGroup': return LoomAccessibilityRole.tabGroup;
            default: return null;
        }
    }

    static exposesChildren(name) { return name === 'groupWithChildren' || name === 'buttonWithChildren'; }

    get holdsState() { return this === LoomAccessibilityRole.checkBox || this === LoomAccessibilityRole.radioButton; }
}
for (const name of ['button', 'checkBox', 'radioButton', 'staticText', 'link', 'image', 'slider', 'levelIndicator',
    'progressIndicator', 'group', 'row', 'menuItem', 'tabGroup', 'textField', 'radioGroup']) {
    LoomAccessibilityRole[name] = new LoomAccessibilityRole(name);
}
LoomAccessibilityRole.allCases = Object.freeze(['button', 'checkBox', 'radioButton', 'staticText', 'link', 'image', 'slider',
    'levelIndicator', 'progressIndicator', 'group', 'row', 'menuItem', 'tabGroup', 'textField', 'radioGroup']
    .map(n => LoomAccessibilityRole[n]));

const WHITESPACE = /[\p{Z}\u0009-\u000d\u0085]/u;
function trimmed(s) {
    const cps = Array.from(s);
    let lo = 0;
    let hi = cps.length;
    while (lo < hi && WHITESPACE.test(cps[lo])) lo++;
    while (hi > lo && WHITESPACE.test(cps[hi - 1])) hi--;
    return lo === 0 && hi === cps.length ? s : cps.slice(lo, hi).join('');
}

const ALPHABETIC = /\p{Alphabetic}/u;
function solid(cp) { return (cp >= 33 && cp <= 126) || ALPHABETIC.test(String.fromCodePoint(cp)); }

export class LoomAccessibilityReader {
    role(e, parsedText = { value: null }) {
        const explicit = e.style.accessibilityRole;
        if (explicit === 'none') return null;
        const named = LoomAccessibilityRole.init$named(explicit);
        if (named !== null) return named;
        if (this.hasAdjustables && e.style.onAccessibilityAdjust != null && e.style.onTap == null && this.pressAction(e) == null) {
            return LoomAccessibilityRole.slider;
        }
        switch (e.kind) {
            case NodeKind.text: {
                if (this.offersTextActions(e)) return LoomAccessibilityRole.group;
                const parent = e.layoutParent;
                if (parent?.kind === NodeKind.button || (parent != null && parent.style.onTap != null)) return null;
                if (this.pressAction(e) != null) return LoomAccessibilityRole.button;
                const text = this.styledText(e);
                if (text == null) return LoomAccessibilityRole.staticText;
                parsedText.value = text.string;
                if (text.links.length === 0) return LoomAccessibilityRole.staticText;
                return e.singleLink(() => text) === null ? LoomAccessibilityRole.group : LoomAccessibilityRole.link;
            }
            case NodeKind.button: return LoomAccessibilityRole.button;
            case NodeKind.toggle: return LoomAccessibilityRole.checkBox;
            case NodeKind.slider: case NodeKind.stepSlider: return LoomAccessibilityRole.slider;
            case NodeKind.progress: return LoomAccessibilityRole.progressIndicator;
            case NodeKind.image:
                return e.style.checkmark.length !== 0 ? LoomAccessibilityRole.checkBox
                    : (e.style.accessibilityLabel.length === 0 ? null : LoomAccessibilityRole.image);
            case NodeKind.textField: case NodeKind.searchField: case NodeKind.tokenField: return LoomAccessibilityRole.textField;
            case NodeKind.segments: return LoomAccessibilityRole.radioGroup;
            case NodeKind.chart: return LoomAccessibilityRole.image;
            case NodeKind.chartPreview: return LoomAccessibilityRole.slider;
            case NodeKind.chartLegend: return LoomAccessibilityRole.group;
            default:
                if (e.style.onTap != null || this.pressAction(e) != null) return LoomAccessibilityRole.button;
                return e.style.accessibilityLabel.length === 0 || this.holdsReadableViews(e) ? null : LoomAccessibilityRole.group;
        }
    }

    role$of$parsedText(e, parsedText) { return this.role(e, parsedText); }
    role$of(e) { return this.role(e); }

    holdsReadableViews(e) {
        return e.children.some(child => {
            if (child.style.hidden || child.style.accessibilityRole === 'none' || !e.hostsChosenAlternative(child)) return false;
            return child.kind.isScroll || child.kind.isFieldInput || child.style.accessibilityLabel.length !== 0
                || this.isReadable(child) || this.role(child) !== null || this.holdsReadableViews(child);
        });
    }

    text(e, parsed = null) {
        let raw;
        if (e.style.secretText.length !== 0) {
            raw = this.readsSensitive ? (this.secretText(e) ?? '') : '';
        } else {
            const styled = parsed ?? this.styledText(e)?.string ?? null;
            raw = styled !== null ? styled : e.style.text;
        }
        if (raw.length === 0) return raw;
        const first = raw.codePointAt(0);
        const last = Array.from(raw.slice(-2)).pop().codePointAt(0);
        if (solid(first) && solid(last)) return raw;
        return trimmed(raw);
    }
}

export function install() {
    Object.assign(Element.prototype, {
        singleLink(content) {
            if (this.style.onTap != null) return null;
            const text = typeof content === 'function' ? content() : content;
            if (text == null || text.links.length !== 1) return null;
            const link = text.links[0];
            if (!(link.range.location >= 0) || link.range.location + link.range.length > text.string.length) return null;
            const whole = trimmed(text.string);
            const part = trimmed(text.string.substring(link.range.location, link.range.location + link.range.length));
            return whole.length !== 0 && part === whole ? link.target : null;
        },
    });
}
