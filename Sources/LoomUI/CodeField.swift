import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomView {
    public var focusesCodeField: Bool {
        guard let field = window?.firstResponder as? LoomCodeFieldView else { return false }
        return field.isDescendant(of: self)
    }

    var codeFieldDigitName: String {
        let key = "VoiceOver.Common.DigitOf"
        let s = runtime.environment?.localized(key) ?? key
        return s == key ? "Digit %d of %d" : s
    }
}

final class LoomCodeFieldControl: LoomSecretInput {
    let field: LoomCodeFieldView
    private let changed: (Value) -> Void
    var onSubmit: ((String) -> Void)?

    var view: LoomPlatformView { field }
    var responder: LoomResponder? { field }

    init(_ element: Element, theme: LoomTheme, digitName: String, changed: @escaping (Value) -> Void) {
        self.changed = changed
        field = LoomCodeFieldView(style: LoomCodeFieldControl.style(theme), digitName: digitName)
        field.onEdit = { [weak self] code, kind in
            self?.changed(.record(["code": .string(code), "kind": .string(kind)]))
        }
        field.onSubmit = { [weak self] code in
            self?.onSubmit?(code)
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let style = LoomCodeFieldControl.style(theme)
        if style != field.style { field.style = style }
        field.label = element.style.accessibilityLabel
        #if os(Windows)
        field.isSecret = !element.style.secretField.isEmpty
        #endif
        let code = element.style.secretField.isEmpty ? element.style.text : field.code
        field.configure(count: max(1, element.style.columns), locked: element.style.disabled, code: code, animated: animated)
    }

    var secretText: String { field.code }

    func setSecretText(_ text: String) {
        field.configure(count: field.digits.count, locked: field.locked, code: text, animated: true)
    }

    func submitSecretText() {
        field.invoke()
    }

    func shake() {
        field.shakeWhole()
        LoomSound.beep()
    }

    func shake(silent: Bool) {
        if silent { field.focusAndShakeEmpty() } else { shake() }
    }

    static func style(_ theme: LoomTheme) -> LoomCodeFieldView.Style {
        LoomCodeFieldView.Style(text: theme.color(nil, default: "text"), locked: theme.color(nil, default: "secondary"), fill: theme.color(nil, default: "surface"), accent: theme.color(nil, default: "accent"))
    }
}

public final class LoomCodeFieldView: LoomPlatformView {
    public struct Style: Equatable {
        public var text: LoomCGColor
        public var locked: LoomCGColor
        public var fill: LoomCGColor
        public var accent: LoomCGColor
    }

    static let cell: CGFloat = 40
    static let gap: CGFloat = 8
    static let inset: CGFloat = 10
    static let font: LoomFont = {
        if #available(macOS 10.15, *) { return .monospacedSystemFont(ofSize: 24, weight: .medium) }
        return LoomFont(name: "Menlo-Regular", size: 24) ?? .systemFont(ofSize: 24)
    }()

    var style: Style { didSet { restyle() } }
    let digitName: String
    var label = ""
    var onEdit: ((String, String) -> Void)?
    var onSubmit: ((String) -> Void)?

    private(set) var digits: [Int?] = []
    var focusedCell: Int?
    private(set) var locked = false
    var cells: [LoomCALayer] = []
    private var texts: [LoomTimeTextLayer?] = []
    var axCells: [LoomCodeCellElement] = []

