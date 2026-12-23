import { utf8Count } from '../core/swift.js';
import { LoomPreludeBundle, LoomPreludeNames } from '../core/PreludeBundle.js';
import { CompileError, Lexer } from './Syntax.js';
import { Parser } from './Parser.js';
import { LoomCompiler } from './Codegen.js';

const FAMILY_STRIDE = 4294967296;

export class LoomPreludeComposition {
    constructor(text) {
        if (text === undefined) return;
        this.bundle = LoomPreludeBundle.init$_(text);
        this.plain = this.bundle === null ? text : '';
        this.owners = this.bundle?.owners() ?? new Map();
    }

    clone() {
        const copy = new LoomPreludeComposition();
        copy.plain = this.plain;
        copy.bundle = this.bundle === null ? null : this.bundle.clone();
        copy.owners = this.owners;
        return copy;
    }

    get text() { return this.bundle?.text ?? this.plain; }

    get isBundle() { return this.bundle !== null; }

    appending(definition, name) {
        const next = this.clone();
        if (next.bundle !== null) {
            next.bundle.append(definition, this.owners.get(name) ?? null);
        } else {
            next.plain += '\n' + definition + '\n';
        }
        return next;
    }
}

export class PreludeParts {
    constructor(components, constants, types) {
        this.components = components;
        this.constants = constants;
        this.types = types;
        this.functions = new Map();
        this.functionTypes = new Map();
        this.funcBindings = new Map();
        this.references = new Map();
    }

    clone() {
        const copy = new PreludeParts(new Map(this.components), this.constants.slice(), new Map(this.types));
        copy.functions = new Map(this.functions);
        copy.functionTypes = new Map(this.functionTypes);
        copy.funcBindings = new Map(this.funcBindings);
        copy.references = new Map(this.references);
        return copy;
    }

    static parse(source, ordinal) {
        const lexer = new Lexer(source, LoomCompiler.preludeBase + ordinal * FAMILY_STRIDE);
        const parser = new Parser(lexer.tokens());
        const file = parser.file(true);
        let action = null;
        for (const candidate of file.actionFunctions.values()) {
            if (action === null || candidate.loc.offset < action.loc.offset) action = candidate;
        }
        if (action !== null) {
            throw new CompileError(`a prelude func must be pure: ${action.name} runs actions`, action.loc.line, action.loc.column);
        }
        const parts = new PreludeParts(file.components,
            file.state.filter(s => file.constantNames.has(s[0])).map(s => ({ name: s[0], value: s[1], loc: s[2] })),
            file.types);
        parts.references = LoomPreludeNames.references(source);
        if (file.functions.length === 0) return parts;
        const functions = new Map();
        for (const f of file.functions) if (!functions.has(f.name)) functions.set(f.name, f);
        parts.functions = functions;
        parts.functionTypes = file.functionTypes;
        parts.funcBindings = file.funcBindings;
        return parts;
    }

    add(family) {
        this.components = new Map(this.components);
        for (const [name, component] of family.components) this.components.set(name, component);
        this.constants = [...this.constants, ...family.constants];
        this.types = new Map(this.types);
        for (const [name, type] of family.types) this.types.set(name, type);
        this.references = new Map(this.references);
        for (const [name, words] of family.references) this.references.set(name, words);
        if (family.functions.size === 0) return;
        this.functions = new Map(this.functions);
        for (const [name, f] of family.functions) this.functions.set(name, f);
        this.functionTypes = new Map(this.functionTypes);
        for (const [name, t] of family.functionTypes) this.functionTypes.set(name, t);
        this.funcBindings = new Map(this.funcBindings);
        for (const [name, b] of family.funcBindings) this.funcBindings.set(name, b);
    }

    functions$reachableFrom(texts) {
        if (this.functions.size === 0) return [];
        const reached = new Set();
        const queue = [];
        for (const text of texts) {
            LoomPreludeNames.forEachIdentifier(text, word => {
                if (!reached.has(word)) { reached.add(word); queue.push(word); }
            });
        }
        while (queue.length > 0) {
            const name = queue.pop();
            for (const word of this.references.get(name) ?? []) {
                if (!reached.has(word)) { reached.add(word); queue.push(word); }
            }
        }
        return [...this.functions.values()].filter(f => reached.has(f.name)).sort((a, b) => a.loc.offset - b.loc.offset);
    }
}

