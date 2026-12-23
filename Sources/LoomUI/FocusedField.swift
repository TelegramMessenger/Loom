import LoomCore

extension LoomView {
    static let focusedFieldSlot = "$focusedField"

    func publishFocusedField() {
        guard runtime.document.slot(named: LoomView.focusedFieldSlot) != nil else { return }
        let id = focusedInputElement.flatMap { fieldId($0) } ?? ""
        guard id != publishedFocusedField else { return }
        publishedFocusedField = id
        runtime.set(LoomView.focusedFieldSlot, .string(id))
    }

    var focusedInputElement: Element? {
        if isInWindow { return respondingInputElement }
        guard let e = focused, e.kind == .textField || e.kind.isFieldInput else { return nil }
        return e
    }
}
