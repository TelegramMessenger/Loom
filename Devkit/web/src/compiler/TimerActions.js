import { LoomTimerKind, LoomTimerTarget } from '../core/ActionTimers.js';
import { ActionOp } from '../core/Document.js';
import { StmtAST } from './Syntax.js';
import { Parser } from './Parser.js';
import { Codegen, Scope } from './Codegen.js';

export const TimerBinding = Object.freeze({
    discard: Object.freeze({ $: 'discard' }),
    local: (name, mutable) => ({ $: 'local', _0: name, mutable }),
    assign: name => ({ $: 'assign', _0: name }),
});

const ParserTimers = {
    get isTimerAction() {
        return this.timerKind !== null && this.isSymbol('(', 1);
    },

    get timerKind() {
        const kind = this.tok.kind;
        if (kind.$ !== 'ident') return null;
        switch (kind._0) {
            case 'after': return LoomTimerKind.after;
            case 'every': return LoomTimerKind.every;
            case 'debounce': return LoomTimerKind.debounce;
            case 'throttle': return LoomTimerKind.throttle;
            default: return null;
        }
    },

    hasTimerBody(offset = 0) {
        let depth = 0;
        const tokens = this.tokens;
        for (let i = this.p + offset + 1; i < tokens.length; i++) {
            const kind = tokens[i].kind;
            if (kind.$ === 'symbol' && kind._0 === '(') depth += 1;
            if (kind.$ === 'symbol' && kind._0 === ')') {
                depth -= 1;
                if (depth === 0) {
                    if (!(i + 1 < tokens.length)) return false;
                    const after = tokens[i + 1].kind;
                    return after.$ === 'symbol' && after._0 === '{';
                }
            }
        }
        return false;
    },

    timerAction(binding, loc) {
        const kind = this.timerKind;
        if (kind === null) throw this.error('expected timer action');
        this.next();
        this.expect('(');
        let key;
        if (kind === LoomTimerKind.debounce || kind === LoomTimerKind.throttle) {
            key = this.expr();
            this.expect(',');
        } else {
            key = null;
        }
        const delay = this.expr();
        this.expect(')');
        return StmtAST.timer(kind, key, delay, binding, this.actionBlock(), loc);
    },
};

const CodegenTimers = {
    timerOperation(kind, key, delay, binding, body, scope, context = null, loc) {
        const delayRef = this.exprRef(delay, scope.value);
        const keyRef = key === null ? null : this.exprRef(key, scope.value);
        let target;
        switch (binding.$) {
            case 'discard':
                target = LoomTimerTarget.discard;
                break;
            case 'local': {
                if (!(scope.value.localCount < Codegen.maxLocals)) throw this.error(`more than ${Codegen.maxLocals} locals in scope`, loc);
                const inner = new Scope(scope.value);
                inner.bindLocal(binding._0, binding.mutable, !binding.mutable);
                scope.value = inner;
                target = LoomTimerTarget.bind;
                break;
            }
            case 'assign': {
                const name = binding._0;
                const index = scope.value.lookupLocal(name);
                if (index !== null && index !== undefined) {
                    const mutable = scope.value.lookupMutable(name);
                    if (mutable === null || mutable === undefined) throw this.error(`${name} is a let; declare it with var to change it`, loc);
                    target = LoomTimerTarget.local(index);
                } else {
                    target = LoomTimerTarget.state(this.slot(name, loc, scope.value));
                }
                break;
            }
        }
        let ops;
        if (context !== null && context !== undefined) {
            const timed = new Codegen.CPSContext();
            timed.helperDepth = context.helperDepth;
            timed.inTimer = true;
            ops = this.needsCPS(body)
                ? [ActionOp.jump(this.enqueueAction(body, new Scope(scope.value), timed))]
                : this.compileCPSRaw(body, new Scope(scope.value), timed);
        } else {
            ops = this.actionOps(body, scope.value);
        }
        return ActionOp.timer(kind, keyRef, delayRef, target, ops);
    },
};

export function install() {
    Object.defineProperties(Parser.prototype, Object.getOwnPropertyDescriptors(ParserTimers));
    Object.defineProperties(Codegen.prototype, Object.getOwnPropertyDescriptors(CodegenTimers));
}
