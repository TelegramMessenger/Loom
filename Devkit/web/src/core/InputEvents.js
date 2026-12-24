import { LoomModifierFlags } from './PointerEvents.js';
import { LoomTraceClock } from './TraceClock.js';
import { characterCount } from './swift.js';

export class LoomEventKind {
    constructor(name) { this.name = name; Object.freeze(this); }
    toString() { return this.name; }

    static primaryDown = new LoomEventKind('primaryDown');
    static primaryDragged = new LoomEventKind('primaryDragged');
    static primaryUp = new LoomEventKind('primaryUp');
    static secondaryDown = new LoomEventKind('secondaryDown');
    static secondaryDragged = new LoomEventKind('secondaryDragged');
    static secondaryUp = new LoomEventKind('secondaryUp');
    static otherDown = new LoomEventKind('otherDown');
    static otherDragged = new LoomEventKind('otherDragged');
    static otherUp = new LoomEventKind('otherUp');
    static moved = new LoomEventKind('moved');
    static entered = new LoomEventKind('entered');
    static exited = new LoomEventKind('exited');
    static scroll = new LoomEventKind('scroll');
    static magnify = new LoomEventKind('magnify');
    static smartMagnify = new LoomEventKind('smartMagnify');
    static rotate = new LoomEventKind('rotate');
    static swipe = new LoomEventKind('swipe');
    static keyDown = new LoomEventKind('keyDown');
    static keyUp = new LoomEventKind('keyUp');
    static modifiersChanged = new LoomEventKind('modifiersChanged');
    static other = new LoomEventKind('other');
}

export const LoomInputEvent = Object.freeze({
    protocol: 'LoomInputEvent',
    requirements: Object.freeze([
        'eventKind', 'eventWindow', 'eventPhase', 'eventMomentum', 'eventModifiers', 'rawScrollDelta', 'timestamp',
        'locationInWindow', 'eventNumber', 'clickCount', 'deltaX', 'deltaY', 'scrollingDeltaX', 'scrollingDeltaY',
        'hasPreciseScrollingDeltas', 'isDirectionInvertedFromDevice', 'magnification', 'rotation', 'keyCode', 'isARepeat',
        'characters', 'charactersIgnoringModifiers',
    ]),
});

export class LoomPointerCapture {
    constructor(lock, unlock) {
        this.lock = lock;
        this.unlock = unlock;
    }
    clone() { return new LoomPointerCapture(this.lock, this.unlock); }
}

export const LoomInputHost = Object.freeze({
    protocol: 'LoomInputHost',
    requirements: Object.freeze([
        'modifiers', 'isActive', 'eventTime', 'reducesMotion', 'reducesTransparency', 'onAccessibilityChange', 'hasModal$over',
        'capturePointer$in$lost', 'onDeactivation', 'onKeyLoss$of$_', 'monitor',
    ]),
    eventTime(host) { return host.eventTime ?? LoomHostClock.now; },
    adopt(Type) {
        if (!('eventTime' in Type.prototype)) {
            Object.defineProperty(Type.prototype, 'eventTime', { configurable: true, get() { return LoomHostClock.now; } });
        }
        return Type;
    },
});

const digits = new Map([[29, 0], [18, 1], [19, 2], [20, 3], [21, 4], [23, 5], [22, 6], [26, 7], [28, 8], [25, 9],
    [82, 0], [83, 1], [84, 2], [85, 3], [86, 4], [87, 5], [88, 6], [89, 7], [91, 8], [92, 9]]);

export const LoomKeyNames = Object.freeze({
    digit(keyCode) { return digits.get(keyCode) ?? null; },

    navigation(keyCode) {
        switch (keyCode) {
            case 123: return 'left';
            case 124: return 'right';
            case 125: return 'down';
            case 126: return 'up';
            case 53: return 'escape';
            case 116: return 'pageUp';
            case 121: return 'pageDown';
            case 115: return 'home';
            case 119: return 'end';
            case 36: case 76: return 'return';
            case 51: return 'delete';
            case 117: return 'forwardDelete';
            case 49: return 'space';
            default: return null;
        }
    },

    shortcut(keyCode, characters, modifiers) {
        if (keyCode === 48) return 'tab';
        if ((modifiers & (LoomModifierFlags.control | LoomModifierFlags.command)) === 0) return null;
        const lowered = characters == null ? null : characters.toLowerCase();
        const scalar = lowered === null ? null : lowered.codePointAt(0);
        if (lowered === null || characterCount(lowered) !== 1 || scalar === undefined
            || !((scalar >= 0x61 && scalar <= 0x7a) || (scalar >= 0x30 && scalar <= 0x39))) {
            if ((modifiers & LoomModifierFlags.shift) === 0) return null;
            const d = LoomKeyNames.digit(keyCode);
            return d === null ? null : String(d);
        }
        return lowered;
    },
});

export const LoomHostClock = Object.freeze({
    get now() { return LoomTraceClock.uptimeNanoseconds() / 1_000_000_000; },
});
