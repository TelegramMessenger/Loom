import { LoomSegmentsGeometry } from './SegmentsGeometry.js';

export class LoomSegmentsInks {
    constructor(backdrop, darkTheme) {
        const tinted = LoomSegmentsGeometry.isTinted(backdrop), dark = LoomSegmentsGeometry.isDark(backdrop);
        this.isWhite = tinted || dark;
        this.pillAlpha = tinted ? 0.15 : dark || darkTheme ? 0.1 : 0.075;
    }

    equals(o) { return o instanceof LoomSegmentsInks && this.isWhite === o.isWhite && this.pillAlpha === o.pillAlpha; }
}
