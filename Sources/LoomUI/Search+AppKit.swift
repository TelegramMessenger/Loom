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

    let holder = CALayer()
    let icon = CALayer()
    let placeholder = CALayer()
    let clear = CALayer()
    let spinner = CALayer()
    private(set) var scroll: NSClipView?
    private(set) var input: LoomSearchInput?
    var placeholderSize = CGSize.zero
    var clearSize = CGSize.zero
    var lock = false
    var becoming = false
    var pressedClear = false
    var spinnerKey: SpinnerLayer.SpinnerKey?

    public init(frame: CGRect, style: Style) {
        self.style = style
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        installLayers()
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

    var backingLayer: CALayer? { layer }

    func styleInput() {
        input?.textColor = style.textColor
        input?.insertionPointColor = style.textColor
    }

    public override func layout() {
        super.layout()
        layoutParts(animated: false)
    }

    public override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(newSize)
        layoutParts(animated: false)
    }

    func layoutInput() {
        if let scroll, let input {
            let frame = inputFrame
            if scroll.frame != frame { scroll.frame = frame }
            let used = usedSize(input)
            let target = CGRect(x: 0, y: 0, width: max(used.width + 10, frame.width), height: used.height)
            if input.frame != target { input.frame = target }
        }
    }

    private var measured: (string: String, size: CGSize)?

    private func usedSize(_ input: NSTextView) -> CGSize {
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
        made.input.onBecome = { [weak self] in self?.inputBecame() }
        made.input.onResign = { [weak self] in self?.inputResigned() }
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

    private static func makeField(frame: CGRect, font: LoomFont) -> (scroll: NSClipView, input: LoomSearchInput) {
        let scroll = NSClipView(frame: frame)
        scroll.drawsBackground = false
        let input: LoomSearchInput
        if #available(macOS 13.0, *) {
            input = LoomSearchInput(usingTextLayoutManager: false)
            input.frame = CGRect(origin: .zero, size: scroll.frame.size)
        } else {
            input = LoomSearchInput(frame: CGRect(origin: .zero, size: scroll.frame.size))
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

    func presentInput() {
        let input = makeInput()
        if scroll?.isHidden == true { scroll?.isHidden = false }
        if !becoming { window?.makeFirstResponder(input) }
    }

    func dismissInput() {
        if let input, window?.firstResponder === input { window?.makeFirstResponder(nil) }
        scroll?.isHidden = true
        if let input, !input.string.isEmpty { input.string = "" }
    }

    public func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        LoomSearchView.accepts(replacementString, in: affectedCharRange, of: textView.string)
    }

    public func textDidChange(_ notification: Notification) {
        inputChanged()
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
        press(at: convert(event.locationInWindow, from: nil))
    }

    public override func mouseUp(with event: NSEvent) {
        release(at: convert(event.locationInWindow, from: nil))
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

extension LoomSearchInput {
    var isFirstResponder: Bool { window?.firstResponder === self }
}

extension LoomColor {
    var inSRGB: LoomColor { usingColorSpace(.sRGB) ?? self }
}
#endif
