import { Value, K } from './Value.js';
import { Instr, Operand, BinaryOp, Builtin, EachOp } from './Expr.js';
import { LoomText } from './TextBuiltins.js';
import { LazyEdit } from './LazyEdit.js';
import { LoomRuntimeLimits } from './Limits.js';
import { swiftStringContains } from './Markdown.js';
import { utf8, utf8Count } from './swift.js';

function sameCode(a, b) {
    if (a.length !== b.length) return false;
    for (let i = 0; i < a.length; i++) if (!Instr.equals(a[i], b[i])) return false;
    return true;
}

class Filter {
    constructor(kind, query, fields) {
        this.kind = kind;
        this.query = query;
        this.fields = fields;
        this.cells = [];
        this.bytes = 0;
        this.lastItems = [];
        this.generation = 0;
        this.lastUniqueQuery = '';
        this.rawByteMisses = new Uint8Array(0);
    }

    static cellLimit = 8192;
    static byteLimit = 1 << 20;
    static fieldCallSteps = 4 + 1;
    static emptyQuerySteps = 4;

    static init(code, item, program) {
        const helper = Filter.parseHelper(code, item, program);
        if (helper !== null) return new Filter({ $: 'helper' }, helper.query, helper.fields);
        const inline = Filter.parseInline(code, item);
        if (inline !== null) return new Filter({ $: 'inline', lowercased: inline.lowercased }, inline.query, inline.fields);
        return null;
    }

    static parseHelper(code, item, program) {
        if (!(code.length === 4 || code.length === 9)) return null;
        if (!(code[0].$ === 'local' && code[0]._0 === item)) return null;
        if (code[1].$ !== 'field') return null;
        const first = code[1]._0;
        const query = Operand.init$_(code[2]);
        if (query === null || !query.isLoopInvariant(item)) return null;
        if (!(code[3].$ === 'apply' && code[3]._1 === 2)) return null;
        const fn = code[3]._0;
        if (!(fn >= 0 && fn < program.length) || !sameCode(program[fn].code, LoomSearch.predicate)) return null;
        if (query.$ === 'constant') return null;
        if (code.length === 4) {
            return { query, fields: [first] };
        }
        if (!(code[4].$ === 'shortCircuit' && code[4]._0 === BinaryOp.or && code[4]._1 === 9)) return null;
        if (!(code[5].$ === 'local' && code[5]._0 === item)) return null;
        if (code[6].$ !== 'field') return null;
        const second = code[6]._0;
        if (!Instr.equals(code[7], code[2]) || !Instr.equals(code[8], code[3])) return null;
        return { query, fields: [first, second] };
    }

    static parseInline(code, item) {
        if (!(code.length === 8 || code.length === 9)) return null;
        const isEmptyString = i => i.$ === 'push' && i._0.k === K.string && i._0.v === '';
        const isEq = i => i.$ === 'binary' && i._0 === BinaryOp.eq;
        let queryInstr;
        if (isEmptyString(code[1]) && isEq(code[2])) {
            queryInstr = code[0];
        } else if (isEmptyString(code[0]) && isEq(code[2])) {
            queryInstr = code[1];
        } else {
            return null;
        }
        const query = Operand.init$_(queryInstr);
        if (query === null || !query.isLoopInvariant(item)) return null;
        if (query.$ === 'constant') return null;
        if (!(code[3].$ === 'shortCircuit' && code[3]._0 === BinaryOp.or && code[3]._1 === code.length)) return null;
        if (!(code[4].$ === 'local' && code[4]._0 === item) || code[5].$ !== 'field') return null;
        const field = code[5]._0;
        const isContains = i => i.$ === 'call' && i._0 === Builtin.contains && i._1 === 2;
        if (code.length === 8) {
            if (!Instr.equals(code[6], queryInstr) || !isContains(code[7])) return null;
            return { query, fields: [field], lowercased: false };
        }
        if (!(code[6].$ === 'call' && code[6]._0 === Builtin.lower && code[6]._1 === 1)
            || !Instr.equals(code[7], queryInstr) || !isContains(code[8])) return null;
        return { query, fields: [field], lowercased: true };
    }

