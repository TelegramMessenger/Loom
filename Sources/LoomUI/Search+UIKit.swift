#if os(iOS)
import LoomPlatform

public final class LoomSearchView: UIView, UITextFieldDelegate {
    public internal(set) var state: State = .none
    public var onState: ((State, String?, Bool) -> Void)?
    public var onText: ((String) -> Void)?
    public var onResponder: ((Bool) -> Void)?
    public var onSnapshot: ((Snapshot) -> Void)?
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

    let holder = CALayer()
    let icon = CALayer()
    let placeholder = CALayer()
    let clear = CALayer()
    let spinner = CALayer()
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
        isAccessibilityElement = true
        accessibilityTraits = .searchField
        installLayers()
    }

    required init?(coder: NSCoder) {
        nil
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.displayScale != traitCollection.displayScale { applyStyle() }
    }

    var scale: CGFloat { window?.backingScaleFactor ?? UIScreen.main.scale }

    func styleInput() {
        input?.textColor = style.textColor
        input?.tintColor = style.textColor
        accessibilityLabel = style.placeholder
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layoutParts(animated: false)
    }

    func layoutInput() {
        guard let input else { return }
        let frame = inputFrame
        let target = CGRect(x: frame.minX, y: holderFrame(state).minY, width: frame.width, height: frame.height)
        if input.frame != target { input.frame = target }
    }

    func makeInput() -> LoomSearchInput {
        if let input { return input }
        let made = LoomSearchInput(frame: inputFrame)
        made.font = style.font
        made.textColor = style.textColor
        made.tintColor = style.textColor
        made.returnKeyType = .search
        made.delegate = self
        made.addAction(UIAction { [weak self] _ in self?.inputChanged() }, for: .editingChanged)
        made.onBecome = { [weak self] in self?.inputBecame() }
        made.onResign = { [weak self] in self?.inputResigned() }
        made.onKey = { [weak self] key, modifiers in
            guard let self, key == .keyboardEscape, LoomSearchInput.isPlain(modifiers) else { return false }
            self.setString("")
            self.focus()
            return true
        }
        made.isHidden = state != .focus
        addSubview(made)
        input = made
        layoutInput()
        return made
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil, input == nil { _ = makeInput() }
    }

    func presentInput() {
        let input = makeInput()
        if input.isHidden { input.isHidden = false }
        if !becoming { input.becomeFirstResponder() }
    }

    func dismissInput() {
        guard let input else { return }
        if input.isFirstResponder { input.resignFirstResponder() }
        input.isHidden = true
        if !input.string.isEmpty { input.string = "" }
    }

    public func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        LoomSearchView.accepts(string, in: range, of: textField.text ?? "")
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return false
    }

    public func textFieldDidBeginEditing(_ textField: UITextField) {
        change(state: .focus, animated: true)
    }

    public func textFieldDidEndEditing(_ textField: UITextField) {
        if isEmpty { change(state: .none, animated: true) }
    }

    public override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil, isEmpty { change(state: .none, animated: false) }
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        press(at: touch.location(in: self))
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        release(at: touch.location(in: self))
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressedClear = false
    }

    public override var accessibilityValue: String? {
        get { query }
        set { super.accessibilityValue = newValue }
    }

    public override func accessibilityActivate() -> Bool {
        if state == .focus { presentInput() } else { change(state: .focus, animated: true) }
        return true
    }
}

final class LoomSearchInput: UITextField {
    static let padding: CGFloat = 5

    var onBecome: (() -> Void)?
    var onResign: (() -> Void)?
    var onKey: ((UIKeyboardHIDUsage, UIKeyModifierFlags) -> Bool)?
    var onDeleteBackward: (() -> Bool)?
    private var handledPresses: Set<UIPress> = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        borderStyle = .none
        backgroundColor = .clear
        autocapitalizationType = .none
        autocorrectionType = .no
        spellCheckingType = .no
        smartQuotesType = .no
        smartDashesType = .no
        if #available(iOS 17.0, *) {
            inlinePredictionType = .no
        }
        if #available(iOS 18.0, *) {
            writingToolsBehavior = .none
        }
    }

    required init?(coder: NSCoder) {
        nil
    }

    static func isPlain(_ modifiers: UIKeyModifierFlags) -> Bool {
        modifiers.isDisjoint(with: [.shift, .control, .alternate, .command])
    }

    var string: String {
        get { text ?? "" }
        set { text = newValue }
    }

    func selectedRange() -> NSRange {
        guard let range = selectedTextRange else { return NSRange(location: 0, length: 0) }
        return NSRange(location: offset(from: beginningOfDocument, to: range.start), length: offset(from: range.start, to: range.end))
    }

    func setSelectedRange(_ range: NSRange) {
        guard let start = position(from: beginningOfDocument, offset: range.location), let end = position(from: start, offset: range.length) else { return }
        selectedTextRange = textRange(from: start, to: end)
    }

    override func textRect(forBounds bounds: CGRect) -> CGRect {
        bounds.insetBy(dx: LoomSearchInput.padding, dy: 0)
    }

    override func editingRect(forBounds bounds: CGRect) -> CGRect {
        textRect(forBounds: bounds)
    }

    @discardableResult
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onBecome?() }
        return became
    }

    @discardableResult
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onResign?() }
        return resigned
    }

    override func deleteBackward() {
        if onDeleteBackward?() == true { return }
        super.deleteBackward()
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let handled = presses.filter { press in
            guard let key = press.key, let onKey else { return false }
            return onKey(key.keyCode, key.modifierFlags)
        }
        handledPresses.formUnion(handled)
        let unhandled = presses.subtracting(handled)
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = presses.subtracting(handledPresses)
        if !unhandled.isEmpty { super.pressesChanged(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = released(presses)
        if !unhandled.isEmpty { super.pressesEnded(unhandled, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = released(presses)
        if !unhandled.isEmpty { super.pressesCancelled(unhandled, with: event) }
    }

    private func released(_ presses: Set<UIPress>) -> Set<UIPress> {
        let handled = presses.intersection(handledPresses)
        handledPresses.subtract(handled)
        return presses.subtracting(handled)
    }
}
#endif
