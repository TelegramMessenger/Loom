import { Value, K } from '../core/Value.js';
import { LoomRecord } from '../core/Record.js';
import { LoomJSON } from '../core/DataParsing.js';
import { LoomLibraries, LoomFunction } from '../core/Library.js';
import { LoomTimerKind } from '../core/ActionTimers.js';
import { now as uptimeNow } from '../core/dispatch.js';
import { compareStrings } from '../core/swift.js';
import { LoomFixtureBlock } from '../compiler/DeveloperSyntax.js';
import { Failure, Options } from './Options.js';
import { Log } from './Theme.js';
import { FS } from './host.js';
import { LoomFrameClockRegistry } from '../coreanimation/FrameClockState.js';

function fieldsOf(value) {
    if (value == null || value.k !== K.record) return null;
    return new Map(value.v);
}

export class Scenario {
    constructor(file = null, name = null) {
        this.state = new Map();
        this.update = new Map();
        this.libraries = new Map();
        this.strings = new Map();
        this.theme = null;
        this.rightToLeft = false;
        this.actions = [];
        this.width = null;
        this.height = null;
        if (file == null) {
            if (name != null) throw new Failure(`no mock file for scenario ${name}`);
            return;
        }
        if (FS.pathExtension(file) === 'loom') {
            this.read(Scenario.blocks(FS.text(file)), file, name);
            return;
        }
        const fields = fieldsOf(LoomJSON.decodeUTF8(FS.data(file), 64 << 20, 2_000_000, 48));
        if (fields === null) throw new Failure(`${file}: expected a JSON object`);
        const scenarios = fields.get('scenarios');
        fields.delete('scenarios');
        const variants = (scenarios === undefined ? null : fieldsOf(scenarios)) ?? new Map();
        this.apply(fields);
        this.read(variants, file, name);
    }

    read(variants, file, name) {
        variants = new Map(variants);
        if (variants.has('default')) {
            const value = variants.get('default');
            variants.delete('default');
            const defaults = fieldsOf(value);
            if (defaults === null) throw new Failure(`default scenario in ${FS.lastPathComponent(file)} must be an object`);
            this.apply(defaults);
        }
        if (name == null || name === 'default') return;
        const variant = variants.has(name) ? fieldsOf(variants.get(name)) : null;
        if (variant === null) {
            const available = ['default'].concat([...variants.keys()].sort(compareStrings));
            throw new Failure(`no scenario ${name} in ${FS.lastPathComponent(file)}; available: ${available.join(', ')}`);
        }
        this.apply(variant);
    }

    static blocks(source) {
        const variants = new Map();
        for (const block of LoomFixtureBlock.parse(source, 'scenario')) {
            const fields = new Map(), libraries = new Map();
            for (const step of block.steps) {
                const args = step.arguments.map(a => ({ label: a.label, value: a.expression.constant() }));
                if (args.length === 0) throw new Failure(`line ${step.line}: ${step.name} needs an argument`);
                const first = args[0];
                switch (step.name) {
                    case 'library': {
                        const name = first.value.asString;
                        if (args.length !== 2 || name == null) throw new Failure(`line ${step.line}: expected a library name and response`);
                        libraries.set(name, args[1].value);
                        break;
                    }
                    case 'state': case 'update': case 'strings': {
                        let named;
                        if (first.label == null) {
                            named = fieldsOf(first.value) ?? new Map();
                        } else {
                            named = new Map();
                            for (const part of args) if (part.label != null) named.set(part.label, part.value);
                        }
                        const merged = (fields.has(step.name) ? fieldsOf(fields.get(step.name)) : null) ?? new Map();
                        for (const [k, v] of named) merged.set(k, v);
                        fields.set(step.name, Value.record(new LoomRecord(merged)));
                        break;
                    }
                    default: fields.set(step.name, first.value);
                }
            }
            if (libraries.size > 0) fields.set('libraries', Value.record(new LoomRecord(libraries)));
            variants.set(block.name, Value.record(new LoomRecord(fields)));
        }
        return variants;
    }

