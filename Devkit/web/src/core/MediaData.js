import { LoomMediaSource } from './MediaSource.js';

export class LoomMediaPayload {
    constructor(kind, data, revision) {
        this.kind = kind;
        this.data = data;
        this.revision = revision;
    }
    clone() { return this; }
    equals(o) {
        if (!(o instanceof LoomMediaPayload && this.kind === o.kind && this.revision === o.revision && this.data.length === o.data.length)) return false;
        for (let i = 0; i < this.data.length; i++) if (this.data[i] !== o.data[i]) return false;
        return true;
    }
}

const payloads = new Map();
let revision = 0;
const observers = new Map();
let nextObserver = 0;

function post(id) {
    const notification = { name: LoomMediaData.didChange, userInfo: { [LoomMediaData.changedIDKey]: id } };
    for (const block of [...observers.values()]) block(notification);
}

export class LoomMediaData {
    static didChange = 'LoomMediaDataDidChange';
    static changedIDKey = 'id';
    static get dataMarker() { return LoomMediaSource.dataMarker; }

    static register(data, kind = 'lottie', id) {
        revision += 1;
        payloads.set(id, new LoomMediaPayload(kind, data, revision));
        post(id);
        return LoomMediaData.source(kind, id);
    }

    static remove(id) {
        if (!payloads.delete(id)) return;
        post(id);
    }

    static payload(id) { return payloads.get(id) ?? null; }

    static source(kind = 'lottie', id) { return `${kind}:${LoomMediaData.dataMarker}:${id}`; }

    static addObserver(block) {
        const token = nextObserver++;
        observers.set(token, block);
        return token;
    }
    static removeObserver(token) { observers.delete(token); }
}

export function install() {
    Object.defineProperty(LoomMediaSource.prototype, 'payload', {
        configurable: true,
        get() {
            const id = this.dataID;
            if (id === null) return null;
            const payload = LoomMediaData.payload(id);
            return payload !== null && payload.kind === this.kind ? payload : null;
        },
    });
}