    prepareQuery(query, count, sameSource) {
        const unique = LoomText.hasOneSpelling(utf8(query));
        if (!unique || !sameSource || !query.startsWith(this.lastUniqueQuery)) {
            this.rawByteMisses = new Uint8Array(Math.floor((count + 63) / 64) * 64);
        }
        this.lastUniqueQuery = unique ? query : '';
        return unique;
    }

    containsAndRecordRawMiss(text, query, unique, index) {
        if (!unique) return LoomText.contains(text, query);
        if (this.rawByteMisses[index] !== 0) return false;
        const bytes = utf8(text);
        const needle = utf8(query);
        const at = LoomText.find(bytes, needle);
        if (at === null) {
            this.rawByteMisses[index] = 1;
            return false;
        }
        if (LoomText.isBoundary$_$before(bytes, at) && LoomText.isBoundary$_$after(bytes, at + needle.length)) return true;
        return swiftStringContains(text, query);
    }

    cellValue(text, index, lowercased) {
        const old = this.cells[index];
        if (old != null && LoomText.identical(old.source, text)) {
            old.generation = this.generation;
            return { text: old.lower, cost: old.cost };
        }
        let folded, cost;
        if (lowercased) {
            const lower = LoomText.lower(Value.string(text));
            if (lower.k !== K.string) return null;
            folded = lower.v;
            cost = (utf8Count(text) >> 5) + (utf8Count(folded) >> 5);
        } else {
            folded = text;
            cost = utf8Count(text) >> 5;
        }
        if (old != null) this.bytes -= utf8Count(old.source) + utf8Count(old.lower);
        const size = utf8Count(text) + utf8Count(folded);
        if (this.bytes + size <= Filter.byteLimit) {
            this.cells[index] = { source: text, lower: folded, cost, generation: this.generation };
            this.bytes += size;
        } else {
            this.cells[index] = null;
        }
        return { text: folded, cost };
    }

    run(items, query, steps) {
        if (!(items.length <= Math.trunc(Filter.cellLimit / this.fields.length))) return null;
        switch (this.kind.$) {
            case 'helper': return this.runHelper(items, query, steps);
            case 'inline': return this.runInline(items, query, this.kind.lowercased, steps);
        }
        return null;
    }

    resetCells(items, count) {
        const sameSource = this.cells.length === count && this.generation !== 0 && LazyEdit.sameListStorage(items, this.lastItems);
        if (!sameSource) {
            if (this.cells.length !== count) {
                this.cells = new Array(count).fill(null);
                this.bytes = 0;
            }
            this.generation += 1;
            if (this.generation === 0) this.generation = 1;
            this.lastItems = items;
        }
        return sameSource;
    }

    runHelper(items, query, steps) {
        const fields = this.fields;
        const rowSteps = 1 + (fields.length - 1);
        if (query.length === 0) {
            for (const item of items) {
                if (item.k !== K.record) return null;
            }
            steps.value += items.length * (rowSteps + Filter.fieldCallSteps + Filter.emptyQuerySteps);
            return Value.list(items);
        }
        const count = items.length * fields.length;
        const sameSource = this.resetCells(items, count);
        const unique = this.prepareQuery(query, count, sameSource);
        const queryCost = utf8Count(query) >> 5;
        const callCost = Filter.fieldCallSteps + LoomSearch.predicate.length + 2 * queryCost;
        const hits = [];
        for (let row = 0; row < items.length; row++) {
            const item = items[row];
            steps.value += rowSteps;
            const base = row * fields.length;
            for (let column = 0; column < fields.length; column++) {
                const idx = base + column;
                let folded, cost;
                const cell = this.cells[idx];
                if (sameSource && cell != null && cell.generation === this.generation) {
                    folded = cell.lower;
                    cost = cell.cost;
                } else {
                    const text = item.k === K.record ? fields[column].read(item.v) : null;
                    const resolved = text != null && text.k === K.string ? this.cellValue(text.v, idx, true) : null;
                    if (resolved === null) {
                        this.lastItems = [];
                        return null;
                    }
                    folded = resolved.text;
                    cost = resolved.cost;
                }
                steps.value += callCost + cost;
                if (!(steps.value <= LoomRuntimeLimits.appExpressionSteps)) return null;
                if (this.containsAndRecordRawMiss(folded, query, unique, idx)) {
                    hits.push(item);
                    break;
                }
            }
        }
        return Value.list(hits);
    }

