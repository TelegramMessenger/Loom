import { Value, K } from './Value.js';
import { LoomTraceClock } from './TraceClock.js';
import { eq, format, characterCount, prefix, hashString, hashCombine } from './swift.js';

export class LoomSourceSite {
    constructor(file, line, column) {
        this.file = file;
        this.line = line;
        this.column = column;
    }
    clone() { return new LoomSourceSite(this.file, this.line, this.column); }
    equals(o) { return o instanceof LoomSourceSite && o.file === this.file && o.line === this.line && o.column === this.column; }
    hash() { return hashCombine(hashCombine(hashString(this.file ?? ''), this.line), this.column); }
    get description() { return `${this.file ?? 'document'}:${this.line}:${this.column}`; }
    toString() { return this.description; }
}

class LoomSymbolKind {
    constructor(name) { this.name = name; this.rawValue = name; Object.freeze(this); }
    toString() { return this.name; }
    static fromRaw(s) { return LoomSymbolKind.allCases.find(k => k.rawValue === s) ?? null; }
}
LoomSymbolKind.allCases = Object.freeze(['function', 'lambda', 'component', 'expression'].map(n => (LoomSymbolKind[n] = new LoomSymbolKind(n))));

export class LoomSymbol {
    static Kind = LoomSymbolKind;

    constructor(name, kind, site, parent = -1) {
        this.name = name;
        this.kind = kind;
        this.site = site;
        this.parent = parent;
    }
    clone() { return new LoomSymbol(this.name, this.kind, this.site?.clone() ?? null, this.parent); }
    equals(o) { return o instanceof LoomSymbol && o.name === this.name && o.kind === this.kind && eq(this.site, o.site) && o.parent === this.parent; }
    hash() { return hashCombine(hashString(this.name), this.parent); }
}

export const LoomDocumentFunction = Object.freeze({
    pure: (index, arity) => ({ $: 'pure', index, arity }),
    action: async => ({ $: 'action', async }),
    higherOrder: Object.freeze({ $: 'higherOrder' }),
});

export class LoomDebugSymbols {
    constructor() {
        this.exprs = new Map();
        this.documentFunctions = new Map();
        this.calls = [];
        this.nodeCalls = new Map();
        this.nodeSites = new Map();
    }

    equals(o) { return o instanceof LoomDebugSymbols; }
    hash() { return 0; }

    assignRootFile(name, directories = []) {
        const prefixes = directories.map(d => (d.endsWith('/') ? d : d + '/'));
        const fill = site => {
            if (site === null || site === undefined) return null;
            const s = site.clone();
            if (s.file !== null && s.file !== undefined) {
                const p = prefixes.find(x => s.file.startsWith(x));
                if (p === undefined) return s;
                s.file = s.file.slice(p.length);
            } else {
                s.file = name;
            }
            return s;
        };
        for (const [key, symbol] of this.exprs) {
            const copy = symbol.clone();
            copy.site = fill(symbol.site);
            this.exprs.set(key, copy);
        }
        for (let i = 0; i < this.calls.length; i++) {
            const copy = this.calls[i].clone();
            copy.site = fill(this.calls[i].site);
            this.calls[i] = copy;
        }
        for (const [key, site] of this.nodeSites) {
            const filled = fill(site);
            if (filled === null) this.nodeSites.delete(key);
            else this.nodeSites.set(key, filled);
        }
    }

    componentChain(node) {
        const chain = [];
        let call = this.nodeCalls.get(node) ?? -1;
        while (call >= 0 && call < this.calls.length && chain.length < 64) {
            chain.push(this.calls[call]);
            call = this.calls[call].parent;
        }
        return chain;
    }
}

export class LoomDebugSymbolSlot {
    constructor(symbols = null) { this.symbols = symbols; }
    clone() { return new LoomDebugSymbolSlot(this.symbols); }
    equals(o) { return o instanceof LoomDebugSymbolSlot; }
    hash() { return 0; }
}

export class LoomTraceFrame {
    constructor(name, kind, site, args = []) {
        this.name = name;
        this.kind = kind;
        this.site = site;
        this.arguments = args;
    }
    clone() { return new LoomTraceFrame(this.name, this.kind, this.site?.clone() ?? null, this.arguments.slice()); }
    equals(o) {
        return o instanceof LoomTraceFrame && o.name === this.name && o.kind === this.kind && eq(this.site, o.site) && eq(this.arguments, o.arguments);
    }
    hash() { return hashString(this.name); }
    get description() {
        let line = `at ${this.name}`;
        if (this.site) line += ` (${this.site.description})`;
        if (this.arguments.length !== 0) line += ' with ' + this.arguments.join(', ');
        return line;
    }
    toString() { return this.description; }
}

