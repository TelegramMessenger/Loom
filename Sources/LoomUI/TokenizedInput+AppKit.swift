#if os(macOS)
import LoomPlatform

extension LoomTokenizedView: NSTextViewDelegate, NSViewToolTipOwner {
    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        titleCache.removeAll()
        applyStyle()
    }

    func configureInput() {
        input.focusRingType = .none
        input.backgroundColor = .clear
        input.drawsBackground = false
        input.isRichText = false
        input.allowsUndo = false
        input.isAutomaticTextCompletionEnabled = false
        input.isContinuousSpellCheckingEnabled = false
        input.isGrammarCheckingEnabled = false
        input.isAutomaticSpellingCorrectionEnabled = false
        input.isAutomaticTextReplacementEnabled = false
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        if #available(macOS 14.0, *) {
            input.inlinePredictionType = .no
        }
        if #available(macOS 15.0, *) {
            input.writingToolsBehavior = .none
        }
        input.textContainer?.maximumNumberOfLines = 1
        input.textContainer?.widthTracksTextView = true
        input.textContainer?.heightTracksTextView = false
        input.isHorizontallyResizable = false
        input.isVerticallyResizable = false
        input.delegate = self
        input.onResign = { [weak self] in self?.resigned() }
    }

    func setFocused(_ focused: Bool) {
        guard focused != isFocused else { return }
        isFocused = focused
        onFocus?(focused)
    }

    func updateToolTips() {
        removeAllToolTips()
        for t in tokenLayers where !t.removing && t.toolTip != nil {
            addToolTip(t.frame, owner: self, userData: nil)
        }
    }

    public func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        tokenLayers.first { !$0.removing && $0.frame.contains(point) }?.toolTip ?? ""
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged {
            let previous = titleCache
            titleCache.removeAll()
            let width = maxTokenWidth
            let scale = self.scale
            for layer in tokenLayers {
                let title = layer.token.title
                if titleCache[title] == nil, let index = previous.index(forKey: title), let minimum = previous[index].value.fittingWidth,
                   minimum <= width, previous[index].value.scale == scale, layer.title.contentsScale == scale,
                   previous[index].key.utf8.elementsEqual(title.utf8) {
                    titleCache[title] = previous[index].value
                } else {
                    renderToken(layer)
                }
            }
            layoutContainer(animated: false)
        }
    }

    public override func scrollWheel(with event: NSEvent) {
        guard contentHeight > bounds.height else {
            super.scrollWheel(with: event)
            return
        }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        scroll(to: bounds.minY - delta, animated: false)
    }

    public func textDidChange(_ notification: Notification) {
        textChanged()
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        perform(command: commandSelector)
    }

    @discardableResult
    public func perform(command: Selector) -> Bool {
        if command == #selector(NSResponder.insertNewline(_:)) { return true }
        guard input.selectedRange().location == 0 else { return false }
        if command == #selector(NSResponder.moveLeft(_:)) {
            if let index = selectedIndex {
                selectedIndex = max(index - 1, 0)
            } else if !tokens.isEmpty {
                selectedIndex = tokens.count - 1
            }
            return true
        }
        if command == #selector(NSResponder.moveRight(_:)), let index = selectedIndex {
            if index + 1 == tokens.count {
                selectedIndex = nil
                input.setSelectedRange(NSRange(location: (input.string as NSString).length, length: 0))
            } else {
                selectedIndex = index + 1
            }
            return true
        }
        if command == #selector(NSResponder.deleteBackward(_:)) {
            if let index = selectedIndex {
                removeTokens([tokens[index].id], animated: true)
                if index != tokens.count {
                    selectedIndex = min(index, tokens.count - 1)
                } else {
                    selectedIndex = nil
                    input.setSelectedRange(NSRange(location: (input.string as NSString).length, length: 0))
                }
                return true
            }
            if !tokens.isEmpty {
                selectedIndex = tokens.count - 1
                return true
            }
        }
        return false
    }

    public func focus() {
        window?.makeFirstResponder(input)
    }

    public override func becomeFirstResponder() -> Bool {
        window?.makeFirstResponder(input)
        return true
    }

    public override func mouseDown(with event: NSEvent) {
        pressed = hit(event)
        if pressed == nil, placeholder.opacity > 0, !placeholder.isHidden, placeholder.frame.contains(convert(event.locationInWindow, from: nil)) {
            focus()
        }
    }

    public override func mouseUp(with event: NSEvent) {
        defer { pressed = nil }
        guard let pressed, let now = hit(event), now.token === pressed.token else { return }
        if pressed.onClear, now.onClear {
            removeTokens([pressed.token.token.id], animated: true)
        } else {
            selectedIndex = tokens.firstIndex(of: pressed.token.token)
        }
    }

    public override func isAccessibilityElement() -> Bool { false }

    public override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        for child in accessibilityChildren()?.reversed() ?? [] {
            if let view = child as? NSView, view.accessibilityFrame().contains(point) { return view }
            if let token = child as? NSAccessibilityElement, token.accessibilityFrame().contains(point) { return token }
        }
        return self
    }

    public override func accessibilityChildren() -> [Any]? {
        var children: [Any] = tokenLayers.filter { !$0.removing }.map { t in
            let e = NSAccessibilityElement()
            e.setAccessibilityRole(.button)
            e.setAccessibilityLabel(t.token.title)
            e.setAccessibilityParent(self)
            e.setAccessibilityFrameInParentSpace(t.frame)
            e.setAccessibilitySelected(t.isSelected)
            return e
        }
        children.append(input)
        return children
    }

    func styleInput() {
        input.font = style.inputFont
        input.textColor = style.textColor
        input.insertionPointColor = style.textColor
        input.setAccessibilityLabel(style.placeholder)
        input.setAccessibilityPlaceholderValue(style.placeholder)
    }
}
#endif
