export class LoomInactivePausePolicy {
    static repeatsForever(repeatCount, repeatDuration) {
        return repeatCount === Infinity || repeatDuration === Infinity || repeatCount >= 1_000;
    }

    static isStalledAnimation(repeatsForever, isRemovedOnCompletion, key) {
        return !repeatsForever && (isRemovedOnCompletion || key.startsWith('appear') || key.startsWith('retire'));
    }

    static restoredSpeed(stored) {
        const speed = stored ?? 1;
        return speed === 0 ? 1 : Math.fround(speed);
    }

    static resumedBeginTime(now, pausedOffset, speed) {
        return now - pausedOffset / Math.fround(speed);
    }

    static nextMark(current) {
        const next = (current + 1) >>> 0;
        return next === 0 ? 1 : next;
    }
}