export class LoomRuntimeFault {
    constructor(message, frames) {
        this.message = message;
        this.frames = frames;
    }
    clone() { return new LoomRuntimeFault(this.message, this.frames.map(f => f.clone())); }
    equals(o) { return o instanceof LoomRuntimeFault && o.message === this.message && eq(this.frames, o.frames); }
    hash() { return hashString(this.message); }
    get description() {
        const lines = [this.message];
        const frames = this.frames;
        let i = 0;
        while (i < frames.length) {
            let end = i + 1;
            while (end < frames.length && frames[end].name === frames[i].name && eq(frames[end].site, frames[i].site)) end += 1;
            const shown = end - i > 4 ? 2 : end - i;
            for (const frame of frames.slice(i, i + shown)) lines.push('    ' + frame.description);
            if (end - i > shown) lines.push(`    … ${end - i - shown} more calls of ${frames[i].name}`);
            i = end;
        }
        return lines.join('\n');
    }
    toString() { return this.description; }
}

class Fault {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    toString() { return this.name; }
    static fromRaw(s) { return Fault.allCases.find(f => f.rawValue === s) ?? null; }
}
Fault.instructionLimit = new Fault('instructionLimit', 'expression instruction limit');
Fault.stackLimit = new Fault('stackLimit', 'expression stack limit');
Fault.callDepth = new Fault('callDepth', 'call depth limit');
Fault.allCases = Object.freeze([Fault.instructionLimit, Fault.stackLimit, Fault.callDepth]);

export class LoomEvaluationProbe {
    static Fault = Fault;

    constructor() {
        this.calls = [];
        this.evaluations = [];
        this.selfNanos = [];
        this.totalNanos = [];
        this.active = [];
        this.frames = [];
        this.pending = null;
        this.evaluationCount = 0;
        this.evaluationNanos = 0;
    }

    prepare(count) {
        if (!(this.calls.length < count)) return;
        const extra = count - this.calls.length;
        for (let i = 0; i < extra; i++) {
            this.calls.push(0);
            this.evaluations.push(0);
            this.selfNanos.push(0);
            this.totalNanos.push(0);
            this.active.push(0);
        }
    }

    static now() { return LoomTraceClock.uptimeNanoseconds(); }

    enter(expr, base, count) {
        const i = expr;
        if (i >= this.calls.length) this.prepare(i + 1);
        if (!(i >= 0)) return;
        this.calls[i] += 1;
        this.active[i] += 1;
        this.frames.push({ expr, start: LoomEvaluationProbe.now(), child: 0, base, count });
    }

    leave() {
        const frame = this.frames.pop();
        if (frame === undefined) return;
        const elapsed = LoomEvaluationProbe.now() - frame.start;
        const i = frame.expr;
        if (!(i >= 0 && i < this.calls.length)) return;
        this.selfNanos[i] += elapsed > frame.child ? elapsed - frame.child : 0;
        this.active[i] -= 1;
        if (this.active[i] === 0) this.totalNanos[i] += elapsed;
        if (this.frames.length === 0) {
            this.evaluationNanos += elapsed;
        } else {
            this.frames[this.frames.length - 1].child += elapsed;
        }
    }

    beginEvaluation(expr) {
        const i = expr;
        if (i >= this.evaluations.length) this.prepare(i + 1);
        if (i >= 0) this.evaluations[i] += 1;
        this.evaluationCount += 1;
        this.enter(expr, -1, 0);
    }

    endEvaluation() {
        this.leave();
        if (!(this.frames.length === 0) || this.pending === null) return null;
        const found = this.pending;
        this.pending = null;
        return found;
    }

    fault(kind, stack, callee = -1, base = -1, count = 0) {
        if (this.pending !== null) return;
        const exprs = [];
        const args = [];
        const values = (b, c) => {
            if (!(b >= 0)) return [];
            const out = [];
            for (let k = 0; k < Math.min(c, 4); k++) out.push(stack.at(b + k) ?? Value.null);
            return out;
        };
        if (callee >= 0) {
            exprs.push(callee);
            args.push(values(base, count));
        }
        const reversed = this.frames.slice().reverse().slice(0, 48);
        for (const frame of reversed) {
            exprs.push(frame.expr);
            args.push(values(frame.base, frame.count));
        }
        this.pending = { fault: kind, frames: exprs, arguments: args };
    }

    clearCounters() {
        for (let i = 0; i < this.calls.length; i++) {
            this.calls[i] = 0;
            this.evaluations[i] = 0;
            this.selfNanos[i] = 0;
            this.totalNanos[i] = 0;
        }
        this.evaluationCount = 0;
        this.evaluationNanos = 0;
    }
}

function caseName(x) { return x && typeof x === 'object' && 'name' in x ? String(x.name) : String(x); }

class ProfilerReport {
    constructor(label, evaluations, functionCalls, evaluationMs, rows) {
        this.label = label;
        this.evaluations = evaluations;
        this.functionCalls = functionCalls;
        this.evaluationMs = evaluationMs;
        this.rows = rows;
    }

