#if os(macOS)
import LoomPlatform

public final class LoomSearchView: NSView, NSTextViewDelegate {
    public internal(set) var state: State = .none
    public var onState: ((State, String?, Bool) -> Void)?
    public var onText: ((String) -> Void)?
    public var onResponder: ((Bool) -> Void)?
    public var onSnapshot: ((Snapshot) -> Void)?
    public var onScroll: ((NSEvent) -> Void)?
    public var onCommand: ((Selector) -> Bool)?
    public internal(set) var snapshot = Snapshot(state: .none, query: "", responder: false)

    public var isLoading = false {
        didSet { if isLoading != oldValue { updateLoading() } }
    }

    public internal(set) var isResponder = false
    public var isLeftOriented = false {
        didSet { if isLeftOriented != oldValue { layoutParts(animated: false) } }
    }

    public var style: Style {
        didSet { applyStyle() }
    }

    public var textInput: NSTextView { makeInput() }

    let inset: CGFloat = 10
    let leftInset: CGFloat = 10
    let iconSize = NSSize(width: 20, height: 20)

    let holder = CALayer()
    let icon = CALayer()
    let placeholder = CALayer()
    let clear = CALayer()
    let spinner = CALayer()
    let spinnerSize = NSSize(width: 18, height: 18)
    private(set) var scroll: NSClipView?
    private(set) var input: LoomSearchInput?
    var placeholderSize = NSSize.zero
    var clearSize = NSSize.zero
    var lock = false
    var becoming = false
    var pressedClear = false

    public init(frame: NSRect, style: Style) {
        self.style = style
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.loomContinuousCorners = true
        for l in [holder, icon, placeholder, clear, spinner] {
            l.actions = LoomSearchView.noActions
            l.anchorPoint = .zero
            l.edgeAntialiasingMask = []
            l.masksToBounds = true
        }
        holder.addSublayer(placeholder)
        holder.addSublayer(icon)
        layer?.addSublayer(holder)
        layer?.addSublayer(clear)
        layer?.addSublayer(spinner)
        spinner.isHidden = true
        clear.isHidden = true
        clear.opacity = 0
        applyStyle()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyStyle()
    }

    var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    var spinnerKey: SpinnerLayer.SpinnerKey?

    public override func layout() {
        super.layout()
        layoutParts(animated: false)
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutParts(animated: false)
    }

    func layoutInput() {
        if let scroll, let input {
            let frame = inputFrame
            if scroll.frame != frame { scroll.frame = frame }
            let used = usedSize(input)
            let target = NSRect(x: 0, y: 0, width: max(used.width + 10, frame.width), height: used.height)
            if input.frame != target { input.frame = target }
        }
    }

    private var measured: (string: String, size: NSSize)?

    private func usedSize(_ input: NSTextView) -> NSSize {
        let string = input.string
        if let measured, measured.string == string { return measured.size }
        let size = input.textStorage?.size() ?? .zero
        measured = (string, size)
        return size
    }

    func makeInput() -> NSTextView {
        if let input { return input }
        let made = LoomSearchView.makeField(frame: inputFrame, font: style.font)
        made.input.textColor = style.textColor
        made.input.insertionPointColor = style.textColor
        made.input.delegate = self
        made.input.onBecome = { [weak self] in
            guard let self, !self.isResponder else { return }
            self.isResponder = true
            self.onResponder?(true)
            if self.state != .focus {
                self.becoming = true
                self.change(state: .focus, animated: true)
                self.becoming = false
            }
            self.report()
        }
        made.input.onResign = { [weak self] in
            guard let self, self.isResponder else { return }
            self.isResponder = false
            self.onResponder?(false)
            if self.isEmpty, self.state == .focus, !self.lock {
                self.change(state: .none, animated: true)
            }
            self.report()
        }
        made.input.setAccessibilityLabel(style.placeholder)
        made.input.setAccessibilityPlaceholderValue(style.placeholder)
        made.scroll.isHidden = state != .focus
        addSubview(made.scroll)
        scroll = made.scroll
        input = made.input
        layoutInput()
        return made.input
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, input == nil { _ = makeInput() }
    }

    private static func makeField(frame: NSRect, font: NSFont) -> (scroll: NSClipView, input: LoomSearchInput) {
        let scroll = NSClipView(frame: frame)
        scroll.drawsBackground = false
        let input: LoomSearchInput
        if #available(macOS 13.0, *) {
            input = LoomSearchInput(usingTextLayoutManager: false)
            input.frame = NSRect(origin: .zero, size: scroll.frame.size)
        } else {
            input = LoomSearchInput(frame: NSRect(origin: .zero, size: scroll.frame.size))
        }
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
        input.font = font
        scroll.documentView = input
        return (scroll, input)
    }

    public func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if let r = replacementString, r.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, affectedCharRange.location == 0, affectedCharRange.length == 0, textView.string.isEmpty {
            return false
        }
        return replacementString != "\n"
    }

    public func textDidChange(_ notification: Notification) {
        guard let input else { return }
        let trimmed = input.string.trimmingCharacters(in: CharacterSet(charactersIn: "\n\r"))
        if trimmed != input.string {
            setString(trimmed)
            return
        }
        onText?(trimmed.trimmingCharacters(in: .whitespacesAndNewlines))
        report()
        let hidden = !input.string.isEmpty
        if placeholder.isHidden != hidden { placeholder.isHidden = hidden }
        if state == .none {
            showUnfocusedText()
        } else {
            layoutInput()
        }
    }

    var showsText: Bool { state == .focus || !isEmpty }

    private func showUnfocusedText() {
        let shown = !isEmpty
        if scroll?.isHidden != !shown { scroll?.isHidden = !shown }
        clear.opacity = shown ? 1 : 0
        updateLoading()
        layoutParts(animated: false)
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if let onCommand, onCommand(commandSelector) {
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            setString("")
            focus()
            return true
        }
        return false
    }

    public func textDidBeginEditing(_ notification: Notification) {
        change(state: .focus, animated: true)
    }

    public func textDidEndEditing(_ notification: Notification) {
        if isEmpty { change(state: .none, animated: true) }
    }

    public override func scrollWheel(with event: NSEvent) {
        if let onScroll { onScroll(event) } else { super.scrollWheel(with: event) }
    }

    public override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, isEmpty { change(state: .none, animated: false) }
    }

    public override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        pressedClear = showsText && !showsSpinner && clear.frame.insetBy(dx: -4, dy: -4).contains(p)
    }

    public override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard bounds.contains(p) else { return }
        if showsSpinner, spinner.frame.contains(p) {
            cancelSearch()
        } else if pressedClear, clear.frame.insetBy(dx: -4, dy: -4).contains(p) {
            cancelSearch()
        } else {
            change(state: .focus, animated: true)
        }
        pressedClear = false
    }

    public override func isAccessibilityElement() -> Bool { true }
    public override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    public override func accessibilitySubrole() -> NSAccessibility.Subrole? { .searchField }
    public override func accessibilityLabel() -> String? { style.placeholder }
}

final class LoomSearchInput: NSTextView {
    var onBecome: (() -> Void)?
    var onResign: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onBecome?() }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onResign?() }
        return resigned
    }
}
#endif
