#if os(Windows)
import Foundation
import LoomPlatform
import LoomGeometry

public final class LoomSearchView: LoomPlatformView, LoomFieldOwner {
    public internal(set) var state: State = .none
    public var onState: ((State, String?, Bool) -> Void)?
    public var onText: ((String) -> Void)?
    public var onResponder: ((Bool) -> Void)?
    public var onSnapshot: ((Snapshot) -> Void)?
    public var onScroll: ((LoomInputEvent) -> Void)?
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

    let inset: CGFloat = 10
    let leftInset: CGFloat = 10
    let iconSize = CGSize(width: 20, height: 20)

    let holder = LoomCALayer()
    let icon = LoomCALayer()
    let placeholder = LoomCALayer()
    let clear = LoomCALayer()
    let spinner = LoomCALayer()
    let spinnerSize = CGSize(width: 18, height: 18)
    private(set) var input: LoomFieldView?
    var scroll: LoomFieldView? { input }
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
        layer?.loomContinuousCorners = true
        for part in [holder, icon, placeholder, clear, spinner] {
            part.actions = LoomSearchView.noActions
            part.anchorPoint = .zero
            part.edgeAntialiasingMask = []
            part.masksToBounds = true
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

    public required init?(coder: NSCoder) { nil }

    var scale: CGFloat { window?.backingScaleFactor ?? layer?.contentsScale ?? 1 }

    var spinnerColor: LoomCGColor { style.textColor.cgColor }

    func styleInput() {
        input?.font = style.font
        input?.textColor = style.textColor
    }

    func layoutInput() {
        guard let input else { return }
        var frame = inputFrame.insetBy(dx: 2, dy: 0).offsetBy(dx: 2, dy: 0)
        guard !frame.isNull else { return }
        let line = ceil(style.font.ascent + style.font.descent)
        let baseline = holder.frame.minY + placeholder.frame.minY + Self.baseline(style.font)
        frame.origin.y = baseline - ceil(style.font.ascent) - (frame.height - line) / 2
        if input.frame != frame { input.frame = frame }
    }

    func makeInput() -> LoomFieldView {
        if let input { return input }
        let made = LoomFieldView(frame: .zero)
        made.owner = self
        made.refusesBlankStart = true
        made.isHidden = state != .focus
        input = made
        styleInput()
        addSubview(made)
        layoutInput()
        return made
    }

    public override func layout() {
        super.layout()
        layoutParts(animated: false)
    }

    public override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(newSize)
        layoutParts(animated: false)
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        applyStyle()
    }

    public override func viewWillMove(toWindow newWindow: LoomCoreWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil, isEmpty { change(state: .none, animated: false) }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, input == nil { _ = makeInput() }
    }

    public override func mouseDownCanMoveWindow(at point: CGPoint) -> Bool { false }

    private var clearTarget: CGRect { clear.frame.insetBy(dx: -4, dy: -4) }

    public override func mouseDown(with event: LoomInputEvent) {
        pressedClear = showsText && !showsSpinner && clearTarget.contains(convert(event.locationInWindow, from: nil))
    }

    public override func mouseDragged(with event: LoomInputEvent) {}

    public override func mouseUp(with event: LoomInputEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let cancels = showsSpinner && spinner.frame.contains(point) || pressedClear && clearTarget.contains(point)
        pressedClear = false
        guard bounds.contains(point) else { return }
        if cancels {
            cancelSearch()
        } else if state == .focus {
            window?.makeFirstResponder(makeInput())
        } else {
            change(state: .focus, animated: true)
        }
    }

    public override func scrollWheel(with event: LoomInputEvent) {
        if let onScroll { onScroll(event) } else { super.scrollWheel(with: event) }
    }

    func fieldFocusChanged(_ field: LoomFieldView) {
        hostPage?.fieldFocusChanged(field)
        guard field.isEditing != isResponder else { return }
        isResponder = field.isEditing
        onResponder?(isResponder)
        if isResponder, state != .focus {
            becoming = true
            change(state: .focus, animated: true)
            becoming = false
        } else if !isResponder, isEmpty, state == .focus, !lock {
            change(state: .none, animated: true)
        }
        report()
    }

    func fieldChanged(_ field: LoomFieldView) {
        queryChanged()
    }

    func fieldSubmitted(_ field: LoomFieldView, _ event: LoomInputEvent) {}

    func field(_ field: LoomFieldView, takes name: String, _ event: LoomInputEvent) -> Bool {
        if hostPage?.field(field, takes: name, event) == true { return true }
        guard name == "escape" else { return false }
        setString("")
        change(state: .none, animated: true)
        return true
    }

    func fieldPastes(_ text: String) -> Bool { hostPage?.fieldPastes(text) ?? false }

    func accessibilityTextChanged(_ field: LoomFieldView, _ change: LoomAccessibleTextChange) {
        hostPage?.accessibilityTextChanged(field, change)
    }
}
#endif
