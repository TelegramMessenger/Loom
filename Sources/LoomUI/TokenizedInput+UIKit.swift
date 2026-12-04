#if os(iOS)
import LoomPlatform

public final class LoomTokenizedView: UIView, UITextFieldDelegate, UIToolTipInteractionDelegate, LoomDragTracking {
    public var style: Style {
        didSet { applyStyle() }
    }

    public internal(set) var tokens: [LoomInputToken] = []
    public internal(set) var isInputFocused = false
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
    private let scrollPan = UIPanGestureRecognizer()
    private let toolTips = UIToolTipInteraction()
    private var tokenElements: [TokenElement] = []
    private var laidWidth: CGFloat

    public init(frame: CGRect, style: Style) {
        self.style = style
        input = LoomSearchInput(frame: .zero)
        laidWidth = frame.width
        super.init(frame: frame)
        installLayers()
        configureInput()
        addSubview(input)
        scrollPan.addTarget(self, action: #selector(scrolled(_:)))
        addGestureRecognizer(scrollPan)
        toolTips.delegate = self
        toolTips.isEnabled = false
        addInteraction(toolTips)
        applyStyle()
    }

    required init?(coder: NSCoder) {
        nil
    }

    var scale: CGFloat { window?.backingScaleFactor ?? UIScreen.main.scale }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard previousTraitCollection?.displayScale != traitCollection.displayScale else { return }
        titleCache.removeAll()
        applyStyle()
    }

    private func configureInput() {
        input.delegate = self
        input.addAction(UIAction { [weak self] _ in self?.textChanged() }, for: .editingChanged)
        input.onResign = { [weak self] in self?.resigned() }
        input.onDeleteBackward = { [weak self] in self?.handle(.deleteBackward) ?? false }
        input.onKey = { [weak self] key, modifiers in self?.handle(key: key, modifiers: modifiers) ?? false }
    }

    func styleInput() {
        input.font = style.inputFont
        input.textColor = style.textColor
        input.tintColor = style.textColor
        input.accessibilityLabel = style.placeholder
    }

    func setFocused(_ focused: Bool) {
        guard focused != isInputFocused else { return }
        isInputFocused = focused
        onFocus?(focused)
    }

    static var reducesMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    func signalFailure() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }

    func updateToolTips() {
        toolTips.isEnabled = tokenLayers.contains { !$0.removing && $0.toolTip != nil }
    }

    public func toolTipInteraction(_ interaction: UIToolTipInteraction, configurationAt point: CGPoint) -> UIToolTipConfiguration? {
        guard let t = tokenLayers.first(where: { !$0.removing && $0.frame.contains(point) }), let toolTip = t.toolTip else { return nil }
        return UIToolTipConfiguration(toolTip: toolTip, in: t.frame)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width != laidWidth else { return }
        laidWidth = bounds.width
        relayoutTitles()
    }

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === scrollPan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        return scrollsTokens
    }

    private var scrollsTokens: Bool { contentHeight > bounds.height }

    func tracksDrag(at point: CGPoint) -> Bool {
        scrollsTokens
    }

    @objc private func scrolled(_ pan: UIPanGestureRecognizer) {
        let delta = pan.translation(in: nil).y
        pan.setTranslation(.zero, in: nil)
        scroll(to: bounds.minY - delta, animated: false)
    }

    private func handle(key: UIKeyboardHIDUsage, modifiers: UIKeyModifierFlags) -> Bool {
        guard LoomSearchInput.isPlain(modifiers) else { return false }
        switch key {
        case .keyboardLeftArrow: return handle(.moveLeft)
        case .keyboardRightArrow: return handle(.moveRight)
        default: return false
        }
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        !handle(.insertNewline)
    }

    public func focus() {
        input.becomeFirstResponder()
    }

    public override func becomeFirstResponder() -> Bool {
        input.becomeFirstResponder()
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
        pressed = nil
    }

    public override var accessibilityElements: [Any]? {
        get {
            let cached = tokenElements
            tokenElements = tokenLayers.filter { !$0.removing }.map { t in
                cached.first { $0.layer === t } ?? TokenElement(layer: t, container: self)
            }
            return (tokenElements as [Any]) + [input]
        }
        set { super.accessibilityElements = newValue }
    }

    private final class TokenElement: UIAccessibilityElement {
        let layer: TokenLayer

        init(layer: TokenLayer, container: LoomTokenizedView) {
            self.layer = layer
            super.init(accessibilityContainer: container)
        }

        override var accessibilityLabel: String? {
            get { layer.token.title }
            set { super.accessibilityLabel = newValue }
        }

        override var accessibilityTraits: UIAccessibilityTraits {
            get { layer.isSelected ? [.button, .selected] : .button }
            set { super.accessibilityTraits = newValue }
        }

        override var accessibilityFrame: CGRect {
            get {
                guard let view = accessibilityContainer as? UIView else { return .zero }
                return UIAccessibility.convertToScreenCoordinates(view.layer.convert(layer.frame, from: layer.superlayer), in: view)
            }
            set { super.accessibilityFrame = newValue }
        }
    }
}
#endif
