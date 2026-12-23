#if os(Linux) || os(Windows)
import LoomCore
@_spi(LoomDesktop) import LoomUI

final class DesktopSecretInput: LoomSecretHolder {
    let field = LoomSecretField()
    private weak var screen: Screen?
    private weak var element: Element?
    private let name: String

    init(screen: Screen, name: String) {
        self.screen = screen
        self.name = name
    }

    var secretText: String { screen?.text(name) ?? "" }
    func setSecretText(_ text: String) { screen?.setText(name, text) }
    func submitSecretText() { screen?.submit(name) }

    func refresh() {
        guard let screen else { return }
        if let element, element.style.secretField == name, screen.fieldIsVisible(element) { return }
        if field.isAttached {
            field.clear()
            field.detach(self)
            element = nil
        }
        guard let current = screen.input(name), current.style.secretField == name else { return }
        element = current
        field.attach(self) { [weak screen, name] in screen?.focus(on: name) == true }
    }
}
#endif
