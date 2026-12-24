import { CompileError } from './Syntax.js';
import { Codegen, Scope } from './Codegen.js';

class ComponentSlotsBinding {
    constructor(parameters, body, loc) {
        this.parameters = parameters;
        this.body = body;
        this.loc = loc;
    }
}

export class ComponentSlots {
    static Binding = ComponentSlotsBinding;

    constructor(children, scope, loc) {
        this.scope = scope;
        this.losesContent = false;
        const bindings = new Map();
        const content = [];
        for (const child of children) {
            if (!(child.$ === 'slot' && child._2 != null)) {
                content.push(child);
                continue;
            }
            const name = child._0, args = child._1, body = child._2, l = child._3;
            const error = message => new CompileError(message, l.line, l.column);
            const parameters = [];
            for (const argument of args) {
                if (argument.$ !== 'ident') throw error('slot parameters must be names');
                const parameter = argument._0;
                if (parameters.includes(parameter)) throw error(`duplicate slot parameter ${parameter}`);
                parameters.push(parameter);
            }
            if (bindings.has(name)) throw error(`duplicate slot ${name}`);
            bindings.set(name, new ComponentSlotsBinding(parameters, body, l));
        }
        this.unused = new Set(bindings.keys());
        if (content.length !== 0) {
            if (bindings.has('content')) {
                throw new CompileError('use either trailing content or an explicit content slot', loc.line, loc.column);
            }
            bindings.set('content', new ComponentSlotsBinding([], content, loc));
            this.losesContent = content.some(view => view.$ !== 'content');
        }
        this.bindings = bindings;
    }
}

const codegenMethods = {
    expandSlot(name, args, fallback, scope, loc) {
        if (loc != null && !scope.inComponent) {
            throw this.error(`slot ${name} must be inside a component`, loc);
        }
        const slots = scope.slotsInScope;
        const binding = slots == null ? undefined : slots.bindings.get(name);
        if (binding === undefined) {
            if (fallback == null) {
                const call = scope.callInScope;
                if (call == null) throw this.error(`missing slot ${name}`, loc ?? null);
                throw Codegen.located(this.error(`missing slot ${name} for ${call.name}`, call.loc), call.module, this.modules);
            }
            return this.views(fallback, scope);
        }
        slots.unused.delete(name);
        if (name === 'content') slots.losesContent = false;
        if (binding.parameters.length !== args.length) {
            throw Codegen.located(this.error(`slot ${name} takes ${args.length} parameters`, binding.loc), slots.scope.module, this.modules);
        }
        if (!(args.length !== 0 || slots.scope.localCount !== scope.localCount)) {
            return this.views(binding.body, slots.scope);
        }
        const inner = new Scope(slots.scope);
        inner.localCount = scope.localCount;
        const n = Math.min(binding.parameters.length, args.length);
        for (let i = 0; i < n; i++) inner.params.set(binding.parameters[i], [args[i], scope]);
        return this.views(binding.body, inner);
    },
};

export function install() {
    Object.assign(Codegen.prototype, codegenMethods);
}
