import { Value } from '../core/Value.js';
import { LoomLibraries, LoomLibrary, LoomFunction, LoomAccess } from '../core/Library.js';
import { LoomEnvironmentDefaults, VM } from '../core/Expr.js';
import { characters, compareStrings, doubleText } from '../core/swift.js';
import { NodeKind } from '../core/Document.js';
import { LoomHostModules } from '../core/HostModules.js';
import { LoomPreludeBundle, LoomPreludeBundleFamily } from '../core/PreludeBundle.js';
import { Failure } from './Options.js';
import { Log } from './Theme.js';
import { Screen } from './Screen.js';
import { FS } from './host.js';

export class Prelude {
    static known = new Map();

    static cached(file) {
        if (file == null) return new Prelude(null);
        const known = Prelude.known.get(file);
        if (known !== undefined) return known;
        const made = new Prelude(file);
        Prelude.known.set(file, made);
        return made;
    }

    constructor(file) {
        if (file == null) {
            this.text = '';
            this.libraries = LoomLibraries.standard;
            this.nativeControls = new Set();
            return;
        }
        const folder = FS.deletingLastPathComponent(file);
        const core = FS.text(file);
        const sources = (name) => (FS.list(FS.join(folder, name)) ?? []).filter(f => f.endsWith('.loom'))
            .sort((a, b) => compareStrings(lastComponent(a), lastComponent(b)));
        for (const module of sources('modules')) {
            LoomHostModules.register('telegram:' + lastComponent(module).slice(0, -5), FS.text(module));
        }
        const families = sources('families').map(f => new LoomPreludeBundleFamily(lastComponent(f).slice(0, -5), FS.text(f)));
        const whole = families.length === 0 || LoomPreludeBundle.init$_(core) !== null ? core
            : new LoomPreludeBundle(core + '\n' + Prelude.forwarding(FS.join(folder, 'contracts.json')), families).text;
        this.text = Prelude.expand(whole);
        const telegram = FS.join(folder, 'TelegramLibraries.json');
        this.libraries = Prelude.registry(telegram);
        this.nativeControls = FS.exists(telegram) ? new Set([NodeKind.textField]) : new Set();
    }

    static forwarding(file) {
        if (!FS.exists(file)) return '';
        const links = FS.json(file).contracts;
        const component = (name) => links[name]?.component ?? name;
        return Object.keys(links).sort(compareStrings).map(name => {
            const link = links[name];
            if (link.base == null || link.parameters == null) return null;
            const args = link.parameters.map(parameter => {
                let end = 0;
                while (end < parameter.length && !' =:'.includes(parameter[end])) end++;
                const key = parameter.slice(0, end);
                return `${link.map?.[key] ?? key}: ${key}`;
            });
            if (link.variant != null) args.push(`variant: .${link.variant}`);
            const call = `${component(link.base)}(${args.join(', ')})` + (link.content === true ? ' { content }' : '');
            return `component ${component(name)}(${link.parameters.join(', ')}) { ${call} }\n`;
        }).filter(x => x !== null).join('');
    }

    static expand(text) {
        const marks = [];
        for (let i = 0; i + 1 < text.length; i++) if (text.charCodeAt(i) === 123 && text.charCodeAt(i + 1) === 123) marks.push(i);
        if (marks.length === 0) return text;
        const alphas = [0.6];
        for (let i = 0; i <= 32; i++) {
            const t = i / 32;
            alphas.push(0.6 * (1 - t * t * t * (t * (t * 6 - 15) + 10)));
        }
        const colors = '[' + alphas.map(a => `color(.background, opacity: ${doubleText(a)})`).join(', ') + ']';
        const stops = '[0.0, ' + Array.from({ length: 33 }, (_, i) => doubleText(0.4 + 0.6 * i / 32)).join(', ') + ']';
        const values = [['{{barFadeColors}}', colors], ['{{barFadeStops}}', stops]];
        let expanded = '', copied = 0;
        for (const mark of marks) {
            const found = values.find(([name]) => text.startsWith(name, mark));
            if (found === undefined) continue;
            expanded += text.slice(copied, mark) + found[1];
            copied = mark + found[0].length;
        }
        return expanded + text.slice(copied);
    }

