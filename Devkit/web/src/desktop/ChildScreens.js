import { Value } from '../core/Value.js';
import { NodeKind } from '../core/Document.js';
import { LoomChildDocumentPolicy } from '../core/ChildDocumentPolicy.js';

export class ChildScreens {
    constructor() {
        this.written = new WeakMap();
    }

    static takesOffer(e, offered) {
        const s = e.style;
        if (Number.isFinite(offered.height) && (s.maxHeight === Infinity || (s.grow > 0 && e.layoutParentKind === NodeKind.vstack))) return true;
        return Number.isFinite(offered.width) && s.maxWidth === Infinity && (s.aspect ?? 0) > 0;
    }

    write(e, screen) {
        const entry = this.written.get(e);
        const known = entry !== undefined && entry.screen === screen ? entry : null;
        if (known !== null && known.stamp === e.styleStamp) return;
        const state = e.style.embedState;
        this.written.set(e, { screen, stamp: e.styleStamp, state });
        LoomChildDocumentPolicy.writeChanges(known?.state ?? Value.null, state, (name, value) => screen.runtime.set$_$_(name, value));
    }
}
