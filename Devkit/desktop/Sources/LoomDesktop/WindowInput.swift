import Foundation
import LoomCore

enum WindowInput {
    case scroll(dx: Double, dy: Double, precise: Bool, momentum: Bool)
    case press
    case menu

    init?(button: UInt32, modifiers: UInt32) {
        #if os(macOS)
        if button == 0, modifiers & 2 != 0 {
            self = .menu
            return
        }
        #endif
        guard button < 2 else { return nil }
        self = button == 0 ? .press : .menu
    }

    func arguments(over: Bool) -> [Value] {
        switch self {
        case let .scroll(dx, dy, precise, momentum):
            return [.string("scroll"), .double(dx), .double(dy), .string(precise && !momentum ? "changed" : ""), .bool(precise), .bool(over), .bool(momentum)]
        case .press, .menu:
            var kind = "menu"
            if case .press = self { kind = "press" }
            return [.string(kind), .double(0), .double(0), .string(""), .bool(false), .bool(over), .bool(false)]
        }
    }
}

extension Screen {
    func announce(_ input: WindowInput, at p: CGPoint) {
        guard parent == nil else { return }
        report(input, at: p, over: CGRect(origin: .zero, size: size).contains(p))
    }

    private func report(_ input: WindowInput, at p: CGPoint, over: Bool) {
        let under = over ? child(p) : nil
        if runtime.hasHandler("windowInput") { _ = runtime.handle("windowInput", input.arguments(over: over)) }
        for child in nested.values { child.report(input, at: child.local(p), over: child === under) }
    }
}
