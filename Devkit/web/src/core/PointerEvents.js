import { Value } from './Value.js';

export const LoomEventPhase = Object.freeze({
    began: 0x1,
    stationary: 0x2,
    changed: 0x4,
    ended: 0x8,
    cancelled: 0x10,
    mayBegin: 0x20,
});

export const LoomModifierFlags = Object.freeze({
    capsLock: 1 << 16,
    shift: 1 << 17,
    control: 1 << 18,
    option: 1 << 19,
    command: 1 << 20,
    numericPad: 1 << 21,
    help: 1 << 22,
    function: 1 << 23,

    names(flags) {
        const list = [];
        if ((flags & LoomModifierFlags.shift) !== 0) list.push(Value.string('shift'));
        if ((flags & LoomModifierFlags.command) !== 0) list.push(Value.string('cmd'));
        if ((flags & LoomModifierFlags.option) !== 0) list.push(Value.string('option'));
        if ((flags & LoomModifierFlags.control) !== 0) list.push(Value.string('ctrl'));
        return Value.list(list);
    },
});

export class LoomPinchEvent {
    constructor(kind, location, phase, amount) {
        this.kind = kind;
        this.location = location;
        this.phase = phase;
        this.amount = amount;
    }

    static Kind = class Kind {
        constructor(name) { this.name = name; Object.freeze(this); }
        static magnify = new Kind('magnify');
        static rotate = new Kind('rotate');
        static allCases = [Kind.magnify, Kind.rotate];
    };
}

export const LoomEventMonitor = Object.freeze({ isMonitor(x) { return x != null && typeof x.cancel === 'function'; } });
