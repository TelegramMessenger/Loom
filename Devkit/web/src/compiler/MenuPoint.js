import { Value } from '../core/Value.js';
import { PropKey, PropValue, Prop, NodeKind } from '../core/Document.js';
import { CompileError } from './Syntax.js';
import { Codegen, Scope } from './Codegen.js';

const MENU_POINT_NAMES = Object.freeze(['x', 'y', 'rootX', 'rootY']);
const MENU_ONLY_NAMES = Object.freeze(['segment']);

let pointlessTapKindsCache = null;

const staticMembers = {
    menuPointNames: MENU_POINT_NAMES,
    menuOnlyNames: MENU_ONLY_NAMES,

    pointNames(key) {
        return [...MENU_POINT_NAMES, ...(key === PropKey.onMenu ? MENU_ONLY_NAMES : ['modifiers'])];
    },

    checkedProps(props, kind, loc) {
        const has = key => props.some(p => p.key === key);
        const error = message => new CompileError(message, loc.line, loc.column);
        if (has(PropKey.tapPoint) && Codegen.pointlessTapKinds.has(kind)) {
            throw error(`the .onTap of a ${kind.name} gets no pointer position (x, y, rootX, rootY); read the position on a view around it`);
        }
        if (has(PropKey.secretField)) {
            if (!(kind === NodeKind.textField || kind === NodeKind.codeField)) {
                throw error(`.secretField belongs on a TextField or a CodeField, not on a ${kind.name}`);
            }
            if (has(PropKey.binding)) {
                throw error(`.secretField keeps the text out of state: leave out text: / code: on this ${kind.name}`);
            }
        }
        if (has(PropKey.secretFormat) && !has(PropKey.secretText)) {
            throw error('format: belongs to .secretText');
        }
        if (has(PropKey.secretText)) {
            if (kind !== NodeKind.text) {
                throw error(`.secretText belongs on a Text, not on a ${kind.name}`);
            }
            for (const key of [PropKey.selectable, PropKey.markdown, PropKey.spans]) {
                if (has(key)) throw error(`.secretText draws the host's plain text: leave out .${key.name} on this Text`);
            }
        }
        if (kind !== NodeKind.scroll) {
            for (const key of [PropKey.contentInsets, PropKey.scrollerInsets]) {
                if (has(key)) throw error(`.${key.name} belongs on a vertical ScrollView, not on a ${kind.name}`);
            }
        }
        return Codegen.dedupe(props);
    },

    collectFree(names, node, bound, found) {
        if (Array.isArray(node)) collectFreeStmts(names, node, bound, found);
        else collectFreeExpr(names, node, bound, found);
    },
};

function collectFreeStmts(names, stmts, outerBound, found) {
    let bound = outerBound;
    const expr = e => collectFreeExpr(names, e, bound, found);
    const block = (b, inner = bound) => collectFreeStmts(names, b, inner, found);
    for (const s of stmts) {
        switch (s.$) {
            case 'assign': case 'append': case 'remove':
                expr(s._1);
                break;
            case 'compound':
                expr(s._2);
                break;
            case 'setField':
                if (s._1 != null) expr(s._1);
                expr(s._3);
                break;
            case 'setIndex':
                expr(s._1);
                expr(s._2);
                break;
            case 'emit': case 'host':
                for (const a of s._1) expr(a);
                break;
            case 'callAction':
                for (const a of s.args) expr(a);
                break;
            case 'awaitStmt':
                for (const a of s.args) expr(a);
                if (s.timeout != null) expr(s.timeout);
                break;
            case 'animate':
                block(s._1);
                break;
            case 'timer':
                if (s._1 != null) expr(s._1);
                expr(s._2);
                block(s._4);
                break;
            case 'ifElse':
                expr(s._0);
                block(s._1);
                block(s._2);
                break;
            case 'local':
                expr(s._1);
                bound = new Set(bound);
                bound.add(s._0);
                break;
            case 'forEach': {
                expr(s.items);
                const inner = new Set(bound);
                inner.add(s.item);
                if (s.index != null) inner.add(s.index);
                block(s.body, inner);
                break;
            }
            case 'tryCatch': {
                block(s.body);
                const inner = new Set(bound);
                if (s.error != null) inner.add(s.error);
                block(s.catchBody, inner);
                break;
            }
            case 'returnStmt':
                if (s._0 != null) expr(s._0);
                break;
            case 'toggle': case 'cancelTimer':
                break;
        }
    }
}

