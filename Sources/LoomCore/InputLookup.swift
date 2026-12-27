public enum LoomInputLookup {
    public static func isInput(_ e: Element) -> Bool { e.kind == .textField || e.kind.isFieldInput }

    public static func element(id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        for child in root.children where root.hostsChosenAlternative(child) {
            if let found = element(id: id, in: child) { return found }
        }
        return nil
    }

    public static func secretField(named name: String, in root: Element) -> Element? {
        guard !name.isEmpty, !root.style.hidden else { return nil }
        if isInput(root), root.style.secretField == name { return root }
        for child in root.children where root.hostsChosenAlternative(child) {
            if let found = secretField(named: name, in: child) { return found }
        }
        return nil
    }

    public static func input(at e: Element) -> Element? {
        isInput(e) ? e : selectedInput(in: e) { $0.kind == .textField || $0.kind == .searchField }
    }

    static func selectedInput(in root: Element, matching matches: (Element) -> Bool) -> Element? {
        for child in root.children {
            if matches(child), isInput(child), LoomFocusTraversal.isSelected(child),
               child.nearest(where: { $0.style.hidden }) == nil { return child }
            if !child.children.isEmpty, let found = selectedInput(in: child, matching: matches) { return found }
        }
        return nil
    }

    public static func first<Target>(in e: Element, open: (Element) -> Target?) -> Target? {
        LoomFocusTraversal.firstTarget(in: e, isVisible: { !$0.style.hidden }) { !$0.style.disabled && isInput($0) ? open($0) : nil }
    }

    public static func near<Target>(_ e: Element, open: (Element) -> Target?) -> Target? {
        if let field = typed(in: e), let target = open(field) { return target }
        guard let parent = e.parent, let field = typed(in: parent) else { return nil }
        return open(field)
    }

    private static func typed(in e: Element, depth: Int = 2) -> Element? {
        if isInput(e), e.kind != .timePicker, e.kind != .codeField { return LoomFocusTraversal.isSelected(e) ? e : nil }
        guard depth > 0 else { return nil }
        for child in e.children where !child.style.hidden {
            if let field = typed(in: child, depth: depth - 1) { return field }
        }
        return nil
    }
}
