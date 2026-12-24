import { ClosedRange, utf8Count, scalars, hashString } from './swift.js';

const LETTER = /^\p{L}$/u;
const MARK = /^\p{M}$/u;
const NUMBER = /^\p{N}$/u;

const Categories = Object.freeze({
    letter: 1,
    mark: 2,
    number: 4,
    contains(categories, scalar) {
        if (scalar < 128) {
            const folded = scalar | 0x20;
            return ((categories & Categories.letter) !== 0 && folded >= 97 && folded <= 122) || ((categories & Categories.number) !== 0 && scalar >= 48 && scalar <= 57);
        }
        if (scalar > 0x10ffff || (scalar >= 0xd800 && scalar <= 0xdfff)) return false;
        const s = String.fromCodePoint(scalar);
        if (LETTER.test(s)) return (categories & Categories.letter) !== 0;
        if (MARK.test(s)) return (categories & Categories.mark) !== 0;
        if (NUMBER.test(s)) return (categories & Categories.number) !== 0;
        return false;
    },
});

class Predicate {
    constructor($, fields) {
        this.$ = $;
        Object.assign(this, fields);
    }
    static scalar(value) { return new Predicate('scalar', { _0: value }); }
    static anyExceptNewline = Object.freeze(new Predicate('anyExceptNewline', {}));
    static digit(inverted) { return new Predicate('digit', { inverted }); }
    static word(inverted) { return new Predicate('word', { inverted }); }
    static space(inverted) { return new Predicate('space', { inverted }); }
    static range(lower, upper, inverted) { return new Predicate('range', { _0: lower, _1: upper, inverted }); }
    static ranges(ranges, inverted) { return new Predicate('ranges', { _0: ranges, inverted }); }
    static categories(categories, ranges, inverted) { return new Predicate('categories', { _0: categories, _1: ranges, inverted }); }

    accepts(scalar) {
        switch (this.$) {
            case 'scalar':
                return scalar === this._0;
            case 'anyExceptNewline':
                return scalar !== 10 && scalar !== 13;
            case 'digit':
                return (scalar >= 48 && scalar <= 57) !== this.inverted;
            case 'word': {
                const isWord = (scalar >= 48 && scalar <= 57) || (scalar >= 65 && scalar <= 90) || scalar === 95 || (scalar >= 97 && scalar <= 122);
                return isWord !== this.inverted;
            }
            case 'space': {
                const isSpace = scalar === 32 || (scalar >= 9 && scalar <= 13);
                return isSpace !== this.inverted;
            }
            case 'range':
                return (scalar >= this._0 && scalar <= this._1) !== this.inverted;
            case 'ranges':
                for (const range of this._0) if (range.contains(scalar)) return !this.inverted;
                return this.inverted;
            case 'categories':
                if (Categories.contains(this._0, scalar)) return !this.inverted;
                for (const range of this._1) if (range.contains(scalar)) return !this.inverted;
                return this.inverted;
        }
        return false;
    }
}

const wordPredicate = Predicate.word(false);

class Assertion {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static start = new Assertion('start', 0);
    static end = new Assertion('end', 1);
    static boundary = new Assertion('boundary', 2);
    static interior = new Assertion('interior', 3);
    static allCases = [Assertion.start, Assertion.end, Assertion.boundary, Assertion.interior];

    accepts(left, right) {
        switch (this) {
            case Assertion.start: return left === null;
            case Assertion.end: return right === null;
            default: {
                const changes = (left !== null ? wordPredicate.accepts(left) : false) !== (right !== null ? wordPredicate.accepts(right) : false);
                return changes === (this === Assertion.boundary);
            }
        }
    }
}

class PatternNode {
    constructor($, fields) {
        this.$ = $;
        Object.assign(this, fields);
    }
    static character(predicate) { return new PatternNode('character', { _0: predicate }); }
    static assertion(test) { return new PatternNode('assertion', { _0: test }); }
    static sequence(nodes) { return new PatternNode('sequence', { _0: nodes }); }
    static alternatives(nodes) { return new PatternNode('alternatives', { _0: nodes }); }
    static repeatNode(node, repetition) { return new PatternNode('repeatNode', { _0: node, _1: repetition }); }
    static group(index, node) { return new PatternNode('group', { _0: index, _1: node }); }
    static counted(node, minimum, maximum) { return new PatternNode('counted', { _0: node, minimum, maximum }); }
}