    runInline(items, query, lowercased, steps) {
        if (query.length === 0) {
            steps.value += items.length * (1 + Filter.emptyQuerySteps);
            if (!(steps.value <= LoomRuntimeLimits.appExpressionSteps)) return null;
            return Value.list(items);
        }
        const count = items.length;
        const sameSource = this.resetCells(items, count);
        const unique = this.prepareQuery(query, count, sameSource);
        const queryCost = utf8Count(query) >> 5;
        const bodySteps = lowercased ? 9 : 8;
        const rowBaseSteps = 1 + bodySteps + 2 * queryCost;
        const field = this.fields[0];
        const hits = [];
        for (let row = 0; row < items.length; row++) {
            const item = items[row];
            let text, cost;
            const cell = this.cells[row];
            if (sameSource && cell != null && cell.generation === this.generation) {
                text = cell.lower;
                cost = cell.cost;
            } else {
                const raw = item.k === K.record ? field.read(item.v) : null;
                const resolved = raw != null && raw.k === K.string ? this.cellValue(raw.v, row, lowercased) : null;
                if (resolved === null) {
                    this.lastItems = [];
                    return null;
                }
                text = resolved.text;
                cost = resolved.cost;
            }
            steps.value += rowBaseSteps + cost;
            if (!(steps.value <= LoomRuntimeLimits.appExpressionSteps)) return null;
            if (this.containsAndRecordRawMiss(text, query, unique, row)) {
                hits.push(item);
            }
        }
        return Value.list(hits);
    }
}

export class LoomSearch {
    constructor() {
        this.filters = new Map();
    }

    static Filter = Filter;
    static filterLimit = 4;

    static #predicate = null;
    static get predicate() {
        return LoomSearch.#predicate ??= [
            Instr.local(1), Instr.push(Value.string('')), Instr.binary(BinaryOp.eq), Instr.shortCircuit(BinaryOp.or, 8),
            Instr.local(0), Instr.call(Builtin.lower, 1), Instr.local(1), Instr.call(Builtin.contains, 2),
        ];
    }

    eval(index, slots, locals, program, work) {
        const code = program[index].code;
        if (!(code.length === 2 && code[0].$ === 'slot' && code[1].$ === 'each' && code[1]._0 === EachOp.filter)) return null;
        const slot = code[0]._0;
        const body = code[1]._1, base = code[1]._2;
        if (!(slot >= 0 && slot < slots.length) || slots[slot].k !== K.list) return null;
        const items = slots[slot].v;
        let filter = this.filters.get(index);
        if (filter === undefined) {
            if (!(body >= 0 && body < program.length)) return null;
            const compiled = Filter.init(program[body].code, base, program);
            if (compiled === null) return null;
            if (this.filters.size >= LoomSearch.filterLimit) this.filters.clear();
            this.filters.set(index, compiled);
            filter = compiled;
        }
        const steps = { value: code.length };
        const query = filter.query.value$_$_$_(slots, locals, steps);
        if (query.k !== K.string) return null;
        const hits = filter.run(items, query.v, steps);
        if (hits === null) return null;
        work.value += steps.value;
        return hits;
    }

    clone() {
        const s = new LoomSearch();
        s.filters = new Map(this.filters);
        return s;
    }
}
