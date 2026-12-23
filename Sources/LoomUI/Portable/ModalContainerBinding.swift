import LoomCore

struct ModalContainerBinding {
    enum Change {
        case unchanged
        case attach(Element)
        case detach
    }

    private weak var element: Element?
    private(set) var isPresented = false

    mutating func update(_ container: @autoclosure () -> Element?, isMorphing: Bool) -> Change {
        guard !isMorphing else { return .unchanged }
        guard let next = container() else {
            guard isPresented else { return .unchanged }
            isPresented = false
            element = nil
            return .detach
        }
        guard element !== next else { return .unchanged }
        isPresented = true
        element = next
        return .attach(next)
    }
}
