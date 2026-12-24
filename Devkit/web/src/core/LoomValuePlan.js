import { NodeKind, PropKey } from './Document.js';
import { VM } from './Expr.js';

export class LoomValuePlan {
    constructor(expression, program) {
        this.expression = expression;
        this.program = program;
    }

    static init$document$input(document, input) {
        const root = Number(document.root);
        if (!(document.state.length === 1 && document.state[0].name === input && document.sources.length === 0 &&
            root >= 0 && root < document.nodes.length)) return null;
        const rootNode = document.nodes[root];
        if (!(rootNode.kind === NodeKind.vstack || rootNode.kind === NodeKind.hstack || rootNode.kind === NodeKind.zstack)) return null;
        if (rootNode.children.count === 0) return null;
        const binding = Number(rootNode.children.array[0]);
        if (!(binding >= 0 && binding < document.nodes.length)) return null;
        const node = document.nodes[binding];
        if (node.kind !== NodeKind.bind) return null;
        const items = node.prop(PropKey.items);
        if (items == null || items.$ !== 'expr') return null;
        const index = Number(items._0);
        if (!(index >= 0 && index < document.exprs.length)) return null;
        return new LoomValuePlan(document.exprs[index], document.exprs);
    }

    evaluate(input, environment = null) {
        return VM.eval$_$slots$locals$env$program(this.expression, [input], [], environment, this.program);
    }
}
