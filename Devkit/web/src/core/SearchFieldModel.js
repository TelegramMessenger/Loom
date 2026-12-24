import { CGPoint, CGSize, CGRect } from './geometry.js';
import { NSRange } from './Markdown.js';
import { rounded } from './swift.js';
import { Foundation } from './StandardLibrary.js';

const smin = (x, y) => (y < x ? y : x);
const smax = (x, y) => (y >= x ? y : x);

export class LoomSearchFieldState {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static none = new LoomSearchFieldState('none', 0);
    static focus = new LoomSearchFieldState('focus', 1);
}

export class LoomSearchFieldSnapshot {
    constructor(state, query, responder) {
        this.state = state;
        this.query = query;
        this.responder = responder;
    }
    clone() { return new LoomSearchFieldSnapshot(this.state, this.query, this.responder); }
    equals(o) { return o instanceof LoomSearchFieldSnapshot && this.state === o.state && this.query === o.query && this.responder === o.responder; }

    static reported(state, text, responder) {
        return new LoomSearchFieldSnapshot(state, state === LoomSearchFieldState.none ? '' : LoomSearchFieldText.query(text), responder);
    }
}

function trimming(text, set) {
    let start = 0, end = text.length;
    while (start < end && set.has(text.charCodeAt(start))) start++;
    while (end > start && set.has(text.charCodeAt(end - 1))) end--;
    return text.slice(start, end);
}

const newlines = new Set([0xa, 0xd]);

export class LoomSearchFieldText {
    static query(text) { return Foundation.trimmingWhitespacesAndNewlines(text); }
    static singleLine(text) { return trimming(text, newlines); }
}

export class LoomSearchFieldReplacement {
    constructor(replacement, range, fieldIsEmpty) {
        this.insertsAtStart = range.location === 0 && range.length === 0;
        this.isBlank = replacement !== null && replacement !== undefined ? LoomSearchFieldText.query(replacement).length === 0 : false;
        this.isNewline = replacement === '\n';
        this.fieldIsEmpty = fieldIsEmpty;
    }

    equals(o) {
        return o instanceof LoomSearchFieldReplacement && this.insertsAtStart === o.insertsAtStart && this.isBlank === o.isBlank &&
            this.isNewline === o.isNewline && this.fieldIsEmpty === o.fieldIsEmpty;
    }

    get isAccepted() {
        return !this.isNewline && !(this.isBlank && this.insertsAtStart && this.fieldIsEmpty);
    }
}

export class LoomSearchFieldBinding {
    constructor() { this.text = ''; }
    clone() { const b = new LoomSearchFieldBinding(); b.text = this.text; return b; }
    equals(o) { return o instanceof LoomSearchFieldBinding && this.text === o.text; }

    edited(text) {
        if (text === this.text) return false;
        this.text = text;
        return true;
    }

    received(text, fieldText, state, isResponder) {
        if (!this.edited(text)) return { replaces: false, closes: false };
        return { replaces: LoomSearchFieldText.query(fieldText) !== text, closes: text.length === 0 && !isResponder && state === LoomSearchFieldState.focus };
    }
}

export class LoomSearchFieldCaretMove {
    static step(command) {
        switch (command) {
            case 'moveLeft:': return { right: false, extending: false };
            case 'moveRight:': return { right: true, extending: false };
            case 'moveLeftAndModifySelection:': return { right: false, extending: true };
            case 'moveRightAndModifySelection:': return { right: true, extending: true };
            default: return null;
        }
    }

    constructor(selection, anchor, forward, extending, neighbor) {
        const start = selection.location, end = selection.location + selection.length;
        const fixed = anchor ?? (forward ? start : end);
        const moving = fixed === start ? end : start;
        let head;
        if (!extending && selection.length > 0) {
            head = forward ? end : start;
        } else {
            head = neighbor(moving) ?? moving;
        }
        this.head = head;
        this.anchor = extending ? fixed : null;
        this.selection = extending ? new NSRange(smin(fixed, head), Math.abs(head - fixed)) : new NSRange(head, 0);
    }

    equals(o) {
        return o instanceof LoomSearchFieldCaretMove && this.selection.equals(o.selection) && this.anchor === o.anchor && this.head === o.head;
    }
}

export class LoomSearchFieldModel {
    static Cancellation = Object.freeze({
        clear: Object.freeze({ name: 'clear' }),
        close: Object.freeze({ name: 'close' }),
    });

    static Release = Object.freeze({
        ignore: Object.freeze({ name: 'ignore' }),
        cancel: Object.freeze({ name: 'cancel' }),
        focus: Object.freeze({ name: 'focus' }),
        refocus: Object.freeze({ name: 'refocus' }),
    });

    constructor(state = LoomSearchFieldState.none, hasText = false, hasTokens = false, isLoading = false, isClearHidden = false, isBare = false) {
        this.state = state;
        this.hasText = hasText;
        this.hasTokens = hasTokens;
        this.isLoading = isLoading;
        this.isClearHidden = isClearHidden;
        this.isBare = isBare;
    }

    clone() { return new LoomSearchFieldModel(this.state, this.hasText, this.hasTokens, this.isLoading, this.isClearHidden, this.isBare); }
    equals(o) {
        return o instanceof LoomSearchFieldModel && this.state === o.state && this.hasText === o.hasText && this.hasTokens === o.hasTokens &&
            this.isLoading === o.isLoading && this.isClearHidden === o.isClearHidden && this.isBare === o.isBare;
    }

