export class LoomShakeMotion {
    static distance = 3.0;
    static step = 0.04;
    static repeats = 4;
    static get duration() { return LoomShakeMotion.step * 2 * LoomShakeMotion.repeats; }

    static offset(elapsed) {
        if (!(elapsed >= 0 && elapsed < LoomShakeMotion.duration)) return 0;
        const phase = (elapsed / LoomShakeMotion.step) % 2;
        return LoomShakeMotion.distance * (phase < 1 ? phase * 2 - 1 : 3 - phase * 2);
    }
}
