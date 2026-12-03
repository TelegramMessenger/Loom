#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomView {
    func attachFallbackSecret(_ e: Element, _ field: NSTextField, id: ObjectIdentifier) {
        guard !e.style.secretField.isEmpty else { return }
        attachFallbackSecretInput(e, field, id: id)
    }
}
#endif
