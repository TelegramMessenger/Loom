import { Value } from '../core/Value.js';
import { BinaryOp } from '../core/Expr.js';
import { PropKey } from '../core/Document.js';
import { ExprAST } from './Syntax.js';
import { Codegen } from './Codegen.js';

export const LoopIdentity = Object.freeze({
    field: name => ({ $: 'field', _0: name }),
    idOrKey: Object.freeze({ $: 'idOrKey' }),
    position: Object.freeze({ $: 'position' }),
    records: Object.freeze({ $: 'records' }),
    dynamic: Object.freeze({ $: 'dynamic' }),
    reorderable: Object.freeze({ $: 'reorderable' }),
    value: Object.freeze({ $: 'value' }),
    equals: (a, b) => a === b || (a.$ === b.$ && a._0 === b._0),
});

const CodegenLoopKeys = {
    loopIdentity$_$_$reorderable(items, scope, reorderable) {
        const identity = this.loopIdentity$_$_(items, scope);
        if (!reorderable) return identity;
        switch (identity.$) {
            case 'field': case 'idOrKey': return identity;
            case 'dynamic': case 'reorderable': return LoopIdentity.reorderable;
            default: return LoopIdentity.value;
        }
    },

    loopIdentity$_$_(items, scope) {
        if (items.$ === 'list' && items._0.length > 0) {
            const identity = this.literalIdentity(items._0);
            if (identity !== LoopIdentity.dynamic) return identity;
        } else if (items.$ === 'call' && items._0 === 'range') {
            return LoopIdentity.position;
        }
        const itemsType = this.typeOf(items, scope);
        const whole = itemsType.unwrapped;
        if (whole.$ === 'dictionary') return LoopIdentity.field('key');
        if (whole.$ === 'named') {
            const declared = this.file.types.get(whole._0);
            if (declared !== undefined && declared !== null) {
                if (declared.shape.$ === 'record') return LoopIdentity.field('key');
            } else if (whole._0 === 'record') {
                return LoopIdentity.field('key');
            }
        }
        const element = itemsType.element?.unwrapped ?? null;
        if (element === null || element.$ !== 'named') return LoopIdentity.dynamic;
        const name = element._0;
        const type = this.file.types.get(name);
        if (type !== undefined && type !== null) {
            const declaration = type.shape;
            if (declaration.$ !== 'record') return LoopIdentity.position;
            const fields = declaration._0;
            if (fields.get('id')?.$ === 'optional' && fields.has('key')) return LoopIdentity.idOrKey;
            const field = Codegen.identityFields.find(f => fields.has(f));
            return field !== undefined ? LoopIdentity.field(field) : LoopIdentity.records;
        }
        return Codegen.scalarElementTypes.has(name) ? LoopIdentity.position : LoopIdentity.dynamic;
    },

    literalIdentity(elements) {
        let common = null;
        let records = 0;
        for (const element of elements) {
            switch (element.$) {
                case 'record': {
                    records += 1;
                    const names = new Set(element._0.map(pair => pair[0]));
                    common = common === null ? names : new Set([...common].filter(n => names.has(n)));
                    break;
                }
                case 'literal': case 'interpolation':
                    continue;
                default:
                    return LoopIdentity.dynamic;
            }
        }
        if (!(records > 0)) return LoopIdentity.position;
        if (!(records === elements.length && common !== null)) return LoopIdentity.dynamic;
        const field = Codegen.identityFields.find(f => common.has(f));
        return field !== undefined ? LoopIdentity.field(field) : LoopIdentity.records;
    },

    defaultLoopKey(identity, item, index, loc) {
        const element = ExprAST.ident(item, loc);
        const position = ExprAST.ident(index, loc);
        switch (identity.$) {
            case 'field':
                return ExprAST.field(element, identity._0, loc);
            case 'idOrKey':
                return ExprAST.binary(BinaryOp.coalesce, ExprAST.field(element, 'id', loc), ExprAST.field(element, 'key', loc));
            case 'position': case 'records':
                return position;
            case 'dynamic':
                return ExprAST.binary(BinaryOp.coalesce, ExprAST.field(element, 'id', loc), ExprAST.binary(BinaryOp.coalesce, ExprAST.field(element, 'key', loc), position));
            case 'reorderable':
                return ExprAST.binary(BinaryOp.coalesce, ExprAST.field(element, 'id', loc), ExprAST.binary(BinaryOp.coalesce, ExprAST.field(element, 'key', loc), element));
            case 'value':
                return element;
        }
        return element;
    },

    positionalRecordWarning(identity, item, local, children, loc) {
        switch (identity.$) {
            case 'field': case 'idOrKey': case 'position': case 'reorderable': case 'value':
                return null;
            case 'records':
                break;
            case 'dynamic': {
                const reads = this.fieldsRead(local, children);
                if (!(reads.size > 0 && Codegen.identityFields.every(f => !reads.has(f)))) return null;
                break;
            }
        }
        if (!this.movesOrAnimates(children)) return null;
        const warning = this.error(`for ${item} in …: records without an id field are keyed by position, and these rows move or animate. Add \`key ${item}.<field>\` with a field that stays the same while the row's values change, or \`for ${item}, i in … key i\` to keep keying by position.`, loc);
        warning.strict = true;
        return warning;
    },

    appendLoopKeyWarning(warning) {
        if (this.warnings.some(w => w.strict && w.line === warning.line && w.column === warning.column && w.file === warning.file)) return;
        this.warnings.push(warning);
    },

    subtreeNodes(roots) {
        const out = [];
        const pending = roots.slice();
        const seen = new Set();
        const nodes = this.nodes;
        while (pending.length > 0) {
            const index = pending.pop();
            if (!(index >= 0 && index < nodes.length) || seen.has(index)) continue;
            seen.add(index);
            const node = nodes[index];
            out.push(node);
            for (const child of node.children) pending.push(child);
        }
        return out;
    },

    fieldsRead(local, roots) {
        const fields = new Set();
        const exprs = this.exprs;
        for (const node of this.subtreeNodes(roots)) {
            for (const prop of node.props) {
                if (prop.value.$ !== 'expr') continue;
                const x = prop.value._0;
                if (!(x >= 0 && x < exprs.length)) continue;
                const code = exprs[x].code;
                for (let i = 0; i < code.length; i++) {
                    const instruction = code[i];
                    if (instruction.$ === 'localField' && instruction._0 === local) {
                        fields.add(instruction._1.name);
                    } else if (instruction.$ === 'local' && instruction._0 === local) {
                        if (i + 1 < code.length && code[i + 1].$ === 'field') fields.add(code[i + 1]._0.name);
                    }
                }
            }
        }
        return fields;
    },

    movesOrAnimates(roots) {
        return this.subtreeNodes(roots).some(node => node.props.some(prop => {
            if (!Codegen.motionProps.has(prop.key)) return false;
            if (prop.value.$ === 'constant') {
                const value = prop.value._0;
                return !value.equals(Value.null) && !value.equals(Value.int(0)) && !value.equals(Value.double(0));
            }
            return true;
        }));
    },
};

export function install() {
    Codegen.identityFields = ['id', 'key'];
    Codegen.scalarElementTypes = new Set(['string', 'int', 'double', 'number', 'bool', 'date']);
    Codegen.motionProps = new Set([PropKey.offsetX, PropKey.offsetY, PropKey.animation, PropKey.transition, PropKey.keyframes, PropKey.matchedGeometry]);
    Object.defineProperties(Codegen.prototype, Object.getOwnPropertyDescriptors(CodegenLoopKeys));
}
