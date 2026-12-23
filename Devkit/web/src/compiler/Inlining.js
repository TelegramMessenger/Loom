import { K, Value } from '../core/Value.js';
import { Builtin, EachOp, BinaryOp, UnaryOp, Instr } from '../core/Expr.js';
import { Int, addExact } from '../core/swift.js';
import { ExprAST } from './Syntax.js';
import { Codegen, Scope } from './Codegen.js';

export class InlineBody {
    constructor(params, body, module) {
        this.params = params;
        this.body = body;
        this.module = module;
        this.expansionCounts = new Map();
    }
}

export class ParamUses {
    constructor(whole = 0, indexes = new Map(), fields = new Map()) {
        this.whole = whole;
        this.indexes = indexes;
        this.fields = fields;
    }

    get total() {
        let total = this.whole;
        for (const n of this.indexes.values()) total += n;
        for (const n of this.fields.values()) total += n;
        return total;
    }

    clone() { return new ParamUses(this.whole, new Map(this.indexes), new Map(this.fields)); }
}

function addNodeCounts(a, b) {
    const sum = addExact(a, b);
    return sum === null ? Int.max : sum;
}

const isIntLiteral = e => e.$ === 'literal' && e._0.k === K.int;

const codegenMethods = {
    inlineCandidate(body, module) {
        const nodes = { value: 0 };
        return this.inlineShape(body, module, nodes) && nodes.value <= Codegen.inlineNodeLimit;
    },

    inlineShape(e, module, nodes) {
        nodes.value += 1;
        if (!(nodes.value <= Codegen.inlineNodeLimit)) return false;
        switch (e.$) {
            case 'literal': case 'ident': case 'enumCase':
                return true;
            case 'list': case 'interpolation':
                return e._0.every(x => this.inlineShape(x, module, nodes));
            case 'record':
                return e._0.every(f => this.inlineShape(f[1], module, nodes));
            case 'unary':
                return this.inlineShape(e._1, module, nodes);
            case 'field':
                return this.inlineShape(e._0, module, nodes);
            case 'binary':
                return this.inlineShape(e._1, module, nodes) && this.inlineShape(e._2, module, nodes);
            case 'index':
                return this.inlineShape(e._0, module, nodes) && this.inlineShape(e._1, module, nodes);
            case 'ternary':
                return this.inlineShape(e._0, module, nodes) && this.inlineShape(e._1, module, nodes) && this.inlineShape(e._2, module, nodes);
            case 'call': {
                const name = e._0, args = e._1;
                const symbol = this.modules?.symbol(name, module) ?? name;
                const user = this.userFunctions.has(symbol) && this.file.functionTypes.get(symbol)?.isHigherOrder !== true;
                const builtin = !user && !name.includes('.') && Builtin.named(name) !== null && EachOp.named(name) === null && name !== 'cubicBezier' && name !== 'match';
                if (!(user || builtin)) return false;
                return args.every(x => this.inlineShape(x, module, nodes));
            }
            default:
                return false;
        }
    },

    paramUses(name, e, uses) {
        switch (e.$) {
            case 'ident':
                if (e._0 === name) uses.whole += 1;
                return;
            case 'literal': case 'enumCase': case 'binding': case 'lambda': case 'awaitCall':
                return;
            default: break;
        }
        if (e.$ === 'index' && e._0.$ === 'ident' && isIntLiteral(e._1) && e._0._0 === name) {
            const k = e._1._0.v;
            uses.indexes.set(k, (uses.indexes.get(k) ?? 0) + 1);
            return;
        }
        if (e.$ === 'field' && e._0.$ === 'ident' && e._0._0 === name) {
            const field = e._1;
            uses.fields.set(field, (uses.fields.get(field) ?? 0) + 1);
            return;
        }
        switch (e.$) {
            case 'list': case 'interpolation':
                for (const i of e._0) this.paramUses(name, i, uses);
                return;
            case 'record':
                for (const f of e._0) this.paramUses(name, f[1], uses);
                return;
            case 'unary':
                this.paramUses(name, e._1, uses);
                return;
            case 'field':
                this.paramUses(name, e._0, uses);
                return;
            case 'binary':
                this.paramUses(name, e._1, uses);
                this.paramUses(name, e._2, uses);
                return;
            case 'index':
                this.paramUses(name, e._0, uses);
                this.paramUses(name, e._1, uses);
                return;
            case 'ternary':
                this.paramUses(name, e._0, uses);
                this.paramUses(name, e._1, uses);
                this.paramUses(name, e._2, uses);
                return;
            case 'call':
                for (const a of e._1) this.paramUses(name, a, uses);
                return;
        }
    },

    resolved(e, scope, depth = 0, members = false) {
        if (!(depth < 16)) return [e, scope];
        switch (e.$) {
            case 'ident': {
                const param = scope.lookupParam(e._0);
                if (param == null) return [e, scope];
                return this.resolved(param[0], param[1], depth + 1, members);
            }
            case 'call': {
                const name = e._0, args = e._1;
                if (name === 'slice' && members && args.length === 3) {
                    const [b, s] = this.resolved(args[0], scope, depth + 1, true);
                    if (b.$ !== 'list') return [e, scope];
                    const items = b._0;
                    const [fromExpr] = this.resolved(args[1], scope, depth + 1, true);
                    if (!isIntLiteral(fromExpr)) return [e, scope];
                    const [toExpr] = this.resolved(args[2], scope, depth + 1, true);
                    if (!isIntLiteral(toExpr)) return [e, scope];
                    const from = fromExpr._0.v, to = toExpr._0.v;
                    const lower = Math.min(Math.max(0, from), items.length);
                    return [ExprAST.list(items.slice(lower, Math.min(Math.max(lower, to), items.length))), s];
                }
                if (this.closure$named$in(name, scope) != null || this.enumConstructor(name, args, scope) !== null) return [e, scope];
                const inlined = this.inlined(this.modules?.symbol(name, scope.module) ?? name, args, scope, depth + 1);
                if (inlined === null) return [e, scope];
                return this.resolved(inlined[0], inlined[1], depth + 1, members);
            }
            case 'field': {
                if (!members) return [e, scope];
                const [b, s] = this.resolved(e._0, scope, depth + 1, true);
                if (b.$ !== 'record') return [e, scope];
                const name = e._1;
                let v = null;
                for (let i = b._0.length - 1; i >= 0; i--) {
                    if (b._0[i][0] === name) { v = b._0[i]; break; }
                }
                if (v === null) return [e, scope];
                return this.resolved(v[1], s, depth + 1, true);
            }
            case 'index': {
                if (!members || !isIntLiteral(e._1)) return [e, scope];
                const k = e._1._0.v;
                const [b, s] = this.resolved(e._0, scope, depth + 1, true);
                if (b.$ !== 'list' || !(k >= 0) || !(k < b._0.length)) return [e, scope];
                return this.resolved(b._0[k], s, depth + 1, true);
            }
            default:
                return [e, scope];
        }
    },

    presence(a, b, scope) {
        let subject;
        if (b.$ === 'literal' && b._0.k === K.null) subject = a;
        else if (a.$ === 'literal' && a._0.k === K.null) subject = b;
        else return null;
        if (!Codegen.projects(subject)) return null;
        const [value] = this.resolved(subject, scope, 0, true);
        switch (value.$) {
            case 'literal': return value._0.k !== K.null;
            case 'list': case 'record': return true;
            case 'call': {
                const name = value._0, args = value._1;
                if ((name === 'l10n' || name === 'tr') && args.length === 1) {
                    if (args[0].$ === 'literal' && args[0]._0.k === K.string) return true;
                    return null;
                }
                return null;
            }
            default: return null;
        }
    },

    unrolledItems(e, scope) {
        const [r, s] = this.resolved(e, scope, 0, true);
        if (r.$ !== 'list' || !(r._0.length <= Codegen.unrollLimit)) return null;
        return [r._0, s];
    },

    emitUnrolledQuantifier(op, args, scope, code) {
        if (!(this.unrolling > 0) || !(op === EachOp.any || op === EachOp.all) || args.length !== 2 || args[1].$ !== 'lambda') return false;
        const parameters = args[1]._0, body = args[1]._1;
        if (parameters.length !== 1) return false;
        const unrolled = this.unrolledItems(args[0], scope);
        if (unrolled === null) return false;
        const [items, origin] = unrolled;
        const decided = op === EachOp.any;
        const pending = [];
        for (const item of items) {
            const inner = new Scope(scope);
            inner.params.set(parameters[0], [item, origin]);
            const value = this.constant$_$_(body, inner);
            if (value == null) {
                pending.push(inner);
                continue;
            }
            if (value.isTruthy === decided) {
                code.push(Instr.push(Value.bool(decided)));
                return true;
            }
        }
        if (pending.length === 0) {
            code.push(Instr.push(Value.bool(!decided)));
            return true;
        }
        const shortOp = decided ? BinaryOp.or : BinaryOp.and;
        pending.forEach((inner, position) => {
            const test = code.length;
            if (position > 0) code.push(Instr.shortCircuit(shortOp, 0));
            this.emit(body, inner, code);
            code.push(Instr.unary(UnaryOp.not));
            code.push(Instr.unary(UnaryOp.not));
            if (position > 0) Codegen.closeShortCircuit(shortOp, test, code);
        });
        return true;
    },

    unrolledView(view, scope) {
        switch (view.$) {
            case 'inlineFor':
                return this.unrolledViews(view.item, view.index, view.items, view.body, scope, view.loc);
            case 'conditional': {
                if (!(this.unrolling > 0)) return null;
                const value = this.constant$_$_(view._0, scope);
                if (value == null) return null;
                return this.views(value.isTruthy ? view._1 : (view._2 ?? []), scope);
            }
            default:
                return null;
        }
    },

    unrolledViews(item, index, items, body, scope, loc) {
        const unrolled = this.unrolledItems(items, scope);
        if (unrolled === null) {
            throw this.error(`inline for repeats a list literal when compiling: write the list in place or pass it through component parameters and record fields, with at most ${Codegen.unrollLimit} items; use for to repeat a list that is known only at run time`, loc);
        }
        const [elements, origin] = unrolled;
        const elementType = this.checksTypes ? this.typeOf(items, scope).element : null;
        const out = [];
        elements.forEach((element, position) => {
            const inner = new Scope(scope);
            inner.params.set(item, [element, origin]);
            if (elementType !== null) inner.localTypes.set(item, elementType);
            if (index != null) inner.bindConstant(index, Value.int(position));
            this.unrolling += 1;
            try {
                for (const node of this.views(body, inner)) out.push(node);
            } finally {
                this.unrolling -= 1;
            }
        });
        return out;
    },

    emitUnrolled(e, scope, code) {
        switch (e.$) {
            case 'binary': {
                const op = e._0;
                if (op !== BinaryOp.eq && op !== BinaryOp.ne) return false;
                const present = this.presence(e._1, e._2, scope);
                if (present === null) return false;
                code.push(Instr.push(Value.bool(present === (op === BinaryOp.ne))));
                return true;
            }
            case 'field': {
                const base = e._0, name = e._1, loc = e._2 ?? null;
                const record = this.recordLiteral(base, scope);
                if (record !== null) {
                    const [fields] = record;
                    if (fields.some(f => f[0] === name)) return false;
                    if (this.checksTypes && this.checkMember(base, name, scope, loc) !== null) return false;
                    code.push(Instr.push(Value.null));
                    return true;
                }
                if (!(name === 'count' || name === 'isEmpty')) return false;
                const list = this.listLiteral(base, scope);
                if (list === null) return false;
                const [items] = list;
                code.push(Instr.push(name === 'count' ? Value.int(items.length) : Value.bool(items.length === 0)));
                return true;
            }
            default:
                return false;
        }
    },

    foldedBranch(condition, then, otherwise, scope) {
        if (!(this.unrolling > 0)) return null;
        const value = this.constant$_$_(condition, scope);
        if (value == null) return null;
        return value.isTruthy ? then : otherwise;
    },

    trivial(e, scope, depth = 0) {
        if (!(depth < 16)) return false;
        switch (e.$) {
            case 'literal': case 'enumCase': case 'binding':
                return true;
            case 'ident': {
                const param = scope.lookupParam(e._0);
                if (param == null) return true;
                return this.trivial(param[0], param[1], depth + 1);
            }
            case 'field':
                return this.trivial(e._0, scope, depth + 1);
            case 'index':
                if (e._1.$ !== 'literal') return false;
                return this.trivial(e._0, scope, depth + 1);
            default:
                return false;
        }
    },

    expansionCount(symbol, depth) {
        const entry = this.inlineBodies.get(symbol);
        if (entry === undefined) return 0;
        if (depth >= 16) return 1;
        const cached = entry.expansionCounts.get(depth);
        if (cached !== undefined) return cached;
        const count = this.nodeCount(entry.body, null, depth);
        entry.expansionCounts.set(depth, count);
        return count;
    },

    nodeCount(e, scope, depth = 0) {
        if (!(depth < 16)) return 1;
        switch (e.$) {
            case 'ident': {
                if (scope != null) {
                    const param = scope.lookupParam(e._0);
                    if (param != null) return this.nodeCount(param[0], param[1], depth + 1);
                }
                return 1;
            }
            case 'literal': case 'enumCase': case 'binding': case 'lambda': case 'awaitCall':
                return 1;
            case 'list': case 'interpolation': {
                let total = 1;
                for (const item of e._0) total = addNodeCounts(total, this.nodeCount(item, scope, depth));
                return total;
            }
            case 'record': {
                let total = 1;
                for (const f of e._0) total = addNodeCounts(total, this.nodeCount(f[1], scope, depth));
                return total;
            }
            case 'unary':
                return addNodeCounts(1, this.nodeCount(e._1, scope, depth));
            case 'field':
                return addNodeCounts(1, this.nodeCount(e._0, scope, depth));
            case 'binary': {
                const operands = addNodeCounts(this.nodeCount(e._1, scope, depth), this.nodeCount(e._2, scope, depth));
                return addNodeCounts(1, operands);
            }
            case 'index': {
                const operands = addNodeCounts(this.nodeCount(e._0, scope, depth), this.nodeCount(e._1, scope, depth));
                return addNodeCounts(1, operands);
            }
            case 'ternary': {
                const branches = addNodeCounts(this.nodeCount(e._1, scope, depth), this.nodeCount(e._2, scope, depth));
                return addNodeCounts(addNodeCounts(1, this.nodeCount(e._0, scope, depth)), branches);
            }
            case 'call': {
                const name = e._0, args = e._1;
                const symbol = scope != null ? (this.modules?.symbol(name, scope.module) ?? name) : name;
                let total = addNodeCounts(1, this.expansionCount(symbol, depth + 1));
                for (const a of args) total = addNodeCounts(total, this.nodeCount(a, scope, depth));
                return total;
            }
        }
        return 1;
    },

    inlined(symbol, args, caller, depth = 0) {
        const body = this.inlinedBody(symbol, args, caller, depth);
        return body === null ? null : [body[0], body[1]];
    },

    inlinedBody(symbol, args, caller, depth = 0) {
        if (!this.inlineEnabled || !(depth < 16) || !(this.inlineDepth < Codegen.inlineDepthLimit) || this.inlining.has(symbol)) return null;
        const f = this.inlineBodies.get(symbol);
        if (f === undefined || f.params.length !== args.length) return null;
        const scope = new Scope(null, f.module);
        scope.localCount = caller.localCount;
        let folded = false;
        for (let i = 0; i < f.params.length; i++) {
            const p = f.params[i], a = args[i];
            const uses = new ParamUses();
            this.paramUses(p, f.body, uses);
            if (uses.total <= 1 || this.trivial(a, caller)) {
                scope.params.set(p, [a, caller]);
                continue;
            }
            if (uses.whole !== 0) return null;
            const [bound, s] = this.resolved(a, caller, depth + 1);
            switch (bound.$) {
                case 'list': {
                    const items = bound._0;
                    for (const [k, n] of uses.indexes) {
                        if (!(k >= 0 && k < items.length && (n <= 1 || this.trivial(items[k], s)))) return null;
                    }
                    if (uses.fields.size !== 0) return null;
                    break;
                }
                case 'record': {
                    const fields = bound._0;
                    for (const [name, n] of uses.fields) {
                        let v = null;
                        for (let j = fields.length - 1; j >= 0; j--) {
                            if (fields[j][0] === name) { v = fields[j]; break; }
                        }
                        if (!(v !== null && (n <= 1 || this.trivial(v[1], s)))) return null;
                    }
                    if (uses.indexes.size !== 0) return null;
                    break;
                }
                default:
                    return null;
            }
            scope.params.set(p, [bound, s]);
            folded = true;
        }
        return [f.body, scope, folded];
    },

    listLiteral(e, scope) {
        if (!this.inlineEnabled) return null;
        const [r, s] = this.resolved(e, scope, 0, this.unrolling > 0);
        if (r.$ === 'list') return [r._0, s];
        return null;
    },

    recordLiteral(e, scope) {
        if (!this.inlineEnabled) return null;
        const [r, s] = this.resolved(e, scope, 0, this.unrolling > 0);
        if (r.$ === 'record') return [r._0, s];
        return null;
    },

    emitInlined(symbol, args, scope, code) {
        const inlinable = this.inlinableBody(symbol, args, scope);
        if (inlinable === null) return false;
        const [body, s] = inlinable;
        this.inlining.add(symbol);
        this.inlineDepth += 1;
        try {
            this.emit(body, s, code);
        } finally {
            this.inlining.delete(symbol);
            this.inlineDepth -= 1;
        }
        return true;
    },

    inlinableBody(symbol, args, scope) {
        const inlined = this.inlinedBody(symbol, args, scope);
        if (inlined === null) return null;
        const [body, s, folded] = inlined;
        if (!folded) {
            const bodyNodes = this.nodeCount(body, s);
            if (bodyNodes === Int.max) return null;
            let callNodes = 1 + Codegen.inlineGrowthLimit;
            for (const a of args) callNodes = addNodeCounts(callNodes, this.nodeCount(a, scope));
            if (bodyNodes > callNodes) return null;
        }
        return [body, s];
    },
};

export function install() {
    Object.assign(Codegen.prototype, codegenMethods);
    Codegen.inlineNodeLimit = 48;
    Codegen.inlineDepthLimit = 6;
    Codegen.inlineGrowthLimit = 2;
    Codegen.unrollLimit = 256;
}
