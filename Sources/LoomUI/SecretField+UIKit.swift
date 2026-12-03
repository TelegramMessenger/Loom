#if os(iOS)
import LoomPlatform
import LoomCore

extension LoomView {
    func attachFallbackSecret(_ e: Element, _ field: UITextField, id: ObjectIdentifier) {
        guard !e.style.secretField.isEmpty else { return }
        field.isSecureTextEntry = e.style.secure
        attachFallbackSecretInput(e, field, id: id)
    }
}
#endif