    get isEmpty() { return !this.hasText && !this.hasTokens; }
    get showsText() { return this.state === LoomSearchFieldState.focus || this.hasText; }
    get showsSpinner() { return this.isLoading && this.state === LoomSearchFieldState.focus && !this.isBare; }
    get showsClear() { return this.showsText && !this.showsSpinner && !this.isClearHidden; }
    get cancellation() { return this.hasText ? LoomSearchFieldModel.Cancellation.clear : LoomSearchFieldModel.Cancellation.close; }

    pressesClear(point, layout, scale) {
        return this.showsClear && layout.clearZone(scale).contains(point);
    }

    release(point, pressedClear, isResponder, layout, scale) {
        const R = LoomSearchFieldModel.Release;
        if (!new CGRect(CGPoint.zero, layout.size).contains(point)) return R.ignore;
        if (this.showsSpinner && layout.spinnerFrame.contains(point)) return R.cancel;
        if (pressedClear && layout.clearZone(scale).contains(point)) return R.cancel;
        if (this.state !== LoomSearchFieldState.focus) return R.focus;
        return isResponder ? R.ignore : R.refocus;
    }
}

class BareInsets {
    constructor(left, right) { this.left = left; this.right = right; }
    clone() { return new BareInsets(this.left, this.right); }
    equals(o) { return o instanceof BareInsets && this.left === o.left && this.right === o.right; }
}

export class LoomSearchFieldLayout {
    static BareInsets = BareInsets;
    static inset = 10;
    static get iconSize() { return new CGSize(20, 20); }
    static get spinnerSize() { return new CGSize(18, 18); }

    constructor(size, placeholderSize, searchImageSize, clearSize, tokensWidth = 0, alignsLeft = false, bareInsets = null) {
        this.size = size.clone();
        this.placeholderSize = placeholderSize.clone();
        this.searchImageSize = searchImageSize.clone();
        this.clearSize = clearSize.clone();
        this.tokensWidth = tokensWidth;
        this.alignsLeft = alignsLeft;
        this.bareInsets = bareInsets === null ? null : bareInsets.clone();
    }

    clone() {
        return new LoomSearchFieldLayout(this.size, this.placeholderSize, this.searchImageSize, this.clearSize, this.tokensWidth,
            this.alignsLeft, this.bareInsets);
    }

    equals(o) {
        return o instanceof LoomSearchFieldLayout && this.size.equals(o.size) && this.placeholderSize.equals(o.placeholderSize) &&
            this.searchImageSize.equals(o.searchImageSize) && this.clearSize.equals(o.clearSize) && this.tokensWidth === o.tokensWidth &&
            this.alignsLeft === o.alignsLeft &&
            (this.bareInsets === null ? o.bareInsets === null : this.bareInsets.equals(o.bareInsets));
    }

    get textInset() { return LoomSearchFieldLayout.iconSize.width + LoomSearchFieldLayout.inset / 2 + this.tokensWidth; }

    get holderFrame() {
        const width = this.placeholderSize.width + this.textInset, height = smax(21, LoomSearchFieldLayout.iconSize.height);
        const x = this.alignsLeft ? LoomSearchFieldLayout.inset : rounded((this.size.width - width) / 2);
        return new CGRect(x, rounded((this.size.height - height) / 2), width, height);
    }

    get iconFrame() {
        const icon = LoomSearchFieldLayout.iconSize;
        const slotY = rounded((this.holderFrame.height - icon.height) / 2) - 1;
        return new CGRect(rounded((icon.width - this.searchImageSize.width) / 2),
            slotY + rounded((icon.height - this.searchImageSize.height) / 2),
            this.searchImageSize.width, this.searchImageSize.height);
    }

    get placeholderFrame() {
        return new CGRect(this.textInset, rounded((this.holderFrame.height - this.placeholderSize.height) / 2) - 1,
            this.placeholderSize.width, this.placeholderSize.height);
    }

    get inputFrame() {
        const holder = this.holderFrame;
        const bareInsets = this.bareInsets;
        if (bareInsets !== null) {
            return new CGRect(bareInsets.left - 2, holder.minY + 2, smax(0, this.size.width - bareInsets.left - bareInsets.right + 2), holder.height);
        }
        return new CGRect(holder.minX + this.textInset - 2, holder.minY + 2,
            this.size.width - LoomSearchFieldLayout.inset * 3 - this.clearSize.width * 2 - 5, holder.height);
    }

    get spinnerFrame() {
        const spinner = LoomSearchFieldLayout.spinnerSize;
        return new CGRect(this.size.width - LoomSearchFieldLayout.inset - spinner.width + 2, rounded((this.size.height - spinner.height) / 2),
            spinner.width, spinner.height);
    }

    clearFrame(scale) {
        return new CGRect(this.size.width - LoomSearchFieldLayout.inset - this.clearSize.width,
            rounded((this.size.height - this.clearSize.height) / 2 * scale) / scale, this.clearSize.width, this.clearSize.height);
    }

    clearZone(scale) {
        const bareInsets = this.bareInsets;
        if (bareInsets === null) return this.clearFrame(scale).insetBy(-4, -4);
        return new CGRect(this.size.width - bareInsets.right, 0, bareInsets.right, this.size.height);
    }
}
