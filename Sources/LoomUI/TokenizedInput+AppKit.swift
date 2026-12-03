#if os(macOS)
import LoomPlatform

public final class LoomTokenizedView: NSView, NSTextViewDelegate, NSViewToolTipOwner {
    public var style: Style {
        didSet { applyStyle() }
    }

    public internal(set) var tokens: [LoomInputToken] = []
    public internal(set) var isFocused = false
    public var isInputFocused: Bool { isFocused }
    public var onTokens: (([LoomInputToken]) -> Void)?
    public var onText: ((String) -> Void)?
    public var onHeight: ((CGFloat, Bool) -> Void)?
    public var onFocus: ((Bool) -> Void)?

    let container = CALayer()
    let placeholder = CALayer()
    let placeholderText = CALayer()
    var knob: CALayer?
    let input: LoomSearchInput
    var tokenLayers: [TokenLayer] = []
    var failed: Set<Int64> = []
    var contentHeight: CGFloat = 30
    var clearSize = CGSize.zero
    var titleCache: [String: TitleRaster] = [:]
    var selectedIndex: Int? {
        didSet { if selectedIndex != oldValue { paintTokens() } }
    }
    var appliedHeight: CGFloat?
    var shownBounds: CGRect?
    var pressed: (token: TokenLayer, onClear: Bool)?

    public init(frame: CGRect, style: Style) {
        self.style = style
        if #available(macOS 13.0, *) {
            input = LoomSearchInput(usingTextLayoutManager: false)
        } else {
            input = LoomSearchInput(frame: .zero)
        }
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        installLayers()
        configureInput()
        addSubview(input)
        applyStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        titleCache.removeAll()
        applyStyle()
    }

    private func configureInput() {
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

    func styleInput() {
        input.font = style.inputFont
        input.textColor = style.textColor
        input.insertionPointColor = style.textColor
        input.setAccessibilityLabel(style.placeholder)
        input.setAccessibilityPlaceholderValue(style.placeholder)
    }

    func setFocused(_ focused: Bool) {
        guard focused != isFocused else { return }
        isFocused = focused
        onFocus?(focused)
    }

    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func signalFailure() {
        NSSound.beep()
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
        if widthChanged { relayoutTitles() }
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
        switch command {
        case #selector(NSResponder.insertNewline(_:)): return handle(.insertNewline)
        case #selector(NSResponder.moveLeft(_:)): return handle(.moveLeft)
        case #selector(NSResponder.moveRight(_:)): return handle(.moveRight)
        case #selector(NSResponder.deleteBackward(_:)): return handle(.deleteBackward)
        default: return false
        }
    }

    public func focus() {
        window?.makeFirstResponder(input)
    }

    public override func becomeFirstResponder() -> Bool {
        window?.makeFirstResponder(input)
        return true
    }

    public override func mouseDown(with event: NSEvent) {
        press(at: convert(event.locationInWindow, from: nil))
    }

    public override func mouseUp(with event: NSEvent) {
        release(at: convert(event.locationInWindow, from: nil))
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
}
#endif
