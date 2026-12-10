import LoomPlatform
import LoomCore

extension LoomView {
    func focusables() -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) {
            if e.style.hidden { return }
            if isInteractive(e) || e.kind == .textField || e.kind.isFieldInput {
                out.append(e)
                if e.kind == .button || e.style.onTap != nil { return }
            }
            if e.kind == .fits {
                if let chosen = e.chosenAlternative { visit(chosen) }
            } else {
                e.orderedChildren.forEach(visit)
            }
        }
        visit(runtime.root)
        return out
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
        focused = e
        guard let e = e else {
            focusRing.isHidden = true
            return
        }
        if e.kind == .textField || e.kind.isFieldInput, let input = materializedInput(e), let responder = input.responder {
            window?.makeFirstResponder(responder)
            focusRing.isHidden = true
            #if os(Windows)
            scrollToFocused()
            #endif
            return
        } else if e.kind == .textField, let field = textField(for: e) {
            window?.makeFirstResponder(field)
        } else {
            window?.makeFirstResponder(self)
        }
        revealFocused()
    }

    func revealFocused() {
        guard focused != nil else { return }
        scrollToFocused()
        focusRing.isHidden = false
        placeFocusRing()
    }

    private func scrollToFocused() {
        guard let e = focused else { return }
        var p = e.layoutParent
        while let x = p, x.kind != .scroll {
            if x.kind == .hscroll {
                let f = absoluteFrame(e)
                let s = absoluteFrame(x)
                if f.minX < s.minX { self.scroll(x, byX: f.minX - s.minX - 8) } else if f.maxX > s.maxX { self.scroll(x, byX: f.maxX - s.maxX + 8) }
            }
            p = x.layoutParent
        }
        if let scroll = p {
            let f = absoluteFrame(e)
            let s = absoluteFrame(scroll)
            if f.minY < s.minY { self.scroll(scroll, by: f.minY - s.minY - 8) } else if f.maxY > s.maxY { self.scroll(scroll, by: f.maxY - s.maxY + 8) }
        }
    }

    func placeFocusRing() {
        guard !focusRing.isHidden, let e = focused, e.rendered else { return }
        var f = absoluteFrame(e).insetBy(dx: -3, dy: -3)
        var host = content
        var p = e.layoutParent
        while let x = p {
            if x.kind.isScroll, let scroll = x.renderObject as? ScrollLayer {
                let origin = absoluteFrame(x).origin
                f = f.offsetBy(dx: x.scrollOffset.x - origin.x, dy: x.scrollOffset.y - origin.y)
                host = scroll.content
                let area = CGRect(x: 0, y: 0, width: max(x.contentSize.width, x.frame.width), height: max(x.contentSize.height, x.frame.height))
                let inside = f.intersection(area)
                if !inside.isNull { f = inside }
                break
            }
            p = x.layoutParent
        }
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        focusRing.frame = f
        focusRing.cornerRadius = max(4, min(e.style.cornerRadius + 3, f.height / 2))
        focusRing.borderColor = theme.color(nil, default: "accent").copy(alpha: 0.6)
        if focusRing.superlayer !== host { host.addSublayer(focusRing) }
        focusRing.zPosition = 1000
        LoomCATransaction.commit()
    }

    public func routeGameKey(_ event: LoomInputEvent, down: Bool) {
        routeGameKey(LoomKeyEvent(event), down: down)
    }

    public func routeGameKey(_ event: LoomKeyEvent, down: Bool) {
        if down, event.key == .escape { releasePointerLock() }
        if plugins.contains(where: { down ? $0.routeKeyDown(self, event) : $0.routeKeyUp(self, event) }) { return }
        let name = LoomPlugins.keyName(event)
        if down {
            if focusTakesKey(name) { keyDown(event) }
            else { _ = handle("key", [.string(name), LoomView.keyModifiers(event.modifiers)]) }
        } else {
            _ = handle("keyUp", [.string(name)])
        }
    }

    #if !os(Windows)
    public override func keyUp(with event: LoomInputEvent) {
        if !plugins.isEmpty {
            let key = LoomKeyEvent(event)
            if plugins.contains(where: { $0.routeKeyUp(self, key) }) { return }
        }
        super.keyUp(with: event)
    }

    public override func keyDown(with event: LoomInputEvent) {
        if !handleKeyDown(LoomKeyEvent(event)) { super.keyDown(with: event) }
    }
    #endif

    func keyDown(_ event: LoomKeyEvent) {
        if handleKeyDown(event) { return }
        #if canImport(AppKit)
        if let native = event.nativeEvent { super.keyDown(with: native) }
        #endif
    }

    func handleKeyDown(_ event: LoomKeyEvent) -> Bool {
        if event.key == .escape { releasePointerLock() }
        if !plugins.isEmpty, plugins.contains(where: { $0.routeKeyDown(self, event) }) { return true }
        if routesKeys, let name = LoomView.keyName(event) ?? (routesShortcutKeys ? LoomView.shortcutKeyName(event) : nil), !focusTakesKey(name),
           handleTaking("key", [.string(name), LoomView.keyModifiers(event.modifiers)], directInput: routesShortcutKeys && !event.isRepeat) { return true }
        if focused == nil, layerScrollMotion.keyDown(event) { return true }
        switch event.key {
        case .tab?:
            moveFocus(forward: !event.modifiers.contains(.shift))
            return true
        case .space?, .return?:
            guard let e = focused else { return false }
            activate(e, directInput: !event.isRepeat)
            return true
        case .left?, .right?:
            guard let e = focused, e.kind == .slider else { return false }
            let step = sliderStep(e)
            setSlider(e, max(e.style.minValue, min(e.style.maxValue, e.style.value + (event.key == .right ? step : -step))))
            return true
        case .escape?:
            focus(nil)
            return true
        #if os(Windows)
        case .up?, .down?:
            guard let e = focused, e.kind == .slider else { return layerScrollMotion.keyDown(event) }
            let step = sliderStep(e)
            setSlider(e, max(e.style.minValue, min(e.style.maxValue, e.style.value + (event.key == .up ? step : -step))))
            return true
        #endif
        default:
            #if os(Windows)
            return layerScrollMotion.keyDown(event)
            #else
            return false
            #endif
        }
    }
}