class Repetition {
    constructor(name, rawValue) { this.name = name; this.rawValue = rawValue; Object.freeze(this); }
    static optional = new Repetition('optional', 0);
    static zeroOrMore = new Repetition('zeroOrMore', 1);
    static oneOrMore = new Repetition('oneOrMore', 2);
    static allCases = [Repetition.optional, Repetition.zeroOrMore, Repetition.oneOrMore];
}

class Instruction {
    constructor($, fields) {
        this.$ = $;
        Object.assign(this, fields);
    }
    static accept = Object.freeze(new Instruction('accept', {}));
    static character(predicate, next) { return new Instruction('character', { _0: predicate, _1: next }); }
    static split(first, second) { return new Instruction('split', { _0: first, _1: second }); }
    static loop(first, second) { return new Instruction('loop', { _0: first, _1: second }); }
    static enterLoop(branch, loop) { return new Instruction('enterLoop', { _0: branch, _1: loop }); }
    static assertion(test, next) { return new Instruction('assertion', { _0: test, _1: next }); }
    static save(slot, next) { return new Instruction('save', { _0: slot, _1: next }); }
}

function thread(pc, slots = [-1, -1, -1, -1]) { return { pc, slots }; }

class SearchScratch {
    constructor(programCount, group) {
        this.current = [];
        this.next = [];
        this.stack = [];
        this.visited = new Array(programCount).fill(-1);
        this.generation = 0;
        this.groupStartSlot = group * 2;
    }
}

class Program {
    constructor(tree, expandedBytes, capturedGroups = null) {
        this.expandedBytes = expandedBytes;
        this.hasNullableRepetition = LoomRegex.hasNullableRepetition(tree);
        const program = [Instruction.accept];
        if (capturedGroups !== null) {
            program.push(Instruction.save(1, 0));
            const body = LoomRegex.compile(tree, 1, program, true);
            this.start = program.length;
            program.push(Instruction.save(0, body));
            this.slotCount = (Math.min(capturedGroups, LoomRegex.maxGroups) + 1) * 2;
        } else {
            this.start = LoomRegex.compile(tree, 0, program, false);
            this.slotCount = 0;
        }
        this.instructions = program;
        this.stepsPerPosition = program.reduce((steps, instruction) => steps + (instruction.$ === 'split' ? 2 : 1), 1);
        this.hasWordAssertions = program.some(i => i.$ === 'assertion' && (i._0 === Assertion.boundary || i._0 === Assertion.interior));
    }

    admits(inputBytes) {
        return inputBytes <= LoomRegex.inputLimit && (inputBytes + 1) * (this.expandedBytes + 1) <= LoomRegex.workLimit;
    }
}

class ProgramEvaluation {
    constructor(scalars, program, groupStartSlot, workRemaining) {
        this.scalars = scalars;
        this.program = program;
        this.groupStartSlot = groupStartSlot;
        this.workRemaining = workRemaining;
        this.memo = new Map();
        this.entering = new Set();
    }

    captureIndex(slot) {
        if (slot < 2) return slot;
        if (slot === this.groupStartSlot) return 2;
        if (slot === this.groupStartSlot + 1) return 3;
        return null;
    }

    write(slot, position, outcome) {
        const index = this.captureIndex(slot);
        if (index === null || (outcome.written & (1 << index)) !== 0) return outcome;
        const slots = outcome.slots.slice();
        slots[index] = position;
        return { slots, written: outcome.written | (1 << index) };
    }

    activeLoops(active, position) {
        const seen = new Set();
        const out = [];
        for (const a of active) {
            if (a.position !== position || seen.has(a.loop)) continue;
            seen.add(a.loop);
            out.push(a);
        }
        return out.sort((a, b) => a.loop - b.loop);
    }

    key(state) {
        const active = this.activeLoops(state.active, state.position);
        let id = `${state.pc},${state.position}`;
        for (const a of active) id += `;${a.loop}@${a.position}`;
        return { pc: state.pc, position: state.position, active, id };
    }

