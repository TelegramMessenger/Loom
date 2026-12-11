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

    var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    static func makeInput() -> LoomSearchInput {
        if #available(macOS 13.0, *) { return LoomSearchInput(usingTextLayoutManager: false) }
        return LoomSearchInput(frame: .zero)
    }

    static func lightened(_ color: NSColor) -> CGColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        (color.usingColorSpace(.sRGB) ?? color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return NSColor(red: min(r + 0.1, 1), green: min(g + 0.1, 1), blue: min(b + 0.1, 1), alpha: a).cgColor
    }

    func inputFrame(in slot: CGRect) -> CGRect { slot }

    func tokensChanged() {}

    func selectionMoved() {}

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

    func updateToolTips() {
        removeAllToolTips()
        for t in tokenLayers where !t.removing && t.toolTip != nil {
            addToolTip(t.frame, owner: self, userData: nil)
        }
    }

    public func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: CGPoint, userData data: UnsafeMutableRawPointer?) -> String {
        tokenLayers.first { !$0.removing && $0.frame.contains(point) }?.toolTip ?? ""
    }

    public override func setFrameSize(_ newSize: CGSize) {
        let widthChanged = newSize.width != frame.width
        super.setFrameSize(newSize)
        if widthChanged { fitTitles() }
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
        switch command {
        case #selector(NSResponder.moveLeft(_:)): return take(.left)
        case #selector(NSResponder.moveRight(_:)): return take(.right)
        case #selector(NSResponder.deleteBackward(_:)): return take(.delete)
        default: return false
        }
    }

    func moveCaretToEnd() {
        input.setSelectedRange(NSRange(location: (input.string as NSString).length, length: 0))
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

    public override func accessibilityHitTest(_ point: CGPoint) -> Any? {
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
