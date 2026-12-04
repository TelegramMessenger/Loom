import LoomPlatform
import LoomCore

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
        public var text: CGColor
        public var locked: CGColor
        public var fill: CGColor
        public var accent: CGColor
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
    private(set) var focusedCell: Int?
    private(set) var locked = false
    var cells: [CALayer] = []
    private var texts: [LoomTimeTextLayer?] = []
    var axCells: [LoomCodeCellElement] = []
    #if os(iOS)
    public var keyboardType: UIKeyboardType = .numberPad
    public var textContentType: UITextContentType! = .oneTimeCode
    var handledPresses: Set<UIPress> = []
    #endif

    init(style: Style, digitName: String) {
        self.style = style
        self.digitName = digitName
        super.init(frame: .zero)
        wantsLayer = true
        backingLayer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public var code: String { digits.compactMap { $0 }.map(String.init).joined() }
    var isComplete: Bool { !digits.isEmpty && digits.allSatisfy { $0 != nil } }
    private var isResponder: Bool { window?.firstResponder === self }
    private var firstEmpty: Int? { digits.firstIndex { $0 == nil } }
    private var scale: CGFloat { window?.backingScaleFactor ?? backingLayer?.contentsScale ?? 2 }

    func configure(count: Int, locked: Bool, code: String, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if count != digits.count {
            rebuild(count)
            layoutCells()
        }
        if locked != self.locked {
            self.locked = locked
            restyle()
        }
        if code != self.code { apply(code: code, animated: animated) }
        CATransaction.commit()
    }

    private func rebuild(_ count: Int) {
        while cells.count > count {
            cells.removeLast().removeFromSuperlayer()
            texts.removeLast()
        }
        while cells.count < count {
            let cell = CALayer()
            cell.anchorPoint = .zero
            cell.cornerRadius = 10
            if #available(macOS 10.15, *) { cell.cornerCurve = .continuous }
            cell.masksToBounds = true
            cell.borderWidth = 1
            cell.delegate = LoomActionlessDelegate.shared
            backingLayer?.addSublayer(cell)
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let focused = isResponder && !locked ? focusedCell : nil
        for (i, cell) in cells.enumerated() {
            cell.backgroundColor = style.fill
            cell.borderColor = focused == i ? style.accent : CGColor.clear
            if let t = texts[i], let d = digits[i] {
                t.configure(string: "\(d)", color: locked ? style.locked : style.text, fill: nil, scale: scale)
            }
        }
        CATransaction.commit()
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
        CATransaction.begin()
        CATransaction.setDisableActions(true)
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
        CATransaction.commit()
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
        let alpha = CABasicAnimation(keyPath: "opacity")
        alpha.fromValue = 0
        alpha.toValue = 1
        alpha.duration = 0.2
        alpha.timingFunction = CAMediaTimingFunction(name: .easeOut)
        t.add(alpha, forKey: "opacity")
        let move = CABasicAnimation(keyPath: "position")
        move.fromValue = NSValue(point: CGPoint(x: f.minX, y: f.minY + 5))
        move.toValue = NSValue(point: f.origin)
        move.duration = 0.2
        move.timingFunction = CAMediaTimingFunction(name: .easeOut)
        t.add(move, forKey: "position")
        let spring = CASpringAnimation(keyPath: "transform")
        spring.mass = 5
        spring.stiffness = 900
        spring.damping = 88
        spring.duration = spring.settlingDuration
        spring.timingFunction = CAMediaTimingFunction(name: .linear)
        spring.fromValue = NSValue(caTransform3D: LoomCodeFieldView.scaled(0.1, f.size, scale))
        spring.toValue = NSValue(caTransform3D: LoomCodeFieldView.scaled(1, f.size, scale))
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
        let from = t.presentation()?.opacity ?? t.opacity
        let alpha = CABasicAnimation(keyPath: "opacity")
        alpha.fromValue = from
        alpha.toValue = 0
        alpha.duration = 0.2
        alpha.timingFunction = CAMediaTimingFunction(name: .easeOut)
        alpha.isRemovedOnCompletion = false
        alpha.fillMode = .forwards
        alpha.delegate = LoomCodeFieldRemoval(t)
        t.add(alpha, forKey: "opacity")
        let shrink = CABasicAnimation(keyPath: "transform")
        shrink.fromValue = NSValue(caTransform3D: LoomCodeFieldView.scaled(1, t.bounds.size, scale))
        shrink.toValue = NSValue(caTransform3D: LoomCodeFieldView.scaled(0.01, t.bounds.size, scale))
        shrink.duration = 0.2
        shrink.timingFunction = CAMediaTimingFunction(name: .easeOut)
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
        if isResponder {
            guard focusedCell != index else { return }
            focusedCell = index
            restyle()
            announceFocus(index)
        } else {
            focusedCell = index
            if window?.makeFirstResponder(self) != true { focusedCell = nil }
        }
    }

    func becomeFocused(_ become: () -> Bool) -> Bool {
        if focusedCell == nil { focusedCell = firstEmpty ?? max(0, digits.count - 1) }
        defer { restyle() }
        return become()
    }

    func resignFocused(_ resign: () -> Bool) -> Bool {
        focusedCell = nil
        defer { restyle() }
        return resign()
    }

    func rejectInput() {
        if let i = focusedCell, i < cells.count { LoomView.addShake(to: cells[i]) }
        LoomSound.beep()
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
        if let layer = backingLayer { LoomView.addShake(to: layer) }
    }

    static func digit(_ character: Character) -> Int? {
        guard character.unicodeScalars.count == 1, character.unicodeScalars.first?.properties.numericType == .decimal else { return nil }
        return character.wholeNumberValue
    }

    func insertPasted(_ texts: [String]) {
        for text in texts {
            let digits = text.compactMap(LoomCodeFieldView.digit)
            guard !digits.isEmpty else { continue }
            insert(digits)
            return
        }
    }

    func insert(_ values: [Int]) {
        guard values.count == digits.count, !locked else { return }
        for (i, v) in values.enumerated() { set(i, v, animated: true) }
        onEdit?(code, "paste")
        focus(digits.count - 1)
        onSubmit?(code)
    }

    func isCellFocused(_ index: Int) -> Bool { isResponder && focusedCell == index }

    func cellValue(_ index: Int) -> String {
        guard index < digits.count, let d = digits[index] else { return "" }
        return "\(d)"
    }
}

final class LoomCodeFieldRemoval: NSObject, CAAnimationDelegate {
    private weak var layer: CALayer?

    init(_ layer: CALayer) {
        self.layer = layer
    }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
        layer?.removeFromSuperlayer()
    }
}
