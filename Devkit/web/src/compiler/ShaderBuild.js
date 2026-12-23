import { LoomShaderCode } from '../core/ShaderCode.js';

export class LoomShaderBuildFailure extends Error {
    constructor(description) {
        super(description);
        this.name = 'Failure';
        this.description = description;
    }
    toString() { return this.description; }
}

export class LoomShaderBuild {
    static Failure = LoomShaderBuildFailure;

    static embedLibrary(doc, file) {
        const shaders = LoomShaderCode.shaders(doc.meta);
        if (shaders.length === 0) return;
        return;
    }
}