    evaluate(pc, position, activeInput) {
        const program = this.program, scalars = this.scalars, memo = this.memo, entering = this.entering;
        let pending = { pc, position, active: activeInput };
        const frames = [];
        let result = null;
        while (true) {
            if (pending !== null) {
                const state = pending;
                const key = this.key(state);
                if (memo.has(key.id)) {
                    pending = null;
                    result = memo.get(key.id);
                    continue;
                }
                if (entering.has(key.id) || this.workRemaining <= 0) {
                    pending = null;
                    result = null;
                    continue;
                }
                this.workRemaining -= 1;
                entering.add(key.id);
                const instruction = program[state.pc];
                switch (instruction.$) {
                    case 'accept':
                        entering.delete(key.id);
                        result = { slots: [-1, -1, -1, -1], written: 0 };
                        memo.set(key.id, result);
                        pending = null;
                        break;
                    case 'character':
                        if (state.position < scalars.length && instruction._0.accepts(scalars[state.position])) {
                            frames.push({ $: 'passthrough', key });
                            pending = { pc: instruction._1, position: state.position + 1, active: key.active };
                        } else {
                            entering.delete(key.id);
                            result = null;
                            memo.set(key.id, result);
                            pending = null;
                        }
                        break;
                    case 'split':
                        frames.push({ $: 'split', key, second: instruction._1 });
                        pending = { pc: instruction._0, position: state.position, active: key.active };
                        break;
                    case 'loop':
                        if (key.active.some(a => a.loop === state.pc)) {
                            frames.push({ $: 'passthrough', key });
                            pending = { pc: instruction._1, position: state.position, active: key.active };
                        } else {
                            const active = key.active.slice();
                            active.push({ loop: state.pc, position: state.position });
                            frames.push({ $: 'loop', key, second: instruction._1 });
                            pending = { pc: instruction._0, position: state.position, active };
                        }
                        break;
                    case 'enterLoop': {
                        const active = key.active.slice();
                        active.push({ loop: instruction._1, position: state.position });
                        frames.push({ $: 'passthrough', key });
                        pending = { pc: instruction._0, position: state.position, active };
                        break;
                    }
                    case 'assertion': {
                        const left = state.position > 0 ? scalars[state.position - 1] : null;
                        const right = state.position < scalars.length ? scalars[state.position] : null;
                        if (instruction._0.accepts(left, right)) {
                            frames.push({ $: 'passthrough', key });
                            pending = { pc: instruction._1, position: state.position, active: key.active };
                        } else {
                            entering.delete(key.id);
                            result = null;
                            memo.set(key.id, result);
                            pending = null;
                        }
                        break;
                    }
                    case 'save':
                        frames.push({ $: 'save', key, slot: instruction._0, position: state.position });
                        pending = { pc: instruction._1, position: state.position, active: key.active };
                        break;
                }
                continue;
            }

            const frame = frames.pop();
            if (frame === undefined) return result;
            const key = frame.key;
            switch (frame.$) {
                case 'passthrough':
                    entering.delete(key.id);
                    memo.set(key.id, result);
                    break;
                case 'split':
                case 'loop':
                    if (result !== null) {
                        entering.delete(key.id);
                        memo.set(key.id, result);
                    } else {
                        frames.push({ $: 'passthrough', key });
                        pending = { pc: frame.second, position: key.position, active: key.active };
                    }
                    break;
                case 'save':
                    entering.delete(key.id);
                    if (result !== null) result = this.write(frame.slot, frame.position, result);
                    memo.set(key.id, result);
                    break;
            }
        }
    }
}

class ProgramCache {
    static capacity = 64;

    constructor() {
        this.entries = [];
    }

    lookup(pattern, captures, index) {
        const entry = this.entries.length === 0 ? null : this.entries[index];
        if (entry == null || entry.captures !== captures || entry.pattern !== pattern) return null;
        return entry.value;
    }

    store(program, pattern, captures, index) {
        const entry = { pattern, captures, value: program };
        if (this.entries.length === 0) this.entries = new Array(ProgramCache.capacity).fill(null);
        this.entries[index] = entry;
    }
}

function scalarString(list, lo, hi) {
    let out = '';
    for (let i = lo; i < hi; i += 4096) out += String.fromCodePoint(...list.slice(i, Math.min(hi, i + 4096)));
    return out;
}

export class LoomRegex {
    static patternLimit = 128;
    static inputLimit = 4_096;
    static workLimit = 65_536;
    static maxGroups = 8;
    static maxMatches = 64;

    static Predicate = Predicate;
    static Categories = Categories;
    static Assertion = Assertion;
    static PatternNode = PatternNode;
    static Repetition = Repetition;
    static Instruction = Instruction;
    static Program = Program;
    static ProgramCache = ProgramCache;
    static Pattern = null;

    static matches$_$pattern$cache(input, pattern, cache = null) {
        const program = LoomRegex.program(pattern, input, false, cache);
        if (program === null) return null;
        return LoomRegex.matches$_$program(input, program);
    }

