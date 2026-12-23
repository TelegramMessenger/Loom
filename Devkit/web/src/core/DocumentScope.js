import { utf8Count, utf8Prefix } from './swift.js';
import { now, DispatchQueue } from './dispatch.js';
import { LoomLibrary, LoomFunction, LoomLibraries } from './Library.js';
import { LoomRuntimeLimits } from './Limits.js';

let eventsLibrary = null;
let journalLibrary = null;

class Destination {
    constructor(runtime) { this.runtime = runtime; }
}

export class LoomDocumentScope {
    static get events() {
        return eventsLibrary ??= new LoomLibrary('events', 'Messages scoped to one document group.', undefined, undefined, [
            new LoomFunction('send', ['topic', 'payload'], undefined, undefined, LoomFunction.Kind.action, undefined, undefined, undefined, undefined, undefined, 'Queues a topic and a value for on message(topic, payload) in the same scope.'),
        ]);
    }

    static get journal() {
        return journalLibrary ??= new LoomLibrary('journal', 'A bounded journal for one document group.', undefined, undefined, [
            new LoomFunction('print', ['value'], undefined, undefined, LoomFunction.Kind.action, undefined, undefined, undefined, undefined, undefined, "Appends the value's text to this scope's journal."),
        ]);
    }

    constructor() {
        this.destinations = [];
        this.messages = [];
        this.scheduled = false;
        this.entries = [];
        this.available = 64.0;
        this.lastRefill = now();
    }

    get journalEntries() { return this.entries.slice(); }

    attach(runtime) {
        if (!(runtime.documentScope == null || runtime.documentScope === this)) return false;
        this.destinations = this.destinations.filter(d => d.runtime != null);
        if (this.destinations.some(d => d.runtime === runtime)) return true;
        if (!(this.destinations.length < 16)) return false;
        this.destinations.push(new Destination(runtime));
        runtime.documentScope = this;
        return true;
    }

    detach(runtime) {
        if (runtime.documentScope !== this) return;
        this.destinations = this.destinations.filter(d => !(d.runtime == null || d.runtime === runtime));
        runtime.documentScope = null;
    }

    libraries(host = LoomLibraries.standard, grants = new Set()) {
        const subtracted = new Set([...grants].filter(g => g !== 'events.send' && g !== 'journal.print'));
        const libraries = host.granted(subtracted);
        libraries.declare(LoomDocumentScope.events);
        libraries.declare(LoomDocumentScope.journal);
        libraries.implementAction('events.send', (args, _call) => {
            if (!(args.length === 2)) return;
            const topic = args[0].asString;
            if (topic === null || topic.length === 0 || !(utf8Count(topic) <= 128) || LoomRuntimeLimits.externalSize(args[1], 16_384) === null) return;
            this.send(args[0], args[1]);
        });
        libraries.implementAction('journal.print', (args, _call) => {
            const value = args.length > 0 ? args[0] : null;
            if (value === null || LoomRuntimeLimits.externalSize(value, 4_096) === null) return;
            this.append(scalarPrefix(value.text, 2_048));
        });
        return libraries;
    }

    takeToken() {
        const t = now();
        this.available = Math.min(64, this.available + (t - this.lastRefill) * 32);
        this.lastRefill = t;
        if (!(this.available >= 1)) return false;
        this.available -= 1;
        return true;
    }

    append(text) {
        if (!this.takeToken()) return;
        if (this.entries.length === 128) this.entries.shift();
        this.entries.push(text);
    }

    send(topic, payload) {
        if (!(this.messages.length < 32 && this.takeToken())) return;
        this.messages.push([topic, payload]);
        if (this.scheduled) return;
        this.scheduled = true;
        DispatchQueue.main.async(() => this.deliver());
    }

    deliver() {
        const messages = this.messages;
        this.messages = [];
        this.scheduled = false;
        this.destinations = this.destinations.filter(d => d.runtime != null);
        const destinations = this.destinations.slice();
        for (const [topic, payload] of messages) {
            for (const destination of destinations) {
                const runtime = destination.runtime;
                if (runtime != null && runtime.documentScope === this) runtime.handle('message', [topic, payload]);
            }
        }
    }
}

function scalarPrefix(text, bytes) {
    let used = 0;
    let end = 0;
    for (const scalar of text) {
        const c = scalar.codePointAt(0);
        const n = c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4;
        if (used + n > bytes) break;
        used += n;
        end += scalar.length;
    }
    return text.slice(0, end);
}
