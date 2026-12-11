import AppKit
import LoomCore

extension LoomView {
    func focusables() -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) {
            if e.style.hidden { return }
            let field = e.kind == .textField || e.kind.isFieldInput
            if field ? !e.style.disabled : isInteractive(e) {
                out.append(e)
                if e.kind == .button || e.style.onTap != nil { return }
            }
            if e.kind == .fits {
                if let chosen = e.chosenAlternative { visit(chosen) }
            } else if e.isPager {
                if let selected = selectedFocusPage(in: e) { visit(selected) }
            } else {
                e.children.forEach(visit)
            }
        }
        visit(runtime.root)
        return out
    }

    private func selectedFocusPage(in pager: Element) -> Element? {
        let pages = pager.layoutChildren
        return pages.isEmpty ? nil : pages[pager.selectedPage]
    }

    func clearFocusOnUnselectedPage() {
        guard runtime.hasPagers, var element = focused else { return }
        while let parent = element.layoutParent {
            if parent.isPager, selectedFocusPage(in: parent) !== element {
                focus(nil)
                return
            }
            element = parent
        }
    }

    public func absoluteFrame(_ e: Element) -> CGRect {
        var r = e.frame
        var p = e.layoutParent
        while let x = p {
            r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY)
            if x.kind.isScroll { r = r.offsetBy(dx: -x.scrollOffset.x, dy: -x.scrollOffset.y) }
            p = x.layoutParent
        }
        return r
    }

    public func moveFocus(forward: Bool) {
        let items = focusables()
        guard !items.isEmpty else { return }
        var index = items.firstIndex { $0 === focused } ?? (forward ? -1 : items.count)
        index = (index + (forward ? 1 : -1) + items.count) % items.count
        focus(items[index])
    }

    public func focus(_ e: Element?) {
        if let e, e.style.disabled, e.kind == .textField || e.kind.isFieldInput { return }
        focused = e
        guard let e = e else {
            focusRing.isHidden = true
            return
        }
        if e.kind == .textField || e.kind.isFieldInput, let input = materializedInput(e), let responder = input.responder {
            window?.makeFirstResponder(responder)
            focusRing.isHidden = true
            return
        } else if e.kind == .textField, let field = textField(for: e) {
            window?.makeFirstResponder(field)
        } else {
            window?.makeFirstResponder(self)
        }
        revealFocused()
    }

    func revealFocused() {
        guard let e = focused else { return }
        var parent = e.layoutParent
        while let ancestor = parent {
            if ancestor.kind.isScroll {
                let frame = absoluteFrame(e)
                let viewport = absoluteFrame(ancestor)
                if ancestor.kind == .hscroll {
                    if frame.minX < viewport.minX { scroll(ancestor, byX: frame.minX - viewport.minX - 8) }
                    else if frame.maxX > viewport.maxX { scroll(ancestor, byX: frame.maxX - viewport.maxX + 8) }
                } else {
                    if frame.minY < viewport.minY { scroll(ancestor, by: frame.minY - viewport.minY - 8) }
                    else if frame.maxY > viewport.maxY { scroll(ancestor, by: frame.maxY - viewport.maxY + 8) }
                }
            }
            parent = ancestor.layoutParent
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let f = absoluteFrame(e).insetBy(dx: -3, dy: -3)
        focusRing.frame = f
        focusRing.cornerRadius = max(4, min(e.style.cornerRadius + 3, f.height / 2))
        focusRing.borderColor = theme.color(nil, default: "accent").copy(alpha: 0.6)
        focusRing.isHidden = false
        if focusRing.superlayer == nil { content.addSublayer(focusRing) }
        focusRing.zPosition = 1000
        CATransaction.commit()
    }

    public func routeGameKey(_ event: NSEvent, down: Bool) {
        if down, event.keyCode == 53 { releasePointerLock() }
        if plugins.contains(where: { down ? $0.keyDown(self, event: event) : $0.keyUp(self, event: event) }) { return }
        let name = LoomPlugins.keyName(event)
        if down {
            if focusTakesKey(name) { keyDown(with: event) }
            else { _ = handle("key", [.string(name), LoomView.keyModifiers(event.modifierFlags)]) }
        } else {
            _ = handle("keyUp", [.string(name)])
        }
    }

    public override func keyUp(with event: NSEvent) {
        if !plugins.isEmpty, plugins.contains(where: { $0.keyUp(self, event: event) }) { return }
        super.keyUp(with: event)
    }

    public override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { releasePointerLock() }
        if !plugins.isEmpty, plugins.contains(where: { $0.keyDown(self, event: event) }) { return }
        if routesKeys, let name = LoomView.keyName(event) ?? (routesShortcutKeys ? LoomView.shortcutKeyName(event) : nil), !focusTakesKey(name),
           handleTaking("key", [.string(name), LoomView.keyModifiers(event.modifierFlags)], directInput: routesShortcutKeys && !event.isARepeat) { return }
        if focused == nil, layerScrollMotion.keyDown(event) { return }
        switch event.keyCode {
        case 48:
            moveFocus(forward: !event.modifierFlags.contains(.shift))
        case 49, 36, 76:
            if let e = focused { activate(e, directInput: !event.isARepeat) } else { super.keyDown(with: event) }
        case 123, 124:
            if let e = focused, e.kind == .slider {
                let step = sliderStep(e)
                setSlider(e, max(e.style.minValue, min(e.style.maxValue, e.style.value + (event.keyCode == 124 ? step : -step))))
            } else { super.keyDown(with: event) }
        case 53:
            focus(nil)
        default:
            super.keyDown(with: event)
        }
    }
}