    static evaluationCost(inputBytes, pattern) {
        const patternBytes = utf8Count(pattern);
        if (!(inputBytes <= LoomRegex.inputLimit && patternBytes <= LoomRegex.patternLimit)) return 0;
        let width = patternBytes;
        if (pattern.includes('{')) {
            const parser = new Pattern(pattern);
            if (parser.expression() !== null && parser.current === null) width = parser.expandedBytes;
        }
        const work = (inputBytes + 1) * (width + 1);
        return work <= LoomRegex.workLimit ? work : 0;
    }

    static filter(pattern) {
        if (!(utf8Count(pattern) <= LoomRegex.patternLimit)) return null;
        const parser = new Pattern(pattern);
        const tree = parser.expression();
        if (tree === null || parser.current !== null) return null;
        return new Program(PatternNode.sequence([PatternNode.assertion(Assertion.start), PatternNode.repeatNode(tree, Repetition.zeroOrMore), PatternNode.assertion(Assertion.end)]), parser.expandedBytes);
    }

    static matches$_$program(input, program) {
        const start = program.start;
        const instructions = program.instructions;
        const view = scalars(input);
        let index = 0;
        const head = instructions[start];
        if (head.$ === 'character' && head._0.$ === 'scalar' && head._0._0 < 128) {
            const first = view.indexOf(head._0._0);
            if (first < 0) return false;
            index = first;
        }
        const anchored = head.$ === 'assertion' && head._0 === Assertion.start;
        const visited = new Array(instructions.length).fill(-1);
        let pending = [];
        let next = [];
        const endIndex = view.length;
        let generation = 0;
        pending.push(start);
        while (true) {
            const atEnd = index === endIndex;
            const scalarValue = atEnd ? 0 : view[index];
            while (pending.length > 0) {
                const pc = pending.pop();
                if (visited[pc] === generation) continue;
                visited[pc] = generation;
                const instruction = instructions[pc];
                switch (instruction.$) {
                    case 'accept':
                        return true;
                    case 'split':
                    case 'loop':
                        pending.push(instruction._0);
                        pending.push(instruction._1);
                        break;
                    case 'enterLoop':
                        pending.push(instruction._0);
                        break;
                    case 'assertion': {
                        const left = index === 0 ? null : view[index - 1];
                        if (instruction._0.accepts(left, atEnd ? null : scalarValue)) pending.push(instruction._1);
                        break;
                    }
                    case 'save':
                        pending.push(instruction._1);
                        break;
                    case 'character':
                        if (!atEnd && instruction._0.accepts(scalarValue)) next.push(instruction._1);
                        break;
                }
            }
            if (atEnd) break;
            if (anchored) {
                if (next.length === 0) return false;
            } else {
                next.push(start);
            }
            const swap = pending;
            pending = next;
            next = swap;
            index += 1;
            generation += 1;
        }
        return false;
    }

    static extract(input, pattern, group = 0, cache = null) {
        const list = LoomRegex.findAll(input, pattern, 1, group, true, cache);
        if (list === null) return null;
        return list.length > 0 ? list[0] : null;
    }

    static findAll(input, pattern, limit = 32, group = 0, firstMatchOnly = false, cache = null) {
        if (!(group >= 0 && group <= LoomRegex.maxGroups)) return null;
        const compiled = LoomRegex.program(pattern, input, true, cache);
        if (compiled === null) return null;
        if (!(group * 2 + 1 < compiled.slotCount)) return [];
        const list = scalars(input);
        const cap = Math.max(1, Math.min(limit, LoomRegex.maxMatches));
        const results = [];
        const work = { remaining: Math.max(LoomRegex.workLimit, (list.length + 1) * compiled.stepsPerPosition * 2 + 1) };
        let searchFrom = 0;
        const resultSlot = group === 0 ? 0 : 2;
        const scratch = new SearchScratch(compiled.instructions.length, group);
        while (searchFrom <= list.length && results.length < cap && work.remaining > 0) {
            const matched = LoomRegex.searchNext(list, searchFrom, compiled, scratch, work);
            if (matched === null) break;
            const fullStart = matched[0];
            const fullEnd = matched[1];
            const gStart = matched[resultSlot];
            const gEnd = matched[resultSlot + 1];
            if (gStart >= 0 && gEnd >= gStart && gEnd <= list.length) {
                results.push(scalarString(list, gStart, gEnd));
            } else if (group === 0 && fullStart >= 0 && fullEnd >= fullStart && fullEnd <= list.length) {
                results.push(scalarString(list, fullStart, fullEnd));
            }
            if (firstMatchOnly) break;
            if (fullEnd > fullStart) {
                searchFrom = fullEnd;
            } else {
                searchFrom = Math.max(searchFrom, fullStart) + 1;
            }
        }
        return results;
    }

