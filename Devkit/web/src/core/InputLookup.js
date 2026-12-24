import { NodeKind } from './Document.js';

const reach = 2;

export const LoomInputLookup = Object.freeze({
    isInput(e) { return e.kind === NodeKind.textField || e.kind.isFieldInput; },

    input(e) {
        if (LoomInputLookup.isInput(e)) return e;
        let found = null;
        e.forEachDescendant(d => { if (found === null && (d.kind === NodeKind.textField || d.kind === NodeKind.searchField)) found = d; });
        return found;
    },

    first(e, open) {
        if (!e.style.disabled && LoomInputLookup.isInput(e)) {
            const target = open(e);
            if (target != null) return target;
        }
        for (const child of e.children) {
            const target = LoomInputLookup.first(child, open);
            if (target != null) return target;
        }
        return null;
    },

    near(e, open) {
        const field = typed(e, reach);
        if (field !== null) {
            const target = open(field);
            if (target != null) return target;
        }
        const parent = e.parent;
        if (parent == null) return null;
        const outer = typed(parent, reach);
        if (outer === null) return null;
        return open(outer) ?? null;
    },
});

function typed(e, depth) {
    if (LoomInputLookup.isInput(e) && e.kind !== NodeKind.timePicker && e.kind !== NodeKind.codeField) return e;
    if (!(depth > 0)) return null;
    for (const child of e.children) {
        const field = typed(child, depth - 1);
        if (field !== null) return field;
    }
    return null;
}
