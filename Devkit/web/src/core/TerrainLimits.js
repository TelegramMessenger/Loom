import { ClosedRange } from './swift.js';

export class LoomTerrainLimits {
    static cells(trust) { return 128 << trust.rawValue; }
    static get spacing() { return new ClosedRange(0.01, 100.0); }
    static get elevation() { return new ClosedRange(-1024.0, 1024.0); }
    static get amplitude() { return new ClosedRange(0.0, 1024.0); }
    static get wavelength() { return new ClosedRange(0.01, 65536.0); }
    static get octaves() { return new ClosedRange(1, 8); }
    static stops = 16;
}