    static registry(file) {
        if (!FS.exists(file)) return LoomLibraries.standard;
        const kinds = new Map([['action', LoomFunction.Kind.action], ['async', LoomFunction.Kind.async], ['pure', LoomFunction.Kind.pure], ['source', LoomFunction.Kind.source]]);
        const declared = new LoomLibraries();
        for (const library of LoomLibraries.standard.libraries.values()) declared.declare(library);
        const entries = FS.json(file);
        const bad = () => new Failure(`${file}: The data couldn’t be read because it isn’t in the correct format.`);
        if (!Array.isArray(entries)) throw bad();
        const str = v => typeof v === 'string';
        const optStrings = v => v == null || (Array.isArray(v) && v.every(str));
        for (const entry of entries) {
            if (entry === null || typeof entry !== 'object' || !str(entry.name) || !str(entry.summary) || !Array.isArray(entry.functions) || !(entry.scope == null || str(entry.scope))) throw bad();
            for (const f of entry.functions) {
                if (f === null || typeof f !== 'object' || !str(f.name) || !str(f.summary) || !str(f.kind) || !str(f.access)
                    || !optStrings(f.parameters) || !optStrings(f.parameterTypes) || !(f.optional == null || Number.isInteger(f.optional)) || !(f.returnType == null || str(f.returnType))) throw bad();
            }
        }
        for (const entry of entries) {
            if (entry.scope === 'host') continue;
            const prefix = entry.name + '.';
            const functions = entry.functions.map(f => {
                const kind = kinds.get(f.kind);
                const access = LoomAccess.allCases.find(a => a.name === f.access) ?? null;
                if (kind === undefined || access === null) throw new Failure(`bad declaration ${f.name}`);
                return new LoomFunction(f.name.startsWith(prefix) ? f.name : prefix + f.name, f.parameters ?? [], f.parameterTypes ?? [],
                    f.optional ?? 0, kind, access, f.returnType ?? null, null, null, null, f.summary);
            });
            declared.declare(new LoomLibrary(entry.name, entry.summary, null, null, functions));
        }
        const registry = LoomLibraries.standard.merged(declared);
        const screen = call => call.origin instanceof Screen ? call.origin : null;
        if (registry.function$_$kind('ui.pass', LoomFunction.Kind.action) !== null) {
            registry.implementAction('ui.pass', (_, call) => { screen(call)?.passEvent(); });
        }
        Screen.implementMenu(registry);
        Screen.implementConfirm(registry);
        if (registry.function$_$kind('ui.focus', LoomFunction.Kind.action) !== null) {
            registry.implementAction('ui.focus', (args, call) => {
                const id = args.length > 0 ? args[0].asString : null;
                if (id === null) return;
                screen(call)?.wantFocus(id, args.length > 1 && args[1].isTruthy);
            });
        }
        if (registry.function$_$kind('ui.shake', LoomFunction.Kind.action) !== null) {
            registry.implementAction('ui.shake', (args, call) => {
                const id = args.length > 0 ? args[0].asString : null;
                if (id === null) return;
                screen(call)?.wantShake(id, args.length > 1 && args[1].isTruthy);
            });
        }
        if (registry.function$_$kind('ui.unfocus', LoomFunction.Kind.action) !== null) {
            registry.implementAction('ui.unfocus', (_, call) => { screen(call)?.endEditing(); });
        }
        return registry;
    }
}

export class Environment {
    constructor(file) {
        this.strings = new Map();
        this.type = null;
        this.sizes = () => null;
        this.symbols = () => false;
        if (file == null) return;
        this.strings = Environment.parse(FS.text(file));
    }

    get loomLocale() { return LoomEnvironmentDefaults.locale; }
    get loomTimeZone() { return LoomEnvironmentDefaults.timeZone; }
    host(_index, _args) { return Value.null; }

    static parse(text) {
        const result = new Map();
        for (const line of text.split(/\r\n|\n/)) {
            if (line.length === 0) continue;
            const body = trimSpaces(line);
            if (!body.startsWith('"')) continue;
            const chars = characters(body);
            const record = chars.slice(1, Math.max(1, chars.length - 2)).join('');
            const pair = record.indexOf('" = "');
            if (!body.endsWith('";') || pair < 0) throw new Failure(`bad string line: ${line}`);
            const clean = s => {
                const list = [...s];
                let decoded = '';
                for (let i = 0; i < list.length; i++) {
                    const scalar = list[i];
                    if (scalar !== '\\' || i + 1 >= list.length) {
                        decoded += scalar;
                        continue;
                    }
                    const following = list[++i];
                    switch (following) {
                        case 'n': decoded += '\n'; break;
                        case '\\': case '"': decoded += following; break;
                        default: decoded += scalar + following;
                    }
                }
                return decoded;
            };
            result.set(clean(record.slice(0, pair)), clean(record.slice(pair + 5)));
        }
        return result;
    }

    localized(key) {
        const known = this.strings.get(key);
        if (known !== undefined) return known;
        if (key.includes('.')) Log.missing('string', key);
        return key;
    }

    formatted(key, args) {
        const count = args.length > 0 ? args[0].asInt : null;
        let template;
        if (count !== null && key.endsWith('_other')) {
            const base = key.slice(0, -'_other'.length);
            template = this.strings.get(base + (Math.abs(count) === 1 ? '_one' : '_other')) ?? this.strings.get(key) ?? this.strings.get(base + '_countable');
        } else {
            const counted = count === null ? undefined : this.strings.get(key + (count === 1 ? '_one' : '_other')) ?? this.strings.get(key + '_countable');
            template = counted ?? this.strings.get(key);
        }
        return template === undefined ? null : VM.fill(template, args.map(a => a.text));
    }

    imageSize(name) { return this.sizes(name); }

    drawsSymbol(name) { return this.symbols(name); }
}

function trimSpaces(s) { return s.replace(/^[\t\p{Zs}]+|[\t\p{Zs}]+$/gu, ''); }

function lastComponent(path) { return path.slice(path.lastIndexOf('/') + 1); }
