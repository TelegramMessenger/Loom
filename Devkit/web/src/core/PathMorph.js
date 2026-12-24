import { eq } from './swift.js';

export class LoomPathMorph {
    static start(shown, path, commands) {
        if (shown === null || shown === undefined || eq(shown, path) || !eq(commands(shown), commands(path))) return null;
        return shown;
    }
}
