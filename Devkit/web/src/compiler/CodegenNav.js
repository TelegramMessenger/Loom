import { Value } from '../core/Value.js';
import { UnaryOp } from '../core/Expr.js';
import { Node, NodeKind, Prop, PropKey } from '../core/Document.js';
import { ExprAST, Arg, ArgValue, Modifier } from './Syntax.js';
import { Codegen } from './Codegen.js';

const navGridLabels = new Set(['id', 'origin', 'size', 'cell', 'blocked', 'open']);
const navShapeKeys = new Set(['x', 'z', 'r', 'radius', 'w', 'width', 'd', 'depth', 'rot', 'rotation']);
const navGridUsage = 'NavGrid takes an id, then origin: [x, z], size: [w, d], cell:, blocked: and open:';

function navNumbers(e) {
    if (e.$ !== 'list') return null;
    const out = [];
    for (const item of e._0) {
        if (item.$ === 'literal') {
            const d = item._0.asDouble;
            if (d === null || !Number.isFinite(d)) return null;
            out.push(d);
        } else if (item.$ === 'unary' && item._0 === UnaryOp.neg && item._1.$ === 'literal') {
            const d = item._1._0.asDouble;
            if (d === null || !Number.isFinite(d)) return null;
            out.push(-d);
        } else {
            return null;
        }
    }
    return out;
}

function isSingleValue(e) {
    switch (e.$) {
        case 'literal': return !e._0.equals(Value.null);
        case 'record': return true;
        case 'unary': return e._0 === UnaryOp.neg && e._1.$ === 'literal';
        default: return false;
    }
}

const codegenMethods = {
    navShapes(label, e, loc) {
        if (e.$ !== 'list') {
            if (isSingleValue(e)) throw this.error(`NavGrid(${label}:) is a list of shapes such as [[x, z, r]] or [[x, z, w, d]]`, loc);
            return;
        }
        for (const item of e._0) {
            const n = item.$ === 'list' ? navNumbers(item) : null;
            if (n !== null) {
                if (!(n.length >= 3 && n.length <= 5 && n[2] > 0 && (n.length < 4 || n[3] > 0))) {
                    throw this.error(`NavGrid(${label}:) takes [x, z, r] circles, [x, z, w, d] boxes and [x, z, w, d, degrees] turned boxes with positive sizes`, loc);
                }
            } else if (item.$ === 'literal' && !item._0.equals(Value.null)) {
                throw this.error(`NavGrid(${label}:) is a list of shapes such as [[x, z, r]] or [[x, z, w, d]], not a list of numbers`, loc);
            } else if (item.$ === 'record') {
                for (const [key] of item._0) {
                    if (!navShapeKeys.has(key)) throw this.error(`NavGrid(${label}:) shapes are records of x, z and r, or x, z, w, d and rot`, loc);
                }
            }
        }
    },

    navGridNode(args, children, trailing, modifiers, scope, outerLoc) {
        const loc = outerLoc;
        if (!(children == null && trailing == null)) throw this.error('NavGrid takes no children or action', loc);
        const fields = [];
        const ids = [];
        for (let i = 0; i < args.length; i++) {
            const a = args[i];
            const loc = a.loc ?? outerLoc;
            if (a.value.$ !== 'expr') throw this.error(navGridUsage, loc);
            const e = a.value._0;
            const label = a.label ?? (i === 0 ? 'id' : '');
            if (!(navGridLabels.has(label) && !fields.some(f => f[0] === label) && (label !== 'id' || ids.length === 0))) {
                throw this.error(navGridUsage, loc);
            }
            switch (label) {
                case 'id':
                    ids.push(new Modifier('id', [new Arg(null, ArgValue.expr(e))], loc));
                    continue;
                case 'cell':
                    if (e.$ === 'literal') {
                        const d = e._0.asDouble;
                        if (!(d !== null && d >= 0.05 && d <= 10)) throw this.error('NavGrid(cell:) is 0.05…10 world units', loc);
                    }
                    break;
                case 'size': {
                    const n = navNumbers(e);
                    if (!(n !== null ? (n.length === 2 && n[0] > 0 && n[1] > 0) : !isSingleValue(e))) throw this.error('NavGrid(size:) is [width, depth] in world units, both positive', loc);
                    break;
                }
                case 'origin': {
                    const n = navNumbers(e);
                    if (!(n !== null ? n.length === 2 : !isSingleValue(e))) throw this.error('NavGrid(origin:) is the [x, z] corner with the smallest x and z', loc);
                    break;
                }
                default:
                    this.navShapes(label, e, loc);
            }
            fields.push([label, e]);
        }
        if (!fields.some(f => f[0] === 'size')) throw this.error('NavGrid needs size: [width, depth]', loc);
        for (const m of modifiers) {
            if (!(m.name === 'id' && ids.length === 0)) throw this.error('NavGrid takes only one .id(…)', m.loc);
            ids.push(m);
        }
        const props = [new Prop(PropKey.node3d, this.propValue(ExprAST.record([['kind', ExprAST.literal(Value.string('navgrid'))], ['navgrid', ExprAST.record(fields)]]), scope))];
        for (const m of ids) this.modifier(m, props, scope);
        return [this.add(new Node(NodeKind.rect, Codegen.dedupe(props), []))];
    },
};

export function install() {
    Object.assign(Codegen.prototype, codegenMethods);
    Codegen.navGridLabels = navGridLabels;
    Codegen.navShapeKeys = navShapeKeys;
    Codegen.navGridUsage = navGridUsage;
    Codegen.navNumbers = navNumbers;
    Codegen.isSingleValue = isSingleValue;
}
