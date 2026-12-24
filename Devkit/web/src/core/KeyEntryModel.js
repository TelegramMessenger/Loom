import { Value } from './Value.js';
import { LoomRecord } from './Record.js';
import { Range, characters, characterCount } from './swift.js';
import { NSRange } from './Markdown.js';

function smin(x, y) { return y < x ? y : x; }
function smax(x, y) { return y >= x ? y : x; }

function record(pairs) { return Value.record(LoomRecord.pairs(pairs)); }

const ActionProto = {
    equals(o) {
        if (o == null || o.$ !== this.$) return false;
        switch (this.$) {
            case 'moveFocus': return this.forward === o.forward;
            case 'command': return this._0 === o._0 && this.shift === o.shift;
            default: return true;
        }
    },
};
function action(fields) { return Object.freeze(Object.assign(Object.create(ActionProto), fields)); }
const Action = Object.freeze({
    submit: action({ $: 'submit' }),
    moveFocus(forward) { return action({ $: 'moveFocus', forward }); },
    selectAll: action({ $: 'selectAll' }),
    pass: action({ $: 'pass' }),
    command(_0, shift) { return action({ $: 'command', _0, shift }); },
    ignore: action({ $: 'ignore' }),
});

const commands = new Map([
    ['deleteBackward:', ['deleteBackward', false]],
    ['deleteBackwardByDecomposingPreviousCharacter:', ['deleteBackward', false]],
    ['deleteForward:', ['deleteForward', false]],
    ['deleteWordBackward:', ['deleteToStart', false]],
    ['deleteToBeginningOfLine:', ['deleteToStart', false]],
    ['deleteToBeginningOfParagraph:', ['deleteToStart', false]],
    ['deleteWordForward:', ['deleteToEnd', false]],
    ['deleteToEndOfLine:', ['deleteToEnd', false]],
    ['deleteToEndOfParagraph:', ['deleteToEnd', false]],
    ['moveLeft:', ['left', false]],
    ['moveBackward:', ['left', false]],
    ['moveRight:', ['right', false]],
    ['moveForward:', ['right', false]],
    ['moveLeftAndModifySelection:', ['left', true]],
    ['moveBackwardAndModifySelection:', ['left', true]],
    ['moveRightAndModifySelection:', ['right', true]],
    ['moveForwardAndModifySelection:', ['right', true]],
    ['moveUp:', ['home', false]],
    ['moveWordLeft:', ['home', false]],
    ['moveWordBackward:', ['home', false]],
    ['moveToBeginningOfLine:', ['home', false]],
    ['moveToLeftEndOfLine:', ['home', false]],
    ['moveToBeginningOfParagraph:', ['home', false]],
    ['moveToBeginningOfDocument:', ['home', false]],
    ['scrollToBeginningOfDocument:', ['home', false]],
    ['moveUpAndModifySelection:', ['home', true]],
    ['moveWordLeftAndModifySelection:', ['home', true]],
    ['moveWordBackwardAndModifySelection:', ['home', true]],
    ['moveToBeginningOfLineAndModifySelection:', ['home', true]],
    ['moveToLeftEndOfLineAndModifySelection:', ['home', true]],
    ['moveParagraphBackwardAndModifySelection:', ['home', true]],
    ['moveToBeginningOfDocumentAndModifySelection:', ['home', true]],
    ['moveDown:', ['end', false]],
    ['moveWordRight:', ['end', false]],
    ['moveWordForward:', ['end', false]],
    ['moveToEndOfLine:', ['end', false]],
    ['moveToRightEndOfLine:', ['end', false]],
    ['moveToEndOfParagraph:', ['end', false]],
    ['moveToEndOfDocument:', ['end', false]],
    ['scrollToEndOfDocument:', ['end', false]],
    ['moveDownAndModifySelection:', ['end', true]],
    ['moveWordRightAndModifySelection:', ['end', true]],
    ['moveWordForwardAndModifySelection:', ['end', true]],
    ['moveToEndOfLineAndModifySelection:', ['end', true]],
    ['moveToRightEndOfLineAndModifySelection:', ['end', true]],
    ['moveParagraphForwardAndModifySelection:', ['end', true]],
    ['moveToEndOfDocumentAndModifySelection:', ['end', true]],
]);

export class LoomKeyEntry {
    constructor(text = '', selection = new Range(0, 0)) {
        const count = characterCount(text);
        this.text = text;
        this.selection = new Range(smin(smax(0, selection.lowerBound), count), smin(smax(0, selection.upperBound), count));
    }

    static get Action() { return Action; }

    static init$text$markers(text, markers) {
        return new LoomKeyEntry(text, LoomKeyEntry.selection(markers));
    }

    clone() { return new LoomKeyEntry(this.text, this.selection); }
    equals(o) { return o instanceof LoomKeyEntry && this.text === o.text && this.selection.equals(o.selection); }

    static selection(markers) {
        const ends = markers.asList;
        const first = ends !== null && ends.length > 0 ? ends[0].asInt : null;
        if (first === null) return new Range(0, 0);
        const last = ends.length > 1 ? ends[1].asInt ?? first : first;
        return new Range(smin(first, last), smax(first, last));
    }

    get selected() {
        return characters(this.text).slice(this.selection.lowerBound, this.selection.lowerBound + this.selection.count).join('');
    }

    utf16Range(range) {
        const chars = characters(this.text);
        const before = chars.slice(0, smax(0, range.lowerBound)).join('');
        const inside = chars.slice(smax(0, range.lowerBound), smax(0, range.lowerBound) + range.count).join('');
        return new NSRange(before.length, inside.length);
    }

    characterRange(range) {
        const text = this.text;
        const count = text.length;
        const lower = smin(smax(0, range.location), count);
        const last = range.location + range.length;
        const upper = smin(smax(lower, last), count);
        const boundaries = new Map([[0, 0]]);
        let offset = 0, index = 0;
        for (const c of characters(text)) {
            offset += c.length;
            index += 1;
            boundaries.set(offset, index);
        }
        const from = boundaries.get(lower) ?? 0;
        const to = boundaries.get(upper) ?? index;
        return new Range(from, smax(from, to));
    }

    static action(binding) {
        switch (binding) {
            case 'insertNewline:': case 'insertLineBreak:': case 'insertNewlineIgnoringFieldEditor:': return Action.submit;
            case 'insertTab:': case 'insertTabIgnoringFieldEditor:': return Action.moveFocus(true);
            case 'insertBacktab:': return Action.moveFocus(false);
            case 'selectAll:': return Action.selectAll;
            case 'cancelOperation:': return Action.pass;
            default: {
                const c = commands.get(binding);
                return c === undefined ? Action.ignore : Action.command(c[0], c[1]);
            }
        }
    }

    static command(name, shift = false) {
        return record([['kind', Value.string('command')], ['name', Value.string(name)], ['shift', Value.bool(shift)]]);
    }

    static text(kind, text) { return record([['kind', Value.string(kind)], ['text', Value.string(text)]]); }

    static focus(focused) { return record([['kind', Value.string('focus')], ['focused', Value.bool(focused)]]); }

    static select(range) {
        return record([['kind', Value.string('select')], ['start', Value.int(range.lowerBound)], ['end', Value.int(range.upperBound)]]);
    }

    static pointer(kind, point, clicks, shift, wasFocused) {
        return record([['kind', Value.string(kind)], ['x', Value.double(point.x)], ['y', Value.double(point.y)], ['clicks', Value.int(clicks)],
            ['shift', Value.bool(shift)], ['wasFocused', Value.bool(wasFocused)]]);
    }
}