    static program(pattern, input, captures, cache) {
        const inputBytes = utf8Count(input);
        const patternBytes = utf8Count(pattern);
        if (!(patternBytes <= LoomRegex.patternLimit && inputBytes <= LoomRegex.inputLimit &&
              (inputBytes + 1) * (patternBytes + 1) <= LoomRegex.workLimit)) return null;
        const index = cache != null ? ((hashString(pattern) ^ (captures ? 1 : 0)) & (ProgramCache.capacity - 1)) : null;
        if (cache != null) {
            const cached = cache.lookup(pattern, captures, index);
            if (cached !== null) return cached.admits(inputBytes) ? cached : null;
        }
        const parser = new Pattern(pattern);
        const tree = parser.expression();
        if (tree === null || parser.current !== null) return null;
        const compiled = new Program(tree, parser.expandedBytes, captures ? parser.groupCount : null);
        if (!compiled.admits(inputBytes)) return null;
        if (cache != null) cache.store(compiled, pattern, captures, index);
        return compiled;
    }

    static saveCapture(slot, position, groupStartSlot, slots) {
        let index = -1;
        if (slot < 2) index = slot;
        else if (slot === groupStartSlot) index = 2;
        else if (slot === groupStartSlot + 1) index = 3;
        if (index < 0) return slots;
        const made = slots.slice();
        made[index] = position;
        return made;
    }

    static addThread(start, position, list, program, groupStartSlot, into, stack, visited, generation, work) {
        stack.length = 0;
        stack.push(start);
        while (stack.length > 0) {
            const t = stack.pop();
            work.remaining -= 1;
            if (work.remaining <= 0) return;
            if (visited[t.pc] === generation) continue;
            visited[t.pc] = generation;
            const instruction = program[t.pc];
            switch (instruction.$) {
                case 'split':
                case 'loop':
                    stack.push(thread(instruction._1, t.slots));
                    stack.push(thread(instruction._0, t.slots));
                    break;
                case 'enterLoop':
                    stack.push(thread(instruction._0, t.slots));
                    break;
                case 'assertion': {
                    const left = position > 0 ? list[position - 1] : null;
                    const right = position < list.length ? list[position] : null;
                    if (instruction._0.accepts(left, right)) {
                        stack.push(thread(instruction._1, t.slots));
                    }
                    break;
                }
                case 'save': {
                    stack.push(thread(instruction._1, LoomRegex.saveCapture(instruction._0, position, groupStartSlot, t.slots)));
                    break;
                }
                default:
                    into.push(t);
            }
        }
    }

    static searchNext(list, origin, compiled, scratch, work) {
        if (!compiled.hasNullableRepetition) return LoomRegex.searchNextStateMachine(list, origin, compiled, scratch, work);
        const evaluation = new ProgramEvaluation(list, compiled.instructions, scratch.groupStartSlot, work.remaining);
        let position = origin;
        while (position <= list.length && evaluation.workRemaining > 0) {
            const outcome = evaluation.evaluate(compiled.start, position, []);
            if (outcome !== null) {
                work.remaining = evaluation.workRemaining;
                return outcome.slots;
            }
            position += 1;
        }
        work.remaining = evaluation.workRemaining;
        return null;
    }

    static hasNullableRepetition(node) {
        switch (node.$) {
            case 'character': case 'assertion': return false;
            case 'sequence': case 'alternatives': return node._0.some(n => LoomRegex.hasNullableRepetition(n));
            case 'repeatNode': return (node._1 !== Repetition.optional && LoomRegex.nullable(node._0)) || LoomRegex.hasNullableRepetition(node._0);
            case 'group': return LoomRegex.hasNullableRepetition(node._1);
            case 'counted': return (node.maximum === null && LoomRegex.nullable(node._0)) || LoomRegex.hasNullableRepetition(node._0);
        }
        return false;
    }

    static nullable(node) {
        switch (node.$) {
            case 'character': return false;
            case 'assertion': return true;
            case 'sequence': return node._0.every(n => LoomRegex.nullable(n));
            case 'alternatives': return node._0.some(n => LoomRegex.nullable(n));
            case 'repeatNode': return node._1 !== Repetition.oneOrMore || LoomRegex.nullable(node._0);
            case 'group': return LoomRegex.nullable(node._1);
            case 'counted': return node.maximum === 0 || node.minimum === 0 || LoomRegex.nullable(node._0);
        }
        return false;
    }

