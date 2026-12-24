import { Value } from './Value.js';
import { NodeKind } from './Document.js';

export class DocumentWindowInputPhase {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static none = new DocumentWindowInputPhase('none', '');
    static began = new DocumentWindowInputPhase('began', 'began');
    static changed = new DocumentWindowInputPhase('changed', 'changed');
    static ended = new DocumentWindowInputPhase('ended', 'ended');
    static cancelled = new DocumentWindowInputPhase('cancelled', 'cancelled');
    static allCases = Object.freeze([DocumentWindowInputPhase.none, DocumentWindowInputPhase.began, DocumentWindowInputPhase.changed,
        DocumentWindowInputPhase.ended, DocumentWindowInputPhase.cancelled]);
    static fromRaw(raw) { return DocumentWindowInputPhase.allCases.find(c => c.rawValue === raw) ?? null; }
    toString() { return this.rawValue; }
}

export const DocumentWindowInput = ({
    Phase: DocumentWindowInputPhase,
    scroll(dx, dy, phase, precise, momentum) { return { $: 'scroll', dx, dy, phase, precise, momentum }; },
    primary(control) { return { $: 'primary', control }; },
    context: Object.freeze({ $: 'context' }),
});

export class DocumentEventHost {
    static get wheelRest() { return 0.1; }
    static get liveScrollHandler() { return 'liveScroll'; }
    static get windowInputHandler() { return 'windowInput'; }

    reportLiveScroll(e, started) {
        if (!(e.kind === NodeKind.scroll && this.runtime.hasHandler(DocumentEventHost.liveScrollHandler))) return;
        const offset = e.scrollOffset.y;
        if (started) {
            this.documentLiveScroll = e;
            this.documentLiveScrollOffset = offset;
        } else {
            if (this.documentLiveScroll !== e) return;
            this.documentLiveScroll = null;
        }
        this.reportDocumentEvent(DocumentEventHost.liveScrollHandler,
            [Value.string(started ? 'began' : 'ended'), Value.double(offset), this.scrollIdentifier(e), Value.double(this.documentEventTime)], true);
    }

    reportLiveScrollStep(e, now = true) {
        const offset = e.scrollOffset.y;
        if (offset === this.documentLiveScrollOffset) return;
        this.documentLiveScrollOffset = offset;
        this.reportDocumentEvent(DocumentEventHost.liveScrollHandler,
            [Value.string('changed'), Value.double(offset), this.scrollIdentifier(e), Value.double(this.documentEventTime)], now);
    }

    reportDocumentEvent(name, args, now) {
        if (!(this.runtime.handle(name, args) && now && this.runtime.hasPendingChanges)) return;
        this.updateNow();
    }

    scrollIdentifier(e) {
        return e.style.id.length === 0 ? Value.null : Value.string(e.style.id);
    }

    reportWindowInput(input, over) {
        let args;
        switch (input.$) {
            case 'scroll':
                args = [Value.string('scroll'), Value.double(input.dx), Value.double(input.dy), Value.string(input.phase.rawValue),
                    Value.bool(input.precise), Value.bool(over), Value.bool(input.momentum)];
                break;
            default: {
                const kind = input.$ === 'primary' && input.control === false ? 'press' : 'menu';
                args = [Value.string(kind), Value.double(0), Value.double(0), Value.string(''), Value.bool(false), Value.bool(over), Value.bool(false)];
            }
        }
        this.reportDocumentEvent(DocumentEventHost.windowInputHandler, args, true);
    }
}