export class PreludeSection {
    constructor(name, ordinal, text) {
        this.name = name;
        this.ordinal = ordinal;
        this.text = text;
        this.declared = LoomPreludeNames.declared(text);
        this.parsed = null;
        this.words = null;
    }

    parts() {
        if (this.parsed === null) {
            try {
                this.parsed = { value: PreludeParts.parse(this.text, this.ordinal) };
            } catch (error) {
                this.parsed = { error };
            }
        }
        if ('error' in this.parsed) throw this.parsed.error;
        return this.parsed.value;
    }

    get identifiers() {
        this.words ??= LoomPreludeNames.identifiers(this.text);
        return this.words;
    }
}

let sharedCache = null;

export class PreludeSectionCache {
    static get shared() { return sharedCache ??= new PreludeSectionCache(); }
    static maximumBytes = 8 << 20;
    static maximumVariants = 3;

    constructor() {
        this.entries = [];
        this.bytes = 0;
    }

    section(name, ordinal, text) {
        const index = this.entries.findLastIndex(e => e.ordinal === ordinal && e.name === name && LoomCompiler.identicalSource(e.text, text));
        if (index >= 0) {
            const hit = this.entries.splice(index, 1)[0];
            this.entries.push(hit);
            return hit;
        }
        const section = new PreludeSection(name, ordinal, text);
        const variants = [];
        this.entries.forEach((e, i) => { if (e.ordinal === ordinal && e.name === name) variants.push(i); });
        if (variants.length >= PreludeSectionCache.maximumVariants) {
            this.bytes -= utf8Count(this.entries.splice(variants[0], 1)[0].text);
        }
        this.entries.push(section);
        this.bytes += utf8Count(text);
        while (this.bytes > PreludeSectionCache.maximumBytes && this.entries.length > 1) {
            this.bytes -= utf8Count(this.entries.shift().text);
        }
        return section;
    }
}

export class PreludeFamilyIndex {
    constructor(core, families) {
        this.families = families;
        const owner = new Map();
        families.forEach((family, index) => {
            for (const name of family.declared) owner.set(name, index);
        });
        this.owner = owner;
        const required = new Set();
        for (const word of core.identifiers) {
            const index = owner.get(word);
            if (index !== undefined) required.add(index);
        }
        this.required = [...required].sort((a, b) => a - b);
        this.dependencyCache = new Map();
    }

    get names() { return this.families.map(f => f.name); }

    dependencies(index) {
        const known = this.dependencyCache.get(index);
        if (known !== undefined) return known;
        const found = new Set();
        for (const word of this.families[index].identifiers) {
            const owner = this.owner.get(word);
            if (owner !== undefined && owner !== index) found.add(owner);
        }
        const sorted = [...found].sort((a, b) => a - b);
        this.dependencyCache.set(index, sorted);
        return sorted;
    }

    collect(source, indices) {
        LoomPreludeNames.forEachIdentifier(source, word => {
            const index = this.owner.get(word);
            if (index !== undefined) indices.add(index);
        });
    }

    needed(texts, appended = new Set()) {
        const needed = new Set(appended);
        for (const index of this.required) needed.add(index);
        for (const text of texts) this.collect(text, needed);
        const queue = [...needed];
        while (queue.length > 0) {
            const next = queue.pop();
            for (const dependency of this.dependencies(next)) {
                if (!needed.has(dependency)) {
                    needed.add(dependency);
                    queue.push(dependency);
                }
            }
        }
        return [...needed].sort((a, b) => a - b);
    }
}

const compilerStatics = {
    PreludeParts,

    preludeFile(offset, families) {
        const ordinal = Math.floor((offset - LoomCompiler.preludeBase) / FAMILY_STRIDE);
        if (!(ordinal > 0 && ordinal <= families.length)) return 'prelude';
        return 'prelude/' + families[ordinal - 1];
    },
};

export function install() {
    Object.assign(LoomCompiler, compilerStatics);
}