    static searchNextStateMachine(list, origin, compiled, scratch, work) {
        scratch.current.length = 0;
        const program = compiled.instructions;
        let best = null;
        const scalarCount = list.length;

        let position = origin;
        while (position <= scalarCount && work.remaining > 0) {
            const startGen = scratch.generation;
            scratch.generation += 1;
            for (const t of scratch.current) scratch.visited[t.pc] = startGen;
            if (best === null) {
                LoomRegex.addThread(thread(compiled.start), position, list, program, scratch.groupStartSlot,
                    scratch.current, scratch.stack, scratch.visited, startGen, work);
            }
            if (scratch.current.length === 0) {
                if (position === scalarCount) break;
                position = compiled.hasWordAssertions ? position + 1 : scalarCount;
                continue;
            }
            scratch.next.length = 0;
            const nextGen = scratch.generation;
            scratch.generation += 1;
            const scalarValue = position < scalarCount ? list[position] : 0;
            for (const t of scratch.current) {
                if (work.remaining <= 0) break;
                const instruction = program[t.pc];
                if (instruction.$ === 'accept') {
                    best = t.slots;
                    break;
                }
                if (instruction.$ === 'character') {
                    if (position < scalarCount && instruction._0.accepts(scalarValue)) {
                        LoomRegex.addThread(thread(instruction._1, t.slots), position + 1, list, program, scratch.groupStartSlot,
                            scratch.next, scratch.stack, scratch.visited, nextGen, work);
                    }
                }
            }
            const swap = scratch.current;
            scratch.current = scratch.next;
            scratch.next = swap;
            if (scratch.current.length === 0 && best !== null) break;
            position += 1;
        }
        return work.remaining > 0 ? best : null;
    }

    static compile(node, next, program, captures) {
        let instruction;
        switch (node.$) {
            case 'character': instruction = Instruction.character(node._0, next); break;
            case 'assertion': instruction = Instruction.assertion(node._0, next); break;
            case 'sequence': {
                let acc = next;
                const nodes = node._0;
                for (let k = nodes.length - 1; k >= 0; k--) acc = LoomRegex.compile(nodes[k], acc, program, captures);
                return acc;
            }
            case 'alternatives': {
                const nodes = node._0;
                if (nodes.length === 0) return next;
                let tail = LoomRegex.compile(nodes[nodes.length - 1], next, program, captures);
                for (let k = nodes.length - 2; k >= 0; k--) {
                    const branch = LoomRegex.compile(nodes[k], next, program, captures);
                    program.push(Instruction.split(branch, tail));
                    tail = program.length - 1;
                }
                return tail;
            }
            case 'repeatNode': {
                const body = node._0;
                const repetition = node._1;
                if (repetition === Repetition.optional) {
                    const branch = LoomRegex.compile(body, next, program, captures);
                    instruction = Instruction.split(branch, next);
                } else {
                    const loop = program.length;
                    program.push(Instruction.accept);
                    const branch = LoomRegex.compile(body, loop, program, captures);
                    program[loop] = Instruction.loop(branch, next);
                    if (repetition !== Repetition.oneOrMore) return loop;
                    if (LoomRegex.nullable(body)) {
                        program.push(Instruction.enterLoop(branch, loop));
                        return program.length - 1;
                    }
                    return branch;
                }
                break;
            }
            case 'counted': {
                const body = node._0;
                const minimum = node.minimum;
                const maximum = node.maximum;
                let tail = next;
                let required = minimum;
                if (maximum !== null) {
                    for (let k = minimum; k < maximum; k++) {
                        const branch = LoomRegex.compile(body, tail, program, captures);
                        program.push(Instruction.split(branch, next));
                        tail = program.length - 1;
                    }
                } else {
                    const loop = program.length;
                    program.push(Instruction.accept);
                    const branch = LoomRegex.compile(body, loop, program, captures);
                    program[loop] = Instruction.loop(branch, next);
                    if (minimum === 0) {
                        tail = loop;
                    } else if (LoomRegex.nullable(body)) {
                        program.push(Instruction.enterLoop(branch, loop));
                        tail = program.length - 1;
                    } else {
                        tail = branch;
                    }
                    required = Math.max(0, minimum - 1);
                }
                for (let k = 0; k < required; k++) {
                    tail = LoomRegex.compile(body, tail, program, captures);
                }
                return tail;
            }
            case 'group': {
                const index = node._0;
                const body = node._1;
                if (captures && index <= LoomRegex.maxGroups) {
                    program.push(Instruction.save(index * 2 + 1, next));
                    const endSave = program.length - 1;
                    const inner = LoomRegex.compile(body, endSave, program, captures);
                    program.push(Instruction.save(index * 2, inner));
                    return program.length - 1;
                }
                return LoomRegex.compile(body, next, program, captures);
            }
        }
        program.push(instruction);
        return program.length - 1;
    }
}