    text(top = 20) {
        const lines = [format('%@: %d evaluations, %d function calls, %.3f ms evaluating', this.label, this.evaluations, this.functionCalls, this.evaluationMs)];
        if (this.rows.length === 0) return lines[0];
        lines.push('      self ms   total ms    calls  evals  name');
        for (const row of this.rows.slice(0, top)) {
            let line = format('  %9.3f  %9.3f  %7d  %5d  ', row.selfMs, row.totalMs, row.calls, row.evaluations) + row.name;
            if (row.site) line += `  ${row.site.description}`;
            if (row.owner !== null) line += `  [${row.owner}]`;
            lines.push(line);
        }
        if (this.rows.length > top) lines.push(`  … ${this.rows.length - top} more`);
        return lines.join('\n');
    }
}

export class LoomProfiler {
    static faultLimit = 64;
    static Report = ProfilerReport;

    constructor() {
        this.probe = new LoomEvaluationProbe();
        this.faults = [];
        this.onFault = null;
    }

    get evaluations() { return this.probe.evaluationCount; }

    reset() { this.probe.clearCounters(); }

    clearFaults() { this.faults = []; }

    record(fault) {
        if (this.faults.length >= LoomProfiler.faultLimit) this.faults.shift();
        this.faults.push(fault);
        this.onFault?.(fault);
    }

    report(document, label = 'profile') {
        const owners = LoomProfiler.owners(document);
        const symbols = document.symbols;
        const rows = [];
        let functionCalls = 0;
        const probe = this.probe;
        for (let i = 0; i < probe.calls.length; i++) {
            if (!(probe.calls[i] > 0)) continue;
            const e = i;
            const evaluations = probe.evaluations[i];
            const named = symbols?.exprs.get(e) ?? null;
            if (named !== null) functionCalls += probe.calls[i] - evaluations;
            const symbol = named ?? LoomProfiler.expressionSymbol(e, document, owners);
            const owner = owners.get(e);
            rows.push({
                name: symbol.name, kind: symbol.kind, site: symbol.site,
                owner: named === null ? null : (owner !== undefined ? LoomProfiler.ownerText(owner, document) : null),
                calls: probe.calls[i], evaluations,
                selfMs: probe.selfNanos[i] / 1_000_000, totalMs: probe.totalNanos[i] / 1_000_000,
            });
        }
        rows.sort((a, b) => (a.selfMs !== b.selfMs ? b.selfMs - a.selfMs : b.calls - a.calls));
        return new ProfilerReport(label, probe.evaluationCount, functionCalls, probe.evaluationNanos / 1_000_000, rows);
    }

    trace(fault, exprs, args, document, redactor) {
        const owners = LoomProfiler.owners(document);
        const frames = [];
        exprs.forEach((e, n) => {
            const symbol = document.symbols?.exprs.get(e) ?? LoomProfiler.expressionSymbol(e, document, owners);
            const values = n < args.length ? args[n].map(v => LoomProfiler.describe(redactor.value(v))) : [];
            frames.push(new LoomTraceFrame(symbol.name, symbol.kind, symbol.site, values));
            const owner = owners.get(e);
            if (n === exprs.length - 1 && owner !== undefined) {
                for (const call of document.symbols?.componentChain(owner.node) ?? []) {
                    frames.push(new LoomTraceFrame(call.name, LoomSymbolKind.component, call.site));
                }
            }
        });
        return new LoomRuntimeFault(fault.rawValue, frames);
    }

    static describe(value) {
        let text;
        switch (value.k) {
            case K.null: text = 'null'; break;
            case K.string: text = '"' + value.v + '"'; break;
            default: text = value.text;
        }
        if (!(characterCount(text) > 60)) return text;
        return prefix(text, 57) + '…';
    }

    static owners(document) {
        const owners = new Map();
        document.nodes.forEach((node, n) => {
            for (const prop of node.props) {
                const v = prop.value;
                if (v && (v.$ === 'expr' || v.$ === 'binding')) {
                    const e = v._0;
                    if (!owners.has(e)) owners.set(e, { node: n, key: prop.key });
                }
            }
        });
        return owners;
    }

    static ownerText(owner, document) {
        const kind = owner.node < document.nodes.length ? caseName(document.nodes[owner.node].kind) : 'node';
        let text = `${kind}.${caseName(owner.key)}`;
        const component = document.symbols?.componentChain(owner.node)[0];
        if (component) text += ` in ${component.name}`;
        return text;
    }

    static expressionSymbol(e, document, owners) {
        const owner = owners.get(e);
        if (owner === undefined) return new LoomSymbol(`expression #${e}`, LoomSymbolKind.expression, null);
        const site = document.symbols?.nodeSites.get(owner.node) ?? document.symbols?.componentChain(owner.node)[0]?.site ?? null;
        return new LoomSymbol(LoomProfiler.ownerText(owner, document), LoomSymbolKind.expression, site);
    }
}
