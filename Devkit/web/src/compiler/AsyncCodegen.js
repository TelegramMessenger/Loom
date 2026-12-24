import { Value } from '../core/Value.js';
import { Builtin, EachOp, BinaryOp, UnaryOp } from '../core/Expr.js';
import { Action, ActionOp, LoomAwaitBranch } from '../core/Document.js';
import { LoomFunction } from '../core/Library.js';
import { LoomTimerTarget } from '../core/ActionTimers.js';
import { ExprAST, StmtAST, Location } from './Syntax.js';
import { Codegen, Scope } from './Codegen.js';

export class CPSContext {
    constructor(nextAction = -1, catchAction = -1, catchLocal = -1, animDuration = 0, returnTarget = -1, returnLocal = -1, helperDepth = 0, inTimer = false, mutationChecked = false) {
        if (nextAction !== null && typeof nextAction === 'object') {
            const fields = nextAction;
            nextAction = fields.nextAction ?? -1;
            catchAction = fields.catchAction ?? -1;
            catchLocal = fields.catchLocal ?? -1;
            animDuration = fields.animDuration ?? 0;
            returnTarget = fields.returnTarget ?? -1;
            returnLocal = fields.returnLocal ?? -1;
            helperDepth = fields.helperDepth ?? 0;
            inTimer = fields.inTimer ?? false;
            mutationChecked = fields.mutationChecked ?? false;
        }
        this.nextAction = nextAction;
        this.catchAction = catchAction;
        this.catchLocal = catchLocal;
        this.animDuration = animDuration;
        this.returnTarget = returnTarget;
        this.returnLocal = returnLocal;
        this.helperDepth = helperDepth;
        this.inTimer = inTimer;
        this.mutationChecked = mutationChecked;
    }

    clone() {
        return new CPSContext(this.nextAction, this.catchAction, this.catchLocal, this.animDuration, this.returnTarget,
            this.returnLocal, this.helperDepth, this.inTimer, this.mutationChecked);
    }
}

export class CPSWorkItem {
    constructor(action, statements, scope, context) {
        this.action = action;
        this.statements = statements;
        this.scope = scope;
        this.context = context;
    }
}

const zeroLocation = () => new Location(0, 0);

export function containsAwait(e) {
    switch (e.$) {
        case 'awaitCall':
            return true;
        case 'literal': case 'ident': case 'binding': case 'enumCase':
            return false;
        case 'interpolation': case 'list':
            return e._0.some(containsAwait);
        case 'record':
            return e._0.some(f => containsAwait(f[1]));
        case 'unary':
            return containsAwait(e._1);
        case 'binary':
            return containsAwait(e._1) || containsAwait(e._2);
        case 'ternary':
            return containsAwait(e._0) || containsAwait(e._1) || containsAwait(e._2);
        case 'field':
            return containsAwait(e._0);
        case 'index':
            return containsAwait(e._0) || containsAwait(e._1);
        case 'call':
            return e._1.some(containsAwait);
        case 'lambda':
            return containsAwait(e._1);
    }
    return false;
}

function writesLocal(op) {
    switch (op.$) {
        case 'setLocal': return true;
        case 'animate': return op.ops.some(writesLocal);
        case 'ifElse': return op.then.some(writesLocal) || op.otherwise.some(writesLocal);
        default: return false;
    }
}

function animationMilliseconds(duration) {
    const ms = duration * 1000;
    const upper = ms < 60_000 ? ms : 60_000;
    const lower = upper >= 0 ? upper : 0;
    return Math.trunc(lower) + 0;
}

