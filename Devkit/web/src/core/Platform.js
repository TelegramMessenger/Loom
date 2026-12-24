import { LoomTrust } from './Library.js';

export class LoomPlatform {
    static get untrustedContentUnavailable() { return 'plugins and widgets need macOS 10.15 or later'; }

    static get supportsUntrustedContent() { return true; }

    static allows(trust) {
        return trust === LoomTrust.app || LoomPlatform.supportsUntrustedContent;
    }
}