    steps() {
        const Step = Options.Step;
        return this.actions.map(action => {
            const fields = fieldsOf(action);
            if (fields === null || fields.size !== 1) throw new Failure('each scenario action is one command');
            const [name, value] = fields.entries().next().value;
            switch (name) {
                case 'handle': {
                    const handler = value.asString ?? fieldsOf(value)?.get('name')?.asString ?? null;
                    if (handler === null) break;
                    return Step.handle(handler, fieldsOf(value)?.get('args')?.asList ?? []);
                }
                case 'tap': { const id = value.asString; if (id != null) return Step.tap(id); break; }
                case 'type': { const parts = value.asList; if (parts != null && parts.length === 2) return Step.fill(parts[0].text, parts[1].text); break; }
                case 'advance': { const time = value.asDouble; if (time != null) return Step.wait(time / 1000); break; }
                case 'scroll': { const distance = value.asDouble; if (distance != null) return Step.scrollFirst(distance); break; }
                default: break;
            }
            throw new Failure(`scenario action ${name} is not supported here`);
        });
    }

    clone() {
        const s = Object.create(Scenario.prototype);
        Object.assign(s, this);
        s.state = new Map(this.state);
        s.update = new Map(this.update);
        s.libraries = new Map(this.libraries);
        s.strings = new Map(this.strings);
        s.actions = this.actions.slice();
        return s;
    }

    apply(fields) {
        const merge = (old, update) => {
            const a = fieldsOf(old), b = fieldsOf(update);
            if (a === null || b === null) return update;
            for (const [k, v] of b) a.set(k, a.has(k) ? merge(a.get(k), v) : v);
            return Value.record(new LoomRecord(a));
        };
        const mergeInto = (target, source, combine) => {
            for (const [k, v] of source) target.set(k, target.has(k) ? combine(target.get(k), v) : v);
        };
        const field = name => {
            const v = fields.get(name);
            return v === undefined ? null : v;
        };
        mergeInto(this.state, fieldsOf(field('state')) ?? new Map(), merge);
        mergeInto(this.update, fieldsOf(field('update')) ?? new Map(), merge);
        mergeInto(this.libraries, fieldsOf(field('libraries')) ?? new Map(), (_, b) => b);
        mergeInto(this.strings, fieldsOf(field('strings')) ?? new Map(), (_, b) => b);
        this.actions = field('actions')?.asList ?? this.actions;
        this.theme = field('theme')?.asString ?? this.theme;
        const direction = field('direction')?.asString ?? null;
        if (direction !== null) this.rightToLeft = direction === 'rtl';
        this.width = field('width')?.asDouble ?? this.width;
        this.height = field('height')?.asDouble ?? this.height;
    }
}

export function install() {
    Object.defineProperty(Value.prototype, 'fields', {
        configurable: true,
        get() { return fieldsOf(this); },
    });
}

class Entry {
    constructor(due, order, work) {
        this.due = due;
        this.order = order;
        this.work = work;
    }
}

export class Clock {
    static longestFrame = 0.1;

    constructor() {
        this.uptime = () => uptimeNow();
        this.advanced = 0.0;
        this.advancedAt = null;
        this.origin = null;
        this.entries = [];
        this.order = 0;
        this.frames = new LoomFrameClockRegistry();
    }

    get media() { return (this.origin ?? this.uptime()) + this.advanced; }

    get now() { return this.advanced + (this.advancedAt === null ? 0 : this.uptime() - this.advancedAt); }

    get next() {
        this.entries = this.entries.filter(e => e.work !== null);
        const due = this.entries.length === 0 ? null : Math.min(...this.entries.map(e => e.due));
        const tick = this.frames.nextTick(this.advanced);
        const all = [due, tick].filter(v => v !== null);
        return all.length === 0 ? null : Math.min(...all);
    }

    schedule(delay, work) {
        this.order += 1;
        const entry = new Entry(this.now + Math.max(0, delay), this.order, work);
        this.entries.push(entry);
        return () => { entry.work = null; };
    }

    advance(time, resumingFrames = false) {
        time = Math.max(this.advanced, time);
        if (resumingFrames) this.frames.pause(time - this.advanced);
        this.advanced = time;
        this.advancedAt = this.uptime();
        if (this.origin === null) this.origin = this.uptime() - this.advanced;
        const advanced = this.advanced;
        const due = this.entries.filter(e => e.due <= advanced).sort((a, b) => (a.due < b.due ? -1 : a.due > b.due ? 1 : a.order - b.order));
        this.entries = this.entries.filter(e => !(e.due <= advanced));
        this.frames.deliver(advanced, true);
        for (const entry of due) entry.work?.();
    }

