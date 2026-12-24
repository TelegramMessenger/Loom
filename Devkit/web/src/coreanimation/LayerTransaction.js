import { DispatchQueue } from '../core/dispatch.js';

export const LoomTransactionHost = Object.freeze({
    requirements: Object.freeze(['begin', 'commit', 'flush', 'disableActions', 'setDisableActions', 'setValue', 'setCompletionBlock']),
});

export class LoomLayerTransactions {
    constructor(Host) {
        this.Host = Host;
    }

    begin(animated = true) {
        this.Host.begin();
        if (!animated) this.Host.setDisableActions(true);
    }

    commit() { this.Host.commit(); }
    flush() { this.Host.flush(); }

    get actionsDisabled() { return this.Host.disableActions(); }
    set actionsDisabled(newValue) { this.Host.setDisableActions(newValue); }

    disableActions() { this.Host.setDisableActions(true); }
    joinRunLoopCommit() { this.Host.setValue(true, 'loom.frame'); }
    onCompletion(block) { this.Host.setCompletionBlock(block); }

    still(changes) {
        this.begin(false);
        changes();
        this.commit();
    }

    instantly(changes) {
        this.joinRunLoopCommit();
        this.still(() => {
            this.Host.setValue(0, 'animationDuration');
            changes();
        });
    }
}

export class LoomImmediateTransaction {
    static begin() {}
    static commit() {}
    static flush() {}
    static disableActions() { return true; }
    static setDisableActions(_flag) {}
    static setValue(_value, _key) {}
    static setCompletionBlock(block) {
        if (block !== null && block !== undefined) DispatchQueue.main.async(block);
    }
}
