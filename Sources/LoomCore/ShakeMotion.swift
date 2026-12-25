import Foundation

public enum LoomShakeAction {
    case none
    case beep
    case element(Element, beep: Bool)
    case input(Element, silent: Bool)
    case codeFieldEmptyCell(Element)
    case whole(Element, beep: Bool)
}

public enum LoomShakeMotion {
    public static let distance = 3.0
    public static let step = 0.04
    public static let repeats = 4
    public static var duration: Double { step * 2 * Double(repeats) }
    public static var keyframes: LoomKeyframes {
        LoomKeyframes(values: ["x": [-distance, distance]], duration: step, repeatCount: Float(repeats), autoreverse: true, delay: 0, timing: .named("easeInOut"))
    }

    public static func offset(at elapsed: Double) -> Double {
        guard elapsed >= 0, elapsed < duration else { return 0 }
        let phase = (elapsed / step).truncatingRemainder(dividingBy: 2)
        return distance * (phase < 1 ? phase * 2 - 1 : 3 - phase * 2)
    }

    public static func isDescendant(_ element: Element, of container: Element) -> Bool {
        element === container || element.isDescendant(of: container)
    }

    public static func element(id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        for child in root.children where root.hostsChosenAlternative(child) {
            if let found = element(id: id, in: child) { return found }
        }
        return nil
    }

    public static func secretField(named name: String, in root: Element) -> Element? {
        guard !name.isEmpty, !root.style.hidden else { return nil }
        if LoomInputLookup.isInput(root), root.style.secretField == name { return root }
        for child in root.children where root.hostsChosenAlternative(child) {
            if let found = secretField(named: name, in: child) { return found }
        }
        return nil
    }

    public static func plan(id: String, in root: Element, silent: Bool = false) -> LoomShakeAction {
        let found = element(id: id, in: root)
        let input = found.flatMap { LoomInputLookup.input(at: $0) ?? secretField(named: id, in: $0) }
            ?? (found == nil ? secretField(named: id, in: root) : nil)
        guard let input else {
            if let found { return .element(found, beep: !silent) }
            return silent ? .none : .beep
        }
        switch input.kind {
        case .timePicker: return .element(input, beep: !silent)
        case .keyEntry: return silent ? .none : .beep
        case .codeField: return silent ? .codeFieldEmptyCell(input) : .element(input, beep: true)
        default: return .input(input, silent: silent)
        }
    }

    public static func wholePlan(id: String, in root: Element, silent: Bool = false) -> LoomShakeAction {
        guard let container = element(id: id, in: root) else { return silent ? .none : .beep }
        return .whole(container, beep: !silent)
    }
}