    init(style: Style, digitName: String) {
        self.style = style
        self.digitName = digitName
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public var code: String { digits.compactMap { $0 }.map(String.init).joined() }
    var isComplete: Bool { !digits.isEmpty && digits.allSatisfy { $0 != nil } }
    #if os(Windows)
    var isFocused = false
    #else
    private var isFocused: Bool { window?.firstResponder === self }
    #endif
    var firstEmpty: Int? { digits.firstIndex { $0 == nil } }
    private var scale: CGFloat { window?.backingScaleFactor ?? layer?.contentsScale ?? 2 }

    func configure(count: Int, locked: Bool, code: String, animated: Bool) {
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        if count != digits.count {
            rebuild(count)
            layoutCells()
        }
        if locked != self.locked {
            self.locked = locked
            restyle()
        }
        if code != self.code { apply(code: code, animated: animated) }
        LoomCATransaction.commit()
    }

    private func rebuild(_ count: Int) {
        while cells.count > count {
            cells.removeLast().removeFromSuperlayer()
            texts.removeLast()
        }
        while cells.count < count {
            let cell = LoomCALayer()
            cell.anchorPoint = .zero
            cell.cornerRadius = 10
            if #available(macOS 10.15, *) { cell.cornerCurve = .continuous }
            cell.masksToBounds = true
            cell.borderWidth = 1
            cell.delegate = LoomActionlessDelegate.shared
            layer?.addSublayer(cell)
            cells.append(cell)
            texts.append(nil)
        }
        digits = Array(digits.prefix(count)) + Array(repeating: nil, count: max(0, count - digits.count))
        if let f = focusedCell, f >= count { focusedCell = count - 1 }
        axCells = (0..<count).map { LoomCodeCellElement(field: self, index: $0) }
        restyle()
        needsLayout = true
    }

    private func apply(code: String, animated: Bool) {
        let incoming = code.compactMap { $0.wholeNumberValue }
        for i in digits.indices {
            set(i, i < incoming.count ? incoming[i] : nil, animated: animated)
        }
        if focusedCell != nil { focusedCell = firstEmpty ?? digits.count - 1 }
        restyle()
    }

    func restyle() {
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        let focused = isFocused && !locked ? focusedCell : nil
        for (i, cell) in cells.enumerated() {
            cell.backgroundColor = style.fill
            cell.borderColor = focused == i ? style.accent : LoomCGColor.clear
            if let t = texts[i], let d = digits[i] {
                t.configure(string: "\(d)", color: locked ? style.locked : style.text, fill: nil, scale: scale)
            }
        }
        LoomCATransaction.commit()
    }

    private var origin: CGPoint {
        let n = CGFloat(cells.count)
        let width = n * LoomCodeFieldView.cell + max(0, n - 1) * LoomCodeFieldView.gap + LoomCodeFieldView.inset * 2
        return CGPoint(x: ((bounds.width - width) / 2).rounded() + LoomCodeFieldView.inset, y: ((bounds.height - LoomCodeFieldView.cell) / 2).rounded())
    }

    func cellFrame(_ i: Int) -> CGRect {
        let o = origin
        return CGRect(x: o.x + CGFloat(i) * (LoomCodeFieldView.cell + LoomCodeFieldView.gap), y: o.y, width: LoomCodeFieldView.cell, height: LoomCodeFieldView.cell)
    }

    private func textFrame(_ t: LoomTimeTextLayer) -> CGRect {
        let size = t.measure()
        return CGRect(x: ((LoomCodeFieldView.cell - size.width) / 2).rounded(), y: 7, width: size.width, height: size.height)
    }

    func layoutCells() {
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        for (i, cell) in cells.enumerated() {
            let f = cellFrame(i)
            cell.bounds = CGRect(origin: .zero, size: f.size)
            cell.position = f.origin
            if let t = texts[i] {
                let tf = textFrame(t)
                t.bounds = CGRect(origin: .zero, size: tf.size)
                t.position = tf.origin
            }
        }
        LoomCATransaction.commit()
    }

    private func set(_ i: Int, _ digit: Int?, animated: Bool) {
        guard i < digits.count, digits[i] != digit else { return }
        digits[i] = digit
        if let old = texts[i] {
            texts[i] = nil
            remove(old, animated: animated)
        }
        guard let digit else { return }
        let t = LoomTimeTextLayer()
        t.font = LoomCodeFieldView.font
        t.anchorPoint = .zero
        t.configure(string: "\(digit)", color: locked ? style.locked : style.text, fill: nil, scale: scale)
        let f = textFrame(t)
        t.bounds = CGRect(origin: .zero, size: f.size)
        t.position = f.origin
        cells[i].addSublayer(t)
        texts[i] = t
        if animated { appear(t, frame: f) }
    }

    private func appear(_ t: LoomTimeTextLayer, frame f: CGRect) {
        let alpha = LoomCABasicAnimation(keyPath: "opacity")
        alpha.fromValue = 0
        alpha.toValue = 1
        alpha.duration = 0.2
        alpha.timingFunction = LoomCAMediaTimingFunction(name: .easeOut)
        t.add(alpha, forKey: "opacity")
        let move = LoomCABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: CGPoint(x: f.minX, y: f.minY + 5))
        move.toValue = NSValue(point: f.origin)
        move.duration = 0.2
        move.timingFunction = LoomCAMediaTimingFunction(name: .easeOut)
        t.add(move, forKey: "position")
        let spring = LoomCASpringAnimation(keyPath: "transform")
        spring.mass = 5
        spring.stiffness = 900
        spring.damping = 88
        spring.duration = spring.settlingDuration
        spring.timingFunction = LoomCAMediaTimingFunction(name: .linear)
        spring.fromValue = LoomCATransformValue(LoomCodeFieldView.scaled(0.1, f.size, scale))
        spring.toValue = LoomCATransformValue(LoomCodeFieldView.scaled(1, f.size, scale))
        spring.isRemovedOnCompletion = true
        spring.fillMode = .forwards
        spring.speed = Float(spring.duration / 0.2)
        t.add(spring, forKey: "transform")
    }

    private func remove(_ t: LoomTimeTextLayer, animated: Bool) {
        guard animated else {
            t.removeFromSuperlayer()
            return
        }
        let from = LoomPresented.opacity(t)
        let alpha = LoomCABasicAnimation(keyPath: "opacity")
        alpha.fromValue = from
        alpha.toValue = 0
        alpha.duration = 0.2
        alpha.timingFunction = LoomCAMediaTimingFunction(name: .easeOut)
        alpha.isRemovedOnCompletion = false
        alpha.fillMode = .forwards
        alpha.delegate = LoomCodeFieldRemoval(t)
        t.add(alpha, forKey: "opacity")
        let shrink = LoomCABasicAnimation(keyPath: "transform")
        shrink.fromValue = LoomCATransformValue(LoomCodeFieldView.scaled(1, t.bounds.size, scale))
        shrink.toValue = LoomCATransformValue(LoomCodeFieldView.scaled(0.01, t.bounds.size, scale))
        shrink.duration = 0.2
        shrink.timingFunction = LoomCAMediaTimingFunction(name: .easeOut)
        shrink.isRemovedOnCompletion = false
        shrink.fillMode = .forwards
        t.add(shrink, forKey: "transform")
    }

