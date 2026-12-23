export class LoomModuleSource {
    constructor(id, text) {
        this.id = id;
        this.text = text;
    }
    clone() { return new LoomModuleSource(this.id, this.text); }
    equals(o) { return o instanceof LoomModuleSource && o.id === this.id && o.text === this.text; }
}

export const LoomModuleResolver = Object.freeze({ arity: 2 });
