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

    private var mounted: Element? {
        guard let element, element.style.secretField == name, screen?.fieldIsVisible(element) == true else { return nil }
        return element
    }

    var secretText: String { screen?.painter.texts[.secret(name)] ?? "" }

    func setSecretText(_ text: String) {
        guard let e = mounted else { return }
        let value = e.kind == .codeField ? LoomCodeEntry.digits(in: text).prefix(Field.limit(e)).map(String.init).joined() : text
        screen?.setText(.secret(name), value)
    }

    func submitSecretText() {
        if let e = mounted { screen?.submit(e, secretText) }
    }

    func refresh() {
        guard let screen, mounted == nil else { return }
        if field.isAttached {
            screen.setText(.secret(name), "")
            field.detach(self)
            element = nil
        }
        guard let current = screen.input(name, secretOnly: true) else { return }
        element = current
        field.attach(self) { [weak self] in
            guard let e = self?.mounted, !e.style.disabled else { return false }
            return self?.screen?.focus(e, selectAll: false) == true
        }
    }
}
#endif