    static func scaled(_ s: CGFloat, _ size: CGSize, _ scale: CGFloat) -> CATransform3D {
        let cx = floor(size.width / 2 * scale) / scale, cy = floor(size.height / 2 * scale) / scale
        var t = CATransform3DTranslate(CATransform3DIdentity, cx, cy, 0)
        t = CATransform3DScale(t, s, s, 1)
        return CATransform3DTranslate(t, -cx, -cy, 0)
    }

    func cell(at point: CGPoint) -> Int? {
        cells.indices.first { cellFrame($0).contains(point) }
    }

    func focus(_ index: Int) {
        guard index < cells.count else { return }
        if isFocused {
            guard focusedCell != index else { return }
            focusedCell = index
            restyle()
            announceFocus(index)
        } else {
            focusedCell = index
            if window?.makeFirstResponder(self) != true { focusedCell = nil }
        }
    }

    func type(_ digit: Int) {
        guard let i = focusedCell, i < digits.count else { return }
        set(i, digit, animated: true)
        onEdit?(code, "type")
        advance(from: i)
    }

    func delete() {
        guard let i = focusedCell, i < digits.count else { return }
        let had = digits[i] != nil
        set(i, nil, animated: true)
        if had { onEdit?(code, "delete") }
        if i > 0 { focus(i - 1) }
    }

    private func advance(from i: Int) {
        if i < digits.count - 1 {
            focus(i + 1)
        } else if let e = firstEmpty {
            focus(e)
        }
        if isComplete, i == digits.count - 1 { onSubmit?(code) }
    }

    func move(right: Bool, wrap: Bool) {
        let count = cells.count
        guard count > 0 else { return }
        let current = focusedCell ?? 0
        if right {
            focus(current + 1 < count ? current + 1 : 0)
            if isComplete, current == count - 1 { onSubmit?(code) }
        } else {
            focus(current > 0 ? current - 1 : count - 1)
        }
    }

    func invoke() {
        guard !locked else { return }
        if isComplete {
            onSubmit?(code)
        } else {
            focusAndShakeEmpty()
        }
    }

    func focusAndShakeEmpty() {
        guard let i = firstEmpty else { return }
        focus(i)
        LoomView.addShake(to: cells[i])
    }

    func shakeWhole() {
        if let layer { LoomView.addShake(to: layer) }
    }

    func insert(_ values: [Int]) {
        guard values.count == digits.count, !locked else { return }
        for (i, v) in values.enumerated() { set(i, v, animated: true) }
        onEdit?(code, "paste")
        focus(digits.count - 1)
        onSubmit?(code)
    }

    func isCellFocused(_ index: Int) -> Bool { isFocused && focusedCell == index }

    func cellValue(_ index: Int) -> String {
        guard index < digits.count, let d = digits[index] else { return "" }
        return "\(d)"
    }

    #if os(Windows)
    var isSecret = false
    lazy var accessibleGroup = LoomFieldGroupElement(self)

    public override var acceptsFirstResponder: Bool { true }

    public override func layout() {
        super.layout()
        layoutCells()
    }

    public override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(newSize)
        layoutCells()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        restyle()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { restyle() }
    }

    public override func hitTest(_ point: CGPoint) -> LoomPlatformView? {
        guard super.hitTest(point) != nil else { return nil }
        return cell(at: convert(point, from: superview)) != nil ? self : nil
    }

    public override func mouseDownCanMoveWindow(at point: CGPoint) -> Bool { false }

    public override func mouseDown(with event: LoomInputEvent) {
        if let index = cell(at: convert(event.locationInWindow, from: nil)) { focus(index) }
    }

    public override func mouseDragged(with event: LoomInputEvent) {}

    public override func mouseUp(with event: LoomInputEvent) {}

    public override func becomeFirstResponder() -> Bool {
        startEditing()
        return super.becomeFirstResponder()
    }

    public override func resignFirstResponder() -> Bool {
        stopEditing()
        return super.resignFirstResponder()
    }

    public override func keyDown(with event: LoomInputEvent) {
        if !take(event) { super.keyDown(with: event) }
    }
    #endif
}

final class LoomCodeFieldRemoval: NSObject, LoomCAAnimationDelegate {
    private weak var layer: LoomCALayer?

    init(_ layer: LoomCALayer) {
        self.layer = layer
    }

    func animationDidStop(_ anim: LoomCAAnimation, finished flag: Bool) {
        layer?.removeFromSuperlayer()
    }
}