    timer(kind, seconds, fire) {
        if (kind !== LoomTimerKind.every) return this.schedule(seconds, fire);
        const interval = Math.max(0.01, seconds);
        let due = this.now + interval;
        let cancel = () => {};
        let stopped = false;
        const arm = () => {
            cancel = this.schedule(due - this.now, () => {
                const late = this.now - due, passed = Math.trunc(late / interval) + 1;
                due += passed * interval;
                arm();
                const times = late > Clock.longestFrame ? 1 : passed;
                for (let i = 0; i < times; i++) if (!stopped) fire();
            });
        };
        arm();
        return () => {
            stopped = true;
            cancel();
        };
    }
}

class Response {
    constructor(script) {
        this.value = null;
        this.failure = null;
        this.delay = 0.0;
        this.replies = [];
        this.publications = [];
        const fields = fieldsOf(script);
        if (fields === null || ![...fields.keys()].some(k => ['value', 'reply', 'replies', 'publish', 'error'].includes(k))) {
            this.value = script;
            return;
        }
        this.value = fields.get('value') ?? null;
        this.failure = fields.get('error') ?? null;
        this.delay = (fields.get('delayMs')?.asDouble ?? 0) / 1000;
        const reply = fields.has('reply') ? fieldsOf(fields.get('reply')) : null;
        this.replies = (reply === null ? [] : [reply]).concat((fields.get('replies')?.asList ?? []).map(fieldsOf).filter(f => f !== null));
        this.publications = (fields.get('publish')?.asList ?? []).map(fieldsOf).filter(f => f !== null);
    }
}

export class Mock {
    constructor(scripts, clock) {
        this.scripts = scripts;
        this.clock = clock;
        this.cursors = new Map();
    }

    respond(name, args) {
        let script = this.scripts.get(name);
        if (script === undefined) {
            Log.note(`mock call: ${name}`);
            return null;
        }
        const replies = fieldsOf(script)?.get('sequence')?.asList ?? null;
        if (replies !== null) {
            const index = this.cursors.get(name) ?? 0;
            this.cursors.set(name, index + 1);
            const reply = index < replies.length ? replies[index] : replies.length > 0 ? replies[replies.length - 1] : null;
            if (reply === null) return null;
            script = reply;
        } else {
            const table = fieldsOf(fieldsOf(script)?.get('byArgument') ?? null);
            if (table !== null) {
                const hit = table.get(args.length > 0 ? args[0].text : '');
                return hit === undefined ? null : new Response(hit);
            }
        }
        return new Response(script);
    }

    libraries(registry, document) {
        const result = new LoomLibraries().merged(registry);
        const missing = new Set(registry.unimplemented);
        for (const name of document.functions) {
            if (!(this.scripts.has(name) || missing.has(name))) continue;
            for (const fn of registry.functions(name)) {
                switch (fn.kind) {
                    case LoomFunction.Kind.pure:
                        result.implement(name, args => this.respond(name, args)?.value ?? Value.null);
                        break;
                    case LoomFunction.Kind.action:
                        result.implementAction(name, (args, call) => {
                            const response = this.respond(name, args);
                            if (response === null) return;
                            for (const reply of response.replies) {
                                const handler = reply.get('handler')?.asString ?? null;
                                if (handler === null) continue;
                                this.clock.schedule((reply.get('delayMs')?.asDouble ?? 0) / 1000, () => {
                                    call.send(handler === '$event' ? (args.length > 0 ? args[0].text : '') : handler, reply.get('args')?.asList ?? []);
                                });
                            }
                        });
                        break;
                    case LoomFunction.Kind.source:
                        result.implementSource(name, (args, _call, emit) => {
                            const response = this.respond(name, args);
                            if (response === null) return () => {};
                            if (response.value !== null) emit(response.value);
                            const cancels = [];
                            for (const publication of response.publications) {
                                const value = publication.get('value');
                                if (value === undefined) continue;
                                cancels.push(this.clock.schedule((publication.get('delayMs')?.asDouble ?? 0) / 1000, () => emit(value)));
                            }
                            return () => { cancels.forEach(c => c()); };
                        });
                        break;
                    case LoomFunction.Kind.async:
                        result.implementAsync(name, (args, call) => {
                            const response = this.respond(name, args);
                            this.clock.schedule(response?.delay ?? 0, () => {
                                const failure = response?.failure ?? null;
                                if (failure !== null) call.fail(failure);
                                else call.reply(response?.value ?? Value.null);
                            });
                        });
                        break;
                }
            }
        }
        return result;
    }
}
