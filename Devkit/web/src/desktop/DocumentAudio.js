export class HostAudio {
    static install() {
        throw new Error('HostAudio: LoomAudio is not part of the WebAssembly build (DocumentAudio.swift is Linux and Windows only)');
    }
}

export class HostAudioTimers {
    constructor() {
        throw new Error('HostAudioTimers: LoomAudio is not part of the WebAssembly build (DocumentAudio.swift is Linux and Windows only)');
    }
}
