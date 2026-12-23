import { K } from './Value.js';
import { Document, PropKey } from './Document.js';

let imageKeys = null;

const documentExtension = {
    get constantImageNames() {
        return this.memoized('constantImageNames', () => {
            imageKeys ??= new Set([PropKey.image, PropKey.checkmark, PropKey.cancelIcon]);
            const seen = new Set();
            const names = [];
            for (const node of this.nodes) {
                for (const prop of node.props) {
                    if (!imageKeys.has(prop.key)) continue;
                    if (prop.value.$ !== 'constant' || prop.value._0.k !== K.string) continue;
                    const name = prop.value._0.v;
                    if (name.length === 0 || seen.has(name)) continue;
                    seen.add(name);
                    names.push(name);
                }
            }
            return names;
        });
    },
};

export function install() {
    Object.defineProperties(Document.prototype, Object.getOwnPropertyDescriptors(documentExtension));
}