class ClassAtom {
    constructor($, fields) {
        this.$ = $;
        Object.assign(this, fields);
    }
    static single(value) { return new ClassAtom('single', { _0: value }); }
    static digit = Object.freeze(new ClassAtom('digit', {}));
    static word = Object.freeze(new ClassAtom('word', {}));
    static space = Object.freeze(new ClassAtom('space', {}));
    static category(categories) { return new ClassAtom('category', { _0: categories }); }

    append(ranges) {
        switch (this.$) {
            case 'single': ranges.push(new ClosedRange(this._0, this._0)); break;
            case 'digit': ranges.push(new ClosedRange(48, 57)); break;
            case 'word': ranges.push(new ClosedRange(48, 57), new ClosedRange(65, 90), new ClosedRange(95, 95), new ClosedRange(97, 122)); break;
            case 'space': ranges.push(new ClosedRange(9, 13), new ClosedRange(32, 32)); break;
            case 'category': break;
        }
    }
}

class Pattern {
    constructor(pattern) {
        this.scalars = [...pattern];
        this.offsets = new Array(this.scalars.length + 1);
        let bytes = 0;
        for (let i = 0; i < this.scalars.length; i++) {
            this.offsets[i] = bytes;
            bytes += utf8Count(this.scalars[i]);
        }
        this.offsets[this.scalars.length] = bytes;
        this.index = 0;
        this.groupCount = 0;
        this.expandedBytes = bytes;
    }

    get current() { return this.index < this.scalars.length ? this.scalars[this.index] : null; }

    advance() { this.index += 1; }

    distance(from, to) { return this.offsets[to] - this.offsets[from]; }

    expression(depth = 0) {
        if (!(depth <= 16)) return null;
        const alternatives = [];
        while (true) {
            const elements = [];
            let scalar;
            while ((scalar = this.current) !== null && scalar !== ')' && scalar !== '|') {
                const node = this.atom(depth);
                if (node === null) return null;
                elements.push(node);
            }
            alternatives.push(PatternNode.sequence(elements));
            if (this.current !== '|') break;
            this.advance();
        }
        return alternatives.length === 1 ? alternatives[0] : PatternNode.alternatives(alternatives);
    }

    countBound() {
        const start = this.index;
        let value = 0;
        let c;
        while ((c = this.current) !== null) {
            const digit = c.codePointAt(0);
            if (!(digit >= 48 && digit <= 57)) break;
            value = value * 10 + (digit - 48);
            if (!(value <= LoomRegex.patternLimit)) return null;
            this.advance();
        }
        return start === this.index ? null : value;
    }

    counted(node, width) {
        const brace = this.index;
        this.advance();
        const minimum = this.countBound();
        if (minimum === null) return null;
        let maximum;
        if (this.current === ',') {
            this.advance();
            if (this.current === '}') {
                maximum = null;
            } else {
                const upper = this.countBound();
                if (upper === null || !(upper >= minimum)) return null;
                maximum = upper;
            }
        } else {
            maximum = minimum;
        }
        if (this.current !== '}') return null;
        this.advance();
        const lowered = maximum !== null ? width * maximum + (maximum - minimum) : width * Math.max(1, minimum) + 1;
        const original = width + this.distance(brace, this.index);
        this.expandedBytes += Math.max(0, lowered - original);
        if (!(this.expandedBytes <= LoomRegex.patternLimit)) return null;
        return PatternNode.counted(node, minimum, maximum);
    }

