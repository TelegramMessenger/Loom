import { Value } from './Value.js';
import { DropKinds } from './Style.js';
import { LoomTrust } from './Library.js';
import { eq } from './swift.js';

export class LoomDropContents {
    constructor(kinds, files = [], text = '', board = '') {
        this.kinds = kinds;
        this.files = files;
        this.text = text;
        this.board = board;
    }

    clone() { return this; }
    equals(o) { return o instanceof LoomDropContents && this.kinds === o.kinds && eq(this.files, o.files) && this.text === o.text && this.board === o.board; }

    hoverArguments(revealed) {
        return [DropKinds.list(this.kinds), Value.list(revealed ? this.files.map(f => Value.string(f)) : []), Value.string(revealed ? this.text : '')];
    }

    get dropArguments() { return this.hoverArguments(true).concat([Value.string(this.board)]); }
}

export class LoomDropTargets {
    constructor() {
        this.targets = [];
    }

    clone() { const c = new LoomDropTargets(); c.targets = this.targets.slice(); return c; }

    get isEmpty() { return this.targets.length === 0; }
    get elements() { return this.targets.map(t => t.element).filter(e => e != null); }

    static accepts(element, kinds) {
        const style = element.style;
        return (style.onDrop != null || style.onDropHover != null) && !style.disabled && (style.dropKinds & kinds) !== 0;
    }

    static chain(element, kinds) {
        const chain = [];
        let next = element;
        while (next != null) {
            if (LoomDropTargets.accepts(next, kinds)) chain.push(next);
            next = next.parent;
        }
        return chain.reverse();
    }

    move(chain) {
        const old = this.elements;
        this.targets = chain.map(element => ({ element }));
        return {
            left: old.filter(element => !chain.some(e => e === element)).reverse(),
            entered: chain.filter(element => !old.some(e => e === element)),
        };
    }
}

export class LoomDropSession {
    constructor(contents) {
        this.contents = contents;
        this.targets = new LoomDropTargets();
    }

    get isTaken() { return !this.targets.isEmpty; }
    get elements() { return this.targets.elements; }

    accepts(element) {
        return LoomDropTargets.accepts(element, this.contents.kinds);
    }

    lands(element) {
        return element.style.onDrop != null && this.accepts(element);
    }

    move(element, runtime) {
        const { left, entered } = this.targets.move(LoomDropTargets.chain(element, this.contents.kinds));
        if (!(left.length !== 0 || entered.length !== 0)) return false;
        const content = this.contents.hoverArguments(runtime.trust.rawValue >= LoomTrust.app.rawValue);
        const report = (element, hovering) => {
            const action = element.style.onDropHover;
            if (action == null) return;
            runtime.perform(action, element, [Value.bool(hovering)].concat(content));
        };
        for (const element of left) report(element, false);
        for (const element of entered) report(element, true);
        return true;
    }

    hover(runtime, element, relayout) {
        if (this.contents.kinds === 0) return false;
        if (this.move(element(), runtime())) {
            relayout();
            if (this.move(element(), runtime())) relayout();
        }
        return this.isTaken;
    }

    drop(element, runtime) {
        if (element == null || !this.lands(element)) return false;
        const action = element.style.onDrop;
        if (action == null) return false;
        runtime.perform(action, element, this.contents.dropArguments);
        return true;
    }
}