function collectFreeExpr(names, e, bound, found) {
    const go = x => collectFreeExpr(names, x, bound, found);
    switch (e.$) {
        case 'ident':
            if (names.has(e._0) && !bound.has(e._0)) found.add(e._0);
            break;
        case 'literal': case 'binding': case 'enumCase':
            break;
        case 'interpolation': case 'list':
            for (const i of e._0) go(i);
            break;
        case 'record':
            for (const [, v] of e._0) go(v);
            break;
        case 'unary':
            go(e._1);
            break;
        case 'field':
            go(e._0);
            break;
        case 'binary':
            go(e._1);
            go(e._2);
            break;
        case 'index':
            go(e._0);
            go(e._1);
            break;
        case 'ternary':
            go(e._0);
            go(e._1);
            go(e._2);
            break;
        case 'call':
            for (const a of e._1) go(a);
            break;
        case 'lambda': {
            const inner = new Set(bound);
            for (const p of e._0) inner.add(p);
            collectFreeExpr(names, e._1, inner, found);
            break;
        }
        case 'awaitCall':
            for (const a of e.args) go(a);
            if (e.timeout != null) go(e.timeout);
            break;
    }
}

const members = {
    actionProp(key, stmts, scope, exclusive, props) {
        if (key === PropKey.onHover) return this.hoverActionProp(stmts, scope, exclusive, props);
        const free = key === PropKey.onMenu || key === PropKey.onTap ? this.freeMenuPointNames(stmts, scope, Codegen.pointNames(key)) : new Set();
        if (free.size === 0) {
            props.push(new Prop(key, PropValue.action(this.action(stmts, this.actionScope(key, scope), exclusive))));
            return;
        }
        const inner = new Scope(scope);
        const names = Codegen.pointNames(key);
        names.forEach((name, i) => { if (free.has(name)) inner.locals.set(name, scope.localCount + i); });
        inner.localCount = scope.localCount + names.length;
        props.push(new Prop(key, PropValue.action(this.action(stmts, inner, exclusive))));
        props.push(new Prop(key === PropKey.onMenu ? PropKey.menuPoint : PropKey.tapPoint, PropValue.constant(Value.true)));
    },

    hoverActionProp(stmts, scope, exclusive, props) {
        const free = this.freeMenuPointNames(stmts, scope, ['x', 'y']);
        const inner = this.actionScope(PropKey.onHover, scope);
        if (free.size === 0) {
            props.push(new Prop(PropKey.onHover, PropValue.action(this.action(stmts, inner, exclusive))));
            return;
        }
        ['x', 'y'].forEach((name, i) => { if (free.has(name)) inner.locals.set(name, scope.localCount + 1 + i); });
        inner.localCount = scope.localCount + 3;
        props.push(new Prop(PropKey.onHover, PropValue.action(this.action(stmts, inner, exclusive))));
        props.push(new Prop(PropKey.hoverPoint, PropValue.constant(Value.true)));
    },

    freeMenuPointNames(stmts, scope, names) {
        const found = new Set();
        Codegen.collectFree(new Set(names), stmts, new Set(), found);
        const free = new Set();
        for (const name of found) {
            if (scope.lookupReference(name) != null) continue;
            if (scope.module === 0 && this.slots.has(name)) continue;
            const scratch = [];
            let constant = false;
            try { constant = this.emitModuleConstant$_$scope$code(name, scope, scratch) === true; } catch { constant = false; }
            if (constant) continue;
            free.add(name);
        }
        return free;
    },
};

export function install() {
    Object.assign(Codegen, staticMembers);
    Object.defineProperty(Codegen, 'pointlessTapKinds', {
        configurable: true,
        get() {
            pointlessTapKindsCache ??= new Set([NodeKind.textField, NodeKind.searchField, NodeKind.codeField, NodeKind.tokenField, NodeKind.segments]);
            return pointlessTapKindsCache;
        },
    });
    Object.assign(Codegen.prototype, members);
}