const codegenMethods = {
    needsCPS(stmts) {
        for (const s of stmts) {
            if (this.stmtNeedsCPS(s)) return true;
        }
        return false;
    },

    stmtNeedsCPS(s) {
        switch (s.$) {
            case 'awaitStmt': case 'forEach': case 'tryCatch': case 'callAction': case 'returnStmt':
                return true;
            case 'local': case 'assign': case 'append': case 'remove':
                return this.containsAwait(s._1);
            case 'compound':
                return this.containsAwait(s._2);
            case 'setIndex':
                return this.containsAwait(s._1) || this.containsAwait(s._2);
            case 'setField':
                return (s._1 != null && this.containsAwait(s._1)) || this.containsAwait(s._3);
            case 'emit': case 'host':
                return s._1.some(e => this.containsAwait(e));
            case 'animate':
                return this.needsCPS(s._1);
            case 'ifElse':
                return this.containsAwait(s._0) || this.needsCPS(s._1) || this.needsCPS(s._2);
            case 'timer':
                return this.containsAwait(s._2) || (s._1 != null && this.containsAwait(s._1)) || this.needsCPS(s._4);
            case 'toggle': case 'cancelTimer':
                return false;
        }
        return false;
    },

    containsAwait(e) { return containsAwait(e); },

    nextTemp(prefix) {
        const n = this.asyncTempCounter;
        this.asyncTempCounter += 1;
        return `$${prefix}${n}`;
    },

    lowerOperands(operands) {
        let lastAwait = -1;
        for (let i = operands.length - 1; i >= 0; i--) {
            if (this.containsAwait(operands[i])) { lastAwait = i; break; }
        }
        if (lastAwait < 0) return [[], operands];
        const steps = [];
        const values = [];
        operands.forEach((operand, index) => {
            const [prelude, value] = this.lowerExpr(operand);
            for (const step of prelude) steps.push(step);
            if (index < lastAwait) {
                if (value.$ === 'literal' || value.$ === 'enumCase' || (value.$ === 'ident' && value._0.startsWith('$'))) {
                    values.push(value);
                } else {
                    const loc = zeroLocation();
                    const temporary = this.nextTemp('operand');
                    this.loweredExpressions.set(temporary, operand);
                    steps.push(StmtAST.local(temporary, value, false, loc, null));
                    values.push(ExprAST.ident(temporary, loc));
                }
            } else {
                values.push(value);
            }
        });
        return [steps, values];
    },

    lowerAwaitArguments(args, timeout) {
        if (timeout == null) {
            const [steps, values] = this.lowerOperands(args);
            return [steps, values, null];
        }
        const [steps, values] = this.lowerOperands(args.concat([timeout]));
        return [steps, values.slice(0, -1), values.length > 0 ? values[values.length - 1] : null];
    },

    lowerExpr(e) {
        if (!this.containsAwait(e)) return [[], e];
        switch (e.$) {
            case 'awaitCall': {
                const [steps, loweredArgs, loweredTimeout] = this.lowerAwaitArguments(e.args, e.timeout);
                const pre = steps.slice();
                const tmp = this.nextTemp('aw');
                pre.push(StmtAST.local(tmp, ExprAST.awaitCall(e.name, loweredArgs, loweredTimeout, e.loc), false, e.loc, null));
                return [pre, ExprAST.ident(tmp, e.loc)];
            }
            case 'binary': {
                const op = e._0, a = e._1, b = e._2;
                if ((op === BinaryOp.and || op === BinaryOp.or || op === BinaryOp.coalesce) && this.containsAwait(b)) {
                    const [preA, aPure] = this.lowerExpr(a);
                    const loc = zeroLocation();
                    const tmp = this.nextTemp('sc');
                    this.loweredExpressions.set(tmp, e);
                    const pre = preA.slice();
                    pre.push(StmtAST.local(tmp, aPure, true, loc, null));
                    let cond;
                    switch (op) {
                        case BinaryOp.and: cond = ExprAST.ident(tmp, loc); break;
                        case BinaryOp.or: cond = ExprAST.unary(UnaryOp.not, ExprAST.ident(tmp, loc)); break;
                        case BinaryOp.coalesce: cond = ExprAST.binary(BinaryOp.eq, ExprAST.ident(tmp, loc), ExprAST.literal(Value.null)); break;
                        default: cond = ExprAST.literal(Value.false);
                    }
                    pre.push(StmtAST.ifElse(cond, [StmtAST.assign(tmp, b, loc)], []));
                    return [pre, ExprAST.ident(tmp, loc)];
                }
                const [steps, values] = this.lowerOperands([a, b]);
                return [steps, ExprAST.binary(op, values[0], values[1])];
            }
            case 'ternary': {
                const c = e._0, a = e._1, b = e._2;
                if (this.containsAwait(a) || this.containsAwait(b)) {
                    const [preC, cPure] = this.lowerExpr(c);
                    const loc = zeroLocation();
                    const tmp = this.nextTemp('sc');
                    const pre = preC.slice();
                    pre.push(StmtAST.local(tmp, ExprAST.literal(Value.null), true, loc, null));
                    pre.push(StmtAST.ifElse(cPure, [StmtAST.assign(tmp, a, loc)], [StmtAST.assign(tmp, b, loc)]));
                    return [pre, ExprAST.ident(tmp, loc)];
                }
                const [pc, lc] = this.lowerExpr(c);
                return [pc, ExprAST.ternary(lc, a, b)];
            }
            case 'lambda':
                throw this.error('await is not allowed inside a lambda', e._2);
            case 'unary': {
                const [p, lx] = this.lowerExpr(e._1);
                return [p, ExprAST.unary(e._0, lx)];
            }
            case 'field': {
                const [p, lb] = this.lowerExpr(e._0);
                return [p, ExprAST.field(lb, e._1, e._2 ?? null)];
            }
            case 'index': {
                const [steps, values] = this.lowerOperands([e._0, e._1]);
                return [steps, ExprAST.index(values[0], values[1])];
            }
            case 'interpolation': {
                const [steps, values] = this.lowerOperands(e._0);
                return [steps, ExprAST.interpolation(values)];
            }
            case 'list': {
                const [steps, values] = this.lowerOperands(e._0);
                return [steps, ExprAST.list(values)];
            }
            case 'record': {
                const fields = e._0;
                const [steps, values] = this.lowerOperands(fields.map(f => f[1]));
                const n = Math.min(fields.length, values.length);
                const zipped = [];
                for (let i = 0; i < n; i++) zipped.push([fields[i][0], values[i]]);
                return [steps, ExprAST.record(zipped)];
            }
            case 'call': {
                const [steps, values] = this.lowerOperands(e._1);
                return [steps, ExprAST.call(e._0, values, e._2)];
            }
            default:
                return [[], e];
        }
    },

    makeAction(rawOps, animDuration, exclusive = false) {
        if (animDuration > 0 && rawOps.length !== 0) {
            if (rawOps.length === 1 && rawOps[0].$ === 'jump') {
                return new Action(rawOps, exclusive);
            }
            return new Action([ActionOp.animate(animDuration, rawOps)], exclusive);
        }
        return new Action(rawOps, exclusive);
    },

    isAwaitGroup(name) {
        return (name === 'all' || name === 'race') && !this.resolvedActionFunctions.has(name);
    },

    awaitGroup(name, args, timeout, result, resume, scope, context, loc) {
        if (!(args.length >= 2 && args.length <= 8)) throw this.error(`await ${name} takes two to eight library async calls`, loc);
        const branches = args.map(branch => {
            if (!(branch.$ === 'call' && branch._0.includes('.') && !branch._1.some(x => this.containsAwait(x)))) {
                throw this.error(`expected a library async call in await ${name}`, loc);
            }
            const fn = branch._0, branchArgs = branch._1, callLocation = branch._2;
            const index = this.hostFunction(fn, branchArgs.length, LoomFunction.Kind.async, callLocation, scope.module);
            return new LoomAwaitBranch(index, branchArgs.map(x => this.exprRef(x, scope)));
        });
        const timeoutRef = timeout != null ? this.exprRef(timeout, scope) : -1;
        return ActionOp.awaitGroup(name === 'race', branches, timeoutRef, result, resume, context.catchLocal, context.catchAction);
    },

    reserveAction() {
        if (!(this.generatedActionCount < Codegen.maxGeneratedActions)) {
            throw this.error(`more than ${Codegen.maxGeneratedActions} generated actions`, null);
        }
        this.generatedActionCount += 1;
        this.actions.push(new Action([]));
        return this.actions.length - 1;
    },

    addCPSAction(ops, animDuration) {
        const action = this.reserveAction();
        this.actions[action] = this.makeAction(ops, animDuration);
        return action;
    },

    enqueueAction(statements, scope, ctx) {
        const action = this.reserveAction();
        this.pendingCPSActions.push(new CPSWorkItem(action, statements, scope, ctx));
        return action;
    },

    compileAsyncAction(stmts, scope, exclusive) {
        const entry = this.enqueueAction(stmts, scope, new CPSContext());
        while (this.pendingCPSActions.length > 0) {
            const item = this.pendingCPSActions.pop();
            const ops = this.compileCPSRaw(item.statements, item.scope, item.context);
            const action = this.makeAction(ops, item.context.animDuration, item.action === entry && exclusive);
            if (item.action === entry && !action.usesV7 && ops.some(writesLocal)) {
                const body = this.addCPSAction(ops, item.context.animDuration);
                this.actions[entry] = new Action([ActionOp.jump(body)]);
            } else {
                this.actions[item.action] = action;
            }
        }
        return entry;
    },

    compileTail(tail, scope, ctx) {
        if (tail.length === 0) return ctx.nextAction;
        return this.enqueueAction(tail, scope, ctx);
    },

    compileLowered(steps, scope, tail, ctx, mutationChecked = false) {
        const inner = ctx.clone();
        inner.mutationChecked = mutationChecked;
        inner.nextAction = this.compileTail(tail, scope, ctx);
        return this.compileCPSRaw(steps, new Scope(scope), inner);
    },

    compileLoweredLocal(name, mutable, declaredType, steps, value, scope, tail, ctx, loc) {
        if (!(scope.localCount < Codegen.maxLocals)) throw this.error(`more than ${Codegen.maxLocals} locals in scope`, loc);
        const after = new Scope(scope);
        after.bindLocal(name, mutable, !mutable);
        if (declaredType != null) after.localTypes.set(name, declaredType);
        const inner = ctx.clone();
        inner.nextAction = this.compileTail(tail, after, ctx);
        const working = new Scope(scope);
        const destination = this.nextTemp('result');
        working.bindLocal(destination, true);
        return this.compileCPSRaw(steps.concat([StmtAST.assign(destination, value, loc)]), working, inner);
    },

    compileCPSRaw(stmts, scopeIn, ctx) {
        const ops = [];
        let scope = scopeIn;
        let position = 0;
        const append = more => { for (const op of more) ops.push(op); };
        while (position < stmts.length) {
            const s = stmts[position];
            position += 1;
            const tail = stmts.slice(position);
            if (!ctx.mutationChecked) this.checkStateMutation(s, scope);
            switch (s.$) {
                case 'local': {
                    const name = s._0, e = s._1, mutable = s.mutable, loc = s._3;
                    if (e.$ === 'awaitCall') {
                        const fnName = e.name, args = e.args, timeout = e.timeout ?? null, callLoc = e.loc;
                        if (ctx.inTimer) throw this.error('await is not allowed in a timer', callLoc);
                        const declaredType = this.linkedType(s._4 ?? null, scope);
                        if (declaredType != null) this.validateType(declaredType, loc);
                        if (args.some(x => this.containsAwait(x)) || (timeout != null && this.containsAwait(timeout))) {
                            const [pre, loweredArgs, loweredTimeout] = this.lowerAwaitArguments(args, timeout);
                            const call = ExprAST.awaitCall(fnName, loweredArgs, loweredTimeout, callLoc);
                            append(this.compileLoweredLocal(name, mutable, declaredType, pre, call, scope, tail, ctx, loc));
                            return ops;
                        }
                        if (!(scope.localCount < Codegen.maxLocals)) throw this.error(`more than ${Codegen.maxLocals} locals in scope`, loc);
                        const inner = new Scope(scope);
                        const resSlot = inner.localCount;
                        inner.bindLocal(name, mutable, !mutable);
                        if (declaredType != null) inner.localTypes.set(name, declaredType);
                        if (this.isAwaitGroup(fnName)) {
                            const resume = this.compileTail(tail, inner, ctx);
                            ops.push(this.awaitGroup(fnName, args, timeout, resSlot, resume, scope, ctx, callLoc));
                            return ops;
                        }
                        if (fnName.includes('.')) {
                            const fnIdx = this.hostFunction(fnName, args.length, LoomFunction.Kind.async, callLoc, scope.module);
                            const argRefs = args.map(x => this.exprRef(x, scope));
                            const timeoutRef = timeout != null ? this.exprRef(timeout, scope) : -1;
                            const resumeIdx = this.compileTail(tail, inner, ctx);
                            ops.push(ActionOp.awaitHost(fnIdx, argRefs, timeoutRef, resSlot, resumeIdx, ctx.catchLocal, ctx.catchAction));
                            return ops;
                        }
                        if (timeout != null) throw this.error('timeout: applies to library async functions', callLoc);
                        append(this.inlineActionCall(fnName, args, resSlot, inner, tail, scope, ctx, callLoc, true));
                        return ops;
                    }
                    const declaredType = this.linkedType(s._4 ?? null, scope);
                    if (declaredType != null) {
                        this.validateType(declaredType, loc);
                        if (!this.containsAwait(e)) this.requireType(e, declaredType, scope, loc);
                    }
                    const target = this.closure$_$in(e, scope);
                    if (target != null) {
                        if (mutable) throw this.error('a closure needs an immutable let binding', loc);
                        const inner = new Scope(scope);
                        inner.params.set(name, [target.expression, target.scope]);
                        inner.lets.add(name);
                        scope = inner;
                        continue;
                    }
                    if (this.containsAwait(e)) {
                        const [pre, pe] = this.lowerExpr(e);
                        append(this.compileLoweredLocal(name, mutable, declaredType, pre, pe, scope, tail, ctx, loc));
                        return ops;
                    }
                    if (!(scope.localCount < Codegen.maxLocals)) throw this.error(`more than ${Codegen.maxLocals} locals in scope`, loc);
                    const slotIdx = scope.localCount;
                    ops.push(ActionOp.setLocal(slotIdx, this.exprRef(e, scope)));
                    const inner = new Scope(scope);
                    inner.bindLocal(name, mutable, !mutable && loc.line > 0);
                    if (declaredType != null) inner.localTypes.set(name, declaredType);
                    else if (this.checksTypes) inner.localTypes.set(name, this.inferredLocalType(this.loweredExpressions.get(name) ?? e, mutable, scope));
                    scope = inner;
                    break;
                }

                case 'awaitStmt': {
                    const fnName = s.name, args = s.args, timeout = s.timeout ?? null, loc = s.loc;
                    if (ctx.inTimer) throw this.error('await is not allowed in a timer', loc);
                    if (args.some(x => this.containsAwait(x)) || (timeout != null && this.containsAwait(timeout))) {
                        const [pre, loweredArgs, loweredTimeout] = this.lowerAwaitArguments(args, timeout);
                        const call = StmtAST.awaitStmt(fnName, loweredArgs, loweredTimeout, loc);
                        append(this.compileLowered(pre.concat([call]), scope, tail, ctx));
                        return ops;
                    }
                    if (this.isAwaitGroup(fnName)) {
                        const resume = this.compileTail(tail, scope, ctx);
                        ops.push(this.awaitGroup(fnName, args, timeout, -1, resume, scope, ctx, loc));
                        return ops;
                    }
                    if (fnName.includes('.')) {
                        const fnIdx = this.hostFunction(fnName, args.length, LoomFunction.Kind.async, loc, scope.module);
                        const argRefs = args.map(x => this.exprRef(x, scope));
                        const timeoutRef = timeout != null ? this.exprRef(timeout, scope) : -1;
                        const resumeIdx = this.compileTail(tail, scope, ctx);
                        ops.push(ActionOp.awaitHost(fnIdx, argRefs, timeoutRef, -1, resumeIdx, ctx.catchLocal, ctx.catchAction));
                        return ops;
                    }
                    if (timeout != null) throw this.error('timeout: applies to library async functions', loc);
                    append(this.inlineActionCall(fnName, args, -1, scope, tail, scope, ctx, loc, true));
                    return ops;
                }

                case 'callAction': {
                    const fnName = s.name, args = s.args, loc = s.loc;
                    if (args.some(x => this.containsAwait(x))) {
                        const [pre, loweredArgs] = this.lowerOperands(args);
                        append(this.compileLowered(pre.concat([StmtAST.callAction(fnName, loweredArgs, loc)]), scope, tail, ctx));
                        return ops;
                    }
                    append(this.inlineActionCall(fnName, args, -1, scope, tail, scope, ctx, loc, false));
                    return ops;
                }

                case 'returnStmt': {
                    const expr = s._0 ?? null, loc = s._1;
                    if (expr !== null) {
                        if (!(ctx.helperDepth > 0)) throw this.error('only functions can return a value', loc);
                        if (this.containsAwait(expr)) {
                            const [pre, pe] = this.lowerExpr(expr);
                            append(this.compileCPSRaw(pre.concat([StmtAST.returnStmt(pe, loc)]), scope, ctx));
                            return ops;
                        }
                        if (ctx.returnLocal >= 0) {
                            ops.push(ActionOp.setLocal(ctx.returnLocal, this.exprRef(expr, scope)));
                        }
                    }
                    if (ctx.returnTarget >= 0) {
                        ops.push(ActionOp.jump(ctx.returnTarget));
                    }
                    return ops;
                }

                case 'timer': {
                    const kind = s._0, key = s._1 ?? null, delay = s._2, binding = s._3, body = s._4, loc = s._5;
                    if (!(!this.containsAwait(delay) && !(key != null && this.containsAwait(key)))) throw this.error('await is not allowed in a timer', loc);
                    const slotIdx = scope.localCount;
                    const box = { value: scope };
                    const timer = this.timerOperation(kind, key, delay, binding, body, box, ctx, loc);
                    scope = box.value;
                    if (timer.$ === 'timer' && timer.target.$ === 'bind') {
                        ops.push(ActionOp.setLocal(slotIdx, this.exprRef(ExprAST.literal(Value.null), scope)));
                        ops.push(ActionOp.timer(timer.kind, timer.key, timer.delay, LoomTimerTarget.local(slotIdx), timer.ops));
                    } else {
                        ops.push(timer);
                    }
                    break;
                }

                case 'cancelTimer':
                    ops.push(ActionOp.cancelTimer(this.exprRef(ExprAST.ident(s._0, s._1), scope)));
                    break;

                case 'assign': {
                    const name = s._0, e = s._1, loc = s._2;
                    if (this.containsAwait(e)) {
                        const [pre, pe] = this.lowerExpr(e);
                        append(this.compileLowered(pre.concat([StmtAST.assign(name, pe, loc)]), scope, tail, ctx, true));
                        return ops;
                    }
                    const local = scope.lookupMutable(name);
                    if (local != null) {
                        ops.push(ActionOp.setLocal(local, this.exprRef(e, scope)));
                    } else if (scope.lookupLocal(name) != null && !this.slots.has(name)) {
                        throw this.error(`${name} is a let; declare it with var to change it`, loc);
                    } else {
                        const slot = this.slot(name, loc, scope);
                        ops.push(ActionOp.set(slot, this.exprRef(e, scope)));
                    }
                    break;
                }

                case 'compound': {
                    const name = s._0, op = s._1, e = s._2, loc = s._3;
                    if (this.containsAwait(e)) {
                        const [pre, pe] = this.lowerExpr(e);
                        append(this.compileLowered(pre.concat([StmtAST.compound(name, op, pe, loc)]), scope, tail, ctx, true));
                        return ops;
                    }
                    const local = scope.lookupMutable(name);
                    if (local != null) {
                        ops.push(ActionOp.setLocal(local, this.exprRef(ExprAST.binary(op, ExprAST.ident(name, loc), e), scope)));
                    } else if (scope.lookupLocal(name) != null && !this.slots.has(name)) {
                        throw this.error(`${name} is a let; declare it with var to change it`, loc);
                    } else {
                        const slot = this.slot(name, loc, scope);
                        ops.push(ActionOp.set(slot, this.exprRef(ExprAST.binary(op, ExprAST.ident(name, loc), e), scope)));
                    }
                    break;
                }

                case 'toggle':
                    ops.push(ActionOp.toggle(this.changedSlot(s._0, s._1, scope)));
                    break;

                case 'append': {
                    const name = s._0, e = s._1, loc = s._2;
                    if (this.containsAwait(e)) {
                        const [pre, pe] = this.lowerExpr(e);
                        append(this.compileLowered(pre.concat([StmtAST.append(name, pe, loc)]), scope, tail, ctx, true));
                        return ops;
                    }
                    const slot = this.changedSlot(name, loc, scope);
                    ops.push(ActionOp.append(slot, this.exprRef(e, scope)));
                    break;
                }

                case 'remove': {
                    const name = s._0, e = s._1, loc = s._2;
                    if (this.containsAwait(e)) {
                        const [pre, pe] = this.lowerExpr(e);
                        append(this.compileLowered(pre.concat([StmtAST.remove(name, pe, loc)]), scope, tail, ctx));
                        return ops;
                    }
                    const slot = this.changedSlot(name, loc, scope);
                    ops.push(ActionOp.remove(slot, this.exprRef(e, scope)));
                    break;
                }

                case 'setIndex': {
                    const name = s._0, i = s._1, e = s._2, loc = s._3;
                    if (this.containsAwait(i) || this.containsAwait(e)) {
                        const [pre, values] = this.lowerOperands([i, e]);
                        append(this.compileLowered(pre.concat([StmtAST.setIndex(name, values[0], values[1], loc)]), scope, tail, ctx, true));
                        return ops;
                    }
                    const slot = this.changedSlot(name, loc, scope);
                    const index = this.exprRef(i, scope);
                    ops.push(ActionOp.setIndex(slot, index, this.exprRef(e, scope)));
                    break;
                }

                case 'setField': {
                    const name = s._0, i = s._1, f = s._2, e = s._3, loc = s._4;
                    if ((i != null && this.containsAwait(i)) || this.containsAwait(e)) {
                        const [pre, values] = this.lowerOperands(i != null ? [i, e] : [e]);
                        const loweredIndex = i != null ? values[0] : null;
                        const loweredValue = values[values.length - 1];
                        append(this.compileLowered(pre.concat([StmtAST.setField(name, loweredIndex, f, loweredValue, loc)]), scope, tail, ctx, true));
                        return ops;
                    }
                    const slot = this.changedSlot(name, loc, scope);
                    const index = this.fieldIndexRef(i ?? null, scope);
                    ops.push(ActionOp.setField(slot, index, f, this.exprRef(e, scope)));
                    break;
                }

                case 'emit': {
                    const name = s._0, args = s._1;
                    if (args.some(x => this.containsAwait(x))) {
                        const [pre, out] = this.lowerOperands(args);
                        append(this.compileLowered(pre.concat([StmtAST.emit(name, out)]), scope, tail, ctx));
                        return ops;
                    }
                    ops.push(ActionOp.emit(name, args.map(x => this.exprRef(x, scope))));
                    break;
                }

                case 'host': {
                    const name = s._0, args = s._1, loc = s._2;
                    if (args.some(x => this.containsAwait(x))) {
                        const [pre, out] = this.lowerOperands(args);
                        append(this.compileLowered(pre.concat([StmtAST.host(name, out, loc)]), scope, tail, ctx));
                        return ops;
                    }
                    const index = this.hostFunction(name, args.length, LoomFunction.Kind.action, loc, scope.module);
                    ops.push(ActionOp.host(index, args.map(x => this.exprRef(x, scope))));
                    break;
                }

                case 'ifElse': {
                    const cond = s._0, thenStmts = s._1, elseStmts = s._2;
                    if (this.containsAwait(cond)) {
                        const [pre, pc] = this.lowerExpr(cond);
                        append(this.compileLowered(pre.concat([StmtAST.ifElse(pc, thenStmts, elseStmts)]), scope, tail, ctx));
                        return ops;
                    }
                    const folded = this.foldedBranch(cond, thenStmts, elseStmts, scope);
                    if (folded !== null && folded !== undefined) {
                        const branchCtx = ctx.clone();
                        const leaves = this.needsCPS(folded);
                        branchCtx.nextAction = leaves ? this.compileTail(tail, scope, ctx) : -1;
                        append(this.compileCPSRaw(folded, new Scope(scope), branchCtx));
                        if (leaves) return ops;
                    } else if (!this.needsCPS(thenStmts) && !this.needsCPS(elseStmts)) {
                        const inlineCtx = ctx.clone();
                        inlineCtx.nextAction = -1;
                        const tOps = this.compileCPSRaw(thenStmts, new Scope(scope), inlineCtx);
                        const oOps = this.compileCPSRaw(elseStmts, new Scope(scope), inlineCtx);
                        ops.push(ActionOp.ifElse(this.exprRef(cond, scope), tOps, oOps));
                    } else {
                        const joinIdx = this.compileTail(tail, scope, ctx);
                        const branchCtx = ctx.clone();
                        branchCtx.nextAction = joinIdx;
                        const tOps = this.compileCPSRaw(thenStmts, new Scope(scope), branchCtx);
                        const oOps = this.compileCPSRaw(elseStmts, new Scope(scope), branchCtx);
                        ops.push(ActionOp.ifElse(this.exprRef(cond, scope), tOps, oOps));
                        return ops;
                    }
                    break;
                }

                case 'forEach': {
                    const item = s.item, indexName = s.index ?? null, itemsExpr = s.items, body = s.body, loc = s.loc;
                    if (this.containsAwait(itemsExpr)) {
                        const [pre, pi] = this.lowerExpr(itemsExpr);
                        append(this.compileLowered(pre.concat([StmtAST.forEach(item, indexName, pi, body, loc)]), scope, tail, ctx));
                        return ops;
                    }
                    const needed = indexName === null ? 3 : 4;
                    if (!(scope.localCount + needed <= Codegen.maxLocals)) throw this.error(`more than ${Codegen.maxLocals} locals in scope`, loc);
                    const afterIdx = this.compileTail(tail, scope, ctx);
                    const loopScope = new Scope(scope);
                    const listName = this.nextTemp('list');
                    const idxName = this.nextTemp('idx');
                    const listSlot = loopScope.localCount;
                    loopScope.bindLocal(listName, false);
                    const idxSlot = loopScope.localCount;
                    loopScope.bindLocal(idxName, true);
                    const itemSlot = loopScope.localCount;
                    loopScope.bindLocal(item, false, true);
                    let idxVarSlot = -1;
                    if (indexName !== null) {
                        idxVarSlot = loopScope.localCount;
                        loopScope.bindLocal(indexName, false, true);
                    }
                    const headerIdx = this.reserveAction();
                    const incExpr = this.exprRef(ExprAST.binary(BinaryOp.add, ExprAST.ident(idxName, loc), ExprAST.literal(Value.int(1))), loopScope);
                    const stepIdx = this.addCPSAction([ActionOp.setLocal(idxSlot, incExpr), ActionOp.jump(headerIdx)], ctx.animDuration);
                    const bodyCtx = ctx.clone();
                    bodyCtx.nextAction = stepIdx;
                    const bodyOps = this.compileCPSRaw(body, new Scope(loopScope), bodyCtx);
                    const condExpr = this.exprRef(ExprAST.binary(BinaryOp.lt, ExprAST.ident(idxName, loc), ExprAST.call('count', [ExprAST.ident(listName, loc)], loc)), loopScope);
                    const enterOps = [
                        ActionOp.setLocal(itemSlot, this.exprRef(ExprAST.index(ExprAST.ident(listName, loc), ExprAST.ident(idxName, loc)), loopScope)),
                    ];
                    if (idxVarSlot >= 0) {
                        enterOps.push(ActionOp.setLocal(idxVarSlot, this.exprRef(ExprAST.ident(idxName, loc), loopScope)));
                    }
                    for (const op of bodyOps) enterOps.push(op);
                    const exitOps = afterIdx >= 0 ? [ActionOp.jump(afterIdx)] : [];
                    this.actions[headerIdx] = this.makeAction([ActionOp.ifElse(condExpr, enterOps, exitOps)], ctx.animDuration);
                    ops.push(ActionOp.setLocal(listSlot, this.exprRef(ExprAST.call('$entries', [itemsExpr], loc), scope)));
                    ops.push(ActionOp.setLocal(idxSlot, this.exprRef(ExprAST.literal(Value.int(0)), scope)));
                    ops.push(ActionOp.jump(headerIdx));
                    return ops;
                }

                case 'tryCatch': {
                    const body = s.body, errName = s.error ?? null, catchBody = s.catchBody, loc = s.loc;
                    const afterIdx = this.compileTail(tail, scope, ctx);
                    const catchScope = new Scope(scope);
                    let catchLocal = -1;
                    if (errName !== null) {
                        if (!(catchScope.localCount < Codegen.maxLocals)) throw this.error(`more than ${Codegen.maxLocals} locals in scope`, loc);
                        catchLocal = catchScope.localCount;
                        catchScope.bindLocal(errName, false, true);
                    }
                    const catchCtx = ctx.clone();
                    catchCtx.nextAction = afterIdx;
                    const catchIdx = this.enqueueAction(catchBody, catchScope, catchCtx);
                    const tryCtx = ctx.clone();
                    tryCtx.nextAction = afterIdx;
                    tryCtx.catchAction = catchIdx;
                    tryCtx.catchLocal = catchLocal;
                    append(this.compileCPSRaw(body, new Scope(scope), tryCtx));
                    return ops;
                }

                case 'animate': {
                    const duration = s._0, inner = s._1;
                    const dMs = animationMilliseconds(duration);
                    if (!this.needsCPS(inner)) {
                        const inlineCtx = ctx.clone();
                        inlineCtx.nextAction = -1;
                        const innerOps = this.compileCPSRaw(inner, new Scope(scope), inlineCtx);
                        ops.push(ActionOp.animate(dMs, innerOps));
                    } else {
                        const afterIdx = this.compileTail(tail, scope, ctx);
                        const animCtx = ctx.clone();
                        animCtx.nextAction = afterIdx;
                        animCtx.animDuration = dMs;
                        const entryIdx = this.enqueueAction(inner, new Scope(scope), animCtx);
                        ops.push(ActionOp.jump(entryIdx));
                        return ops;
                    }
                    break;
                }
            }
        }
        if (ctx.nextAction >= 0) {
            ops.push(ActionOp.jump(ctx.nextAction));
        }
        return ops;
    },

    inlineActionCall(name, args, resultSlot, afterScope, tail, callerScope, ctx, loc, awaited) {
        const af = this.resolvedActionFunctions.get(name);
        if (af === undefined) {
            if (this.userFunctions.has(name) || Builtin.named(name) !== null || EachOp.named(name) !== null) {
                throw this.error(awaited ? `${name} is not async; remove \`await\`` : `${name} returns a value; use it in an expression`, loc);
            }
            throw this.error(`unknown function ${name}`, loc);
        }
        if (af.isAsync && !awaited) {
            throw this.error(`${name} is async; call it with \`await\``, loc);
        }
        if (args.length !== af.params.length) {
            throw this.error(`${name} takes ${af.params.length} argument${af.params.length === 1 ? '' : 's'}`, loc);
        }
        if (!(ctx.helperDepth < 32)) throw this.error(`action function ${name} expands too deeply`, loc);
        const afterIdx = this.compileTail(tail, afterScope, ctx);
        const ops = [];
        const calleeScope = new Scope(null);
        calleeScope.localCount = afterScope.localCount;
        if (resultSlot >= 0) {
            ops.push(ActionOp.setLocal(resultSlot, this.exprRef(ExprAST.literal(Value.null), callerScope)));
        }
        if (!(calleeScope.localCount + af.params.length <= Codegen.maxLocals)) throw this.error(`more than ${Codegen.maxLocals} locals in scope`, loc);
        const types = this.file.functionTypes.get(name)?.parameters ?? new Map();
        calleeScope.localTypes = new Map(types);
        const n = Math.min(af.params.length, args.length);
        for (let i = 0; i < n; i++) {
            const type = types.get(af.params[i]);
            if (type !== undefined && type !== null) this.requireType(args[i], type, callerScope, loc);
            const pSlot = calleeScope.localCount;
            ops.push(ActionOp.setLocal(pSlot, this.exprRef(args[i], callerScope)));
            calleeScope.bindLocal(af.params[i], false, true);
        }
        const calleeCtx = ctx.clone();
        calleeCtx.mutationChecked = false;
        calleeCtx.nextAction = afterIdx;
        calleeCtx.returnTarget = afterIdx;
        calleeCtx.returnLocal = resultSlot;
        calleeCtx.helperDepth += 1;
        if (this.needsCPS(af.body)) {
            const body = this.enqueueAction(af.body, calleeScope, calleeCtx);
            ops.push(ActionOp.jump(body));
        } else {
            for (const op of this.compileCPSRaw(af.body, calleeScope, calleeCtx)) ops.push(op);
        }
        return ops;
    },
};

export function install() {
    Object.assign(Codegen.prototype, codegenMethods);
    Codegen.CPSContext = CPSContext;
    Codegen.CPSWorkItem = CPSWorkItem;
    Codegen.maxGeneratedActions = 4096;
}