    atom(depth) {
        const start = this.index;
        const before = this.expandedBytes;
        const scalar = this.current;
        if (scalar === null) return null;
        this.advance();
        let node;
        switch (scalar) {
            case '^': return PatternNode.assertion(Assertion.start);
            case '$': return PatternNode.assertion(Assertion.end);
            case '(': {
                this.groupCount += 1;
                const g = this.groupCount;
                const group = this.expression(depth + 1);
                if (group === null || this.current !== ')') return null;
                this.advance();
                node = PatternNode.group(g, group);
                break;
            }
            case '.':
                node = PatternNode.character(Predicate.anyExceptNewline);
                break;
            case '\\': {
                if (this.current === 'b' || this.current === 'B') {
                    const test = this.current === 'b' ? Assertion.boundary : Assertion.interior;
                    this.advance();
                    return PatternNode.assertion(test);
                }
                const pred = this.escapePredicate();
                if (pred === null) return null;
                node = PatternNode.character(pred);
                break;
            }
            case '[': {
                const inverted = this.current === '^';
                if (inverted) this.advance();
                const pred = this.characterClass(inverted);
                if (pred === null) return null;
                node = PatternNode.character(pred);
                break;
            }
            case ']': case '{': case '}': case '*': case '+': case '?':
                return null;
            default:
                node = PatternNode.character(Predicate.scalar(scalar.codePointAt(0)));
        }
        switch (this.current) {
            case '{': {
                const width = this.distance(start, this.index) + (this.expandedBytes - before);
                return this.counted(node, width);
            }
            case '?': this.advance(); return PatternNode.repeatNode(node, Repetition.optional);
            case '*': this.advance(); return PatternNode.repeatNode(node, Repetition.zeroOrMore);
            case '+': this.advance(); return PatternNode.repeatNode(node, Repetition.oneOrMore);
            default: return node;
        }
    }

    characterClass(inverted) {
        const ranges = [];
        let categories = 0;
        let item;
        while ((item = this.current) !== null && item !== ']') {
            const start = this.classItem();
            if (start === null) return null;
            if (this.current === '-') {
                const afterDash = this.index + 1;
                if (afterDash < this.scalars.length && this.scalars[afterDash] !== ']') {
                    this.index = afterDash;
                    if (start.$ !== 'single') return null;
                    const end = this.classItem();
                    if (end === null || end.$ !== 'single' || !(start._0 <= end._0)) return null;
                    ranges.push(new ClosedRange(start._0, end._0));
                    continue;
                }
            }
            if (start.$ === 'category') categories |= start._0;
            start.append(ranges);
        }
        if (!(this.current === ']' && (ranges.length > 0 || categories !== 0))) return null;
        this.advance();
        if (categories !== 0) return Predicate.categories(categories, ranges, inverted);
        if (ranges.length === 1) {
            const only = ranges[0];
            if (!inverted && only.lowerBound === only.upperBound) {
                return Predicate.scalar(only.lowerBound);
            }
            return Predicate.range(only.lowerBound, only.upperBound, inverted);
        }
        return Predicate.ranges(ranges, inverted);
    }

    classItem() {
        const scalar = this.current;
        if (scalar === null) return null;
        this.advance();
        return scalar === '\\' ? this.escapeAtom() : ClassAtom.single(scalar.codePointAt(0));
    }

    escapePredicate() {
        const scalar = this.current;
        if (scalar === null) return null;
        switch (scalar) {
            case 'D': this.advance(); return Predicate.digit(true);
            case 'W': this.advance(); return Predicate.word(true);
            case 'S': this.advance(); return Predicate.space(true);
            case 'P': {
                this.advance();
                const category = this.category();
                return category === null ? null : Predicate.categories(category, [], true);
            }
            default: {
                const atom = this.escapeAtom();
                if (atom === null) return null;
                switch (atom.$) {
                    case 'single': return Predicate.scalar(atom._0);
                    case 'digit': return Predicate.digit(false);
                    case 'word': return Predicate.word(false);
                    case 'space': return Predicate.space(false);
                    case 'category': return Predicate.categories(atom._0, [], false);
                }
                return null;
            }
        }
    }

    category() {
        if (this.current !== '{') return null;
        this.advance();
        let category;
        switch (this.current) {
            case 'L': category = Categories.letter; break;
            case 'M': category = Categories.mark; break;
            case 'N': category = Categories.number; break;
            default: return null;
        }
        this.advance();
        if (this.current !== '}') return null;
        this.advance();
        return category;
    }

    escapeAtom() {
        const scalar = this.current;
        if (scalar === null) return null;
        this.advance();
        switch (scalar) {
            case 'd': return ClassAtom.digit;
            case 'w': return ClassAtom.word;
            case 's': return ClassAtom.space;
            case 'n': return ClassAtom.single(10);
            case 'r': return ClassAtom.single(13);
            case 't': return ClassAtom.single(9);
            case 'p': {
                const category = this.category();
                return category === null ? null : ClassAtom.category(category);
            }
            case '\\': case '.': case '[': case ']': case '(': case ')': case '{': case '}': case '|': case '?': case '*': case '+': case '^': case '$': case '-':
                return ClassAtom.single(scalar.codePointAt(0));
            default: return null;
        }
    }
}

LoomRegex.Pattern = Pattern;
