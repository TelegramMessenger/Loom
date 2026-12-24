import { Value } from '../core/Value.js';
import { Instr, EachOp } from '../core/Expr.js';
import { ExprAST, PureBinding, CompileError } from './Syntax.js';
import { Codegen, Scope } from './Codegen.js';

const CodegenClosures = {
    closure$_$in(expression, scope) {
        if (expression.$ === 'lambda') return { expression, scope };
        if (expression.$ !== 'ident') return null;
        return this.closure$named$in(expression._0, scope);
    },

    closure$named$in(name, scope) {
        const param = scope.lookupParam(name);
        if (param === null || param === undefined) return null;
        const [body, caller] = param;
        return this.closure$_$in(body, caller);
    },

    emitHigherOrder(name, args, scope, code, loc) {
        const symbol = this.modules?.symbol(name, scope.module) ?? name;
        const fn = this.pureDeclaration(symbol);
        const types = this.file.functionTypes.get(symbol) ?? null;
        if (!(fn !== null && fn !== undefined && types !== null && fn.params.length === args.length)) {
            throw this.error(`wrong number of arguments for ${name}`, loc);
        }
        const generics = this.genericBindings(types, fn.params, args, scope, loc);
        const boundClosures = new Map();
        const values = [];
        const names = [];
        const declaredTypes = new Map();
        for (let k = 0; k < fn.params.length; k++) {
            const parameter = fn.params[k], argument = args[k];
            const annotation = types.parameters.get(parameter);
            if (annotation !== undefined && annotation !== null) {
                if (annotation.$ === 'named' && annotation._0 === 'fn') {
                    const closure = this.closure$_$in(argument, scope);
                    if (closure === null) throw this.error(`${parameter} expects a closure`, loc);
                    boundClosures.set(parameter, [closure.expression, closure.scope]);
                    continue;
                }
                const declared = this.substitute(annotation, types.generics, generics);
                this.requireType(argument, declared, scope, loc);
                declaredTypes.set(parameter, declared);
            }
            values.push(argument);
            names.push(parameter);
        }
        const declaration = new Scope(null, this.modules?.origins.get(symbol) ?? 0);
        const unbound = new Set([...types.generics].filter(g => !generics.has(g)));
        const lets = (this.file.funcBindings.get(symbol) ?? []).map(binding => {
            const type = binding.type == null ? null
                : (this.substitute(binding.type, unbound, new Map()).equals(binding.type) ? this.substitute(binding.type, types.generics, generics) : null);
            return new PureBinding(binding.name, type, binding.value, binding.loc);
        });
        this.emitScopedCall(values, names, declaredTypes, fn.body, lets, scope, declaration, boundClosures, code, loc);
    },

    emitScopedCall(args, parameters, declaredTypes, body, lets, caller, closureScope, bindings, code, loc) {
        if (!(this.expansionDepth < 32 && caller.localCount + EachOp.map.frame <= Codegen.maxLocals)) throw this.error('closure expands too deeply', loc);
        this.expansionDepth += 1;
        try {
            const frame = new Scope(closureScope);
            frame.localCount = caller.localCount;
            frame.bindLocal('$arguments');
            frame.localCount = caller.localCount + EachOp.map.frame;
            const bodyScope = new Scope(frame);
            bodyScope.params = new Map(bindings);
            for (let index = 0; index < parameters.length; index++) {
                const name = parameters[index];
                bodyScope.params.set(name, [ExprAST.index(ExprAST.ident('$arguments', loc), ExprAST.literal(Value.int(index))), frame]);
                const inferred = this.typeOf(args[index], caller);
                const declared = declaredTypes.get(name);
                if (declared !== undefined && declared !== null && !this.compatible(inferred, declared.unwrapped)) {
                    bodyScope.localTypes.set(name, declared);
                } else {
                    bodyScope.localTypes.set(name, inferred);
                }
            }
            for (const arg of args) this.emit(arg, caller, code);
            code.push(Instr.makeList(args.length));
            code.push(Instr.makeList(1));
            const ref = lets.length === 0 ? this.exprRef(body, bodyScope) : this.framedExprRef(lets, body, bodyScope, loc);
            this.noteLambda(ref, 'closure call', loc, caller.module);
            code.push(Instr.each(EachOp.map, ref, caller.localCount));
            code.push(Instr.push(Value.int(0)));
            code.push(Instr.index);
        } finally {
            this.expansionDepth -= 1;
        }
    },

    framedExprRef(lets, body, scope, loc) {
        const size = scope.localCount + lets.length;
        if (!(size <= 64)) throw this.error('closure expands too deeply', loc);
        const code = [Instr.frame(size)];
        try {
            this.emitPureBindings(lets, body, null, new Set(), scope, loc, code);
        } catch (error) {
            if (error instanceof CompileError) throw Codegen.located(error, scope.module, this.modules);
            throw error;
        }
        return this.internExpr(code);
    },
};

export function install() {
    Object.defineProperties(Codegen.prototype, Object.getOwnPropertyDescriptors(CodegenClosures));
}
