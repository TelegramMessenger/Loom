export class LoomKeyframePlaybackTarget {
    constructor(carrier, layer, flippedParent, holdsLastFrame) {
        this.carrier = carrier;
        this.layer = layer;
        this.flippedParent = flippedParent;
        this.holdsLastFrame = holdsLastFrame;
    }

    static play(carrier, layer, flippedParent = true) {
        return new LoomKeyframePlaybackTarget(carrier, layer, flippedParent, false);
    }

    static hold(carrier, layer, flippedParent = true) {
        return new LoomKeyframePlaybackTarget(carrier, layer, flippedParent, true);
    }
}

export class LoomKeyframePlaybackPlan {
    static play(targets, completion, handleEvent, mirror, forgetMirrors) {
        if (!handleEvent()) {
            completion?.();
            return false;
        }
        let pending = completion;
        let played = false;
        for (const target of targets) {
            const layer = target.layer;
            if (layer === null || layer === undefined) continue;
            if (mirror(target, layer, pending)) {
                played = true;
                pending = null;
            }
        }
        forgetMirrors();
        pending?.();
        return played;
    }
}
