import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

public struct LoomTimeValue: Equatable {
    public var hours: Int
    public var minutes: Int
    public var seconds: Int?

    public init(hours: Int, minutes: Int, seconds: Int? = nil) {
        self.hours = hours
        self.minutes = minutes
        self.seconds = seconds
    }

    init(_ value: Value) {
        guard case let .record(r) = value else {
            self.init(hours: 0, minutes: 0)
            return
        }
        let seconds = r["seconds"] ?? .null
        self.init(hours: r["hours"]?.asInt ?? 0, minutes: r["minutes"]?.asInt ?? 0, seconds: seconds == .null ? nil : seconds.asInt)
    }

    var value: Value {
        .record(["hours": .int(hours), "minutes": .int(minutes), "seconds": seconds.map { .int($0) } ?? .null])
    }

    var fields: [Int] { [hours, minutes] + (seconds.map { [$0] } ?? []) }

    func setting(_ field: Int, _ v: Int) -> LoomTimeValue {
        var t = self
        switch field {
        case 0: t.hours = v
        case 1: t.minutes = v
        default: t.seconds = v
        }
        return t
    }
}

extension LoomView {
    public var focusesKeyField: Bool {
        guard let field = window?.firstResponder as? LoomPlatformView, field is LoomTimePickerView || field is LoomCodeFieldView else { return false }
        return field.isDescendant(of: self)
    }

    public static let keyFieldKeyCodes: [UInt16] = [48, 123, 124]

    public func keyFieldTakes(_ keyCode: UInt16) -> Bool {
        LoomView.keyFieldKeyCodes.contains(keyCode) && focusesKeyField
    }

    var timePickerNames: LoomTimePickerView.Names {
        func text(_ key: String, _ fallback: String) -> String {
            let s = runtime.environment?.localized(key) ?? key
            return s == key ? fallback : s
        }
        return LoomTimePickerView.Names(time: text("VoiceOver.Common.Time", "Time"), units: [text("VoiceOver.Common.Hours", "Hours"), text("VoiceOver.Common.Minutes", "Minutes"), text("VoiceOver.Common.Seconds", "Seconds")])
    }
}

final class LoomTimePickerControl: LoomNativeTextInput {
    let picker: LoomTimePickerView
    private let changed: (Value) -> Void
    var onSubmit: ((String) -> Void)?

    var view: LoomPlatformView { picker }
    var responder: LoomResponder? { picker }

    init(_ element: Element, theme: LoomTheme, names: LoomTimePickerView.Names, changed: @escaping (Value) -> Void) {
        self.changed = changed
        picker = LoomTimePickerView(style: LoomTimePickerControl.style(theme), names: names)
        picker.onChange = { [weak self] time in self?.changed(time.value) }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let style = LoomTimePickerControl.style(theme)
        if style != picker.style { picker.style = style }
        picker.label = element.style.accessibilityLabel
        let time = LoomTimeValue(element.style.markers)
        if time != picker.time { picker.time = time }
    }

    func shake() { shake(silent: false) }

    func shake(silent: Bool) {
        picker.wantsLayer = true
        if let layer = picker.layer { LoomView.addShake(to: layer) }
        if !silent { LoomSound.beep() }
    }

    static func style(_ theme: LoomTheme) -> LoomTimePickerView.Style {
        LoomTimePickerView.Style(text: theme.color(nil, default: "text"), separator: theme.color(nil, default: "secondary"), accent: theme.color(nil, default: "accent"), selected: theme.color(nil, default: "accentText"))
    }
}

final class LoomTimeTextLayer: LoomCALayer {
    private(set) var string = ""
    private(set) var color: LoomCGColor = .black
    private(set) var fill: LoomCGColor?
    var radius: CGFloat = 0
    var inset: CGSize = .zero
    var centered = false
    var font: LoomFont = LoomTimePickerView.font

    override init() {
        super.init()
        needsDisplayOnBoundsChange = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func action(forKey event: String) -> LoomCAAction? { nil }

    func configure(string: String, color: LoomCGColor, fill: LoomCGColor?, scale: CGFloat) {
        guard string != self.string || color != self.color || fill != self.fill || scale != contentsScale else { return }
        self.string = string
        self.color = color
        self.fill = fill
        contentsScale = scale
        setNeedsDisplay()
    }

    private struct Metrics {
        let line: LoomTextLine
        let width: CGFloat
        let size: CGSize
        let baseline: CGFloat
    }

    private var cached: (String, Metrics)?

    private func metrics() -> Metrics {
        if let (s, m) = cached, s == string { return m }
        let font = self.font
        let text = LoomTextLine(string, style: LoomTextStyle(font: font, ink: .context))
        let width = text.trimmedWidth
        let lineHeight = LoomTextFont(font).lineHeight
        let spacing = floor(lineHeight * 0.12)
        let m = Metrics(line: text, width: width, size: CGSize(width: ceil(width), height: ceil(lineHeight + spacing)), baseline: floor(lineHeight - spacing * 2))
        cached = (string, m)
        return m
    }

    func measure() -> CGSize {
        let s = metrics().size
        return CGSize(width: s.width + inset.width, height: s.height + inset.height)
    }

    override func draw(in ctx: LoomCGContext) {
        let m = metrics()
        if !contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        if let fill {
            ctx.saveGState()
            ctx.addPath(LoomCGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.clip()
            ctx.setFillColor(fill)
            ctx.fill(bounds)
            ctx.restoreGState()
        }
        let x = ((bounds.width - m.size.width) / 2).rounded()
        let y = ((bounds.height - m.size.height) / 2).rounded()
        let pen = centered ? (m.size.width - m.width) / 2 : 0
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(contentsScale == 1)
        ctx.setShouldSmoothFonts(contentsScale == 1)
        ctx.setFillColor(color)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x + pen, y: y + m.baseline)
        m.line.draw(in: ctx)
    }
}

public final class LoomTimePickerView: LoomPlatformView {
    var style: Style { didSet { redraw() } }
    let names: Names
    var label = ""
    var onChange: ((LoomTimeValue) -> Void)?

    var focusedField: Int?
    var first = false
    var fieldLayers: [LoomTimeTextLayer] = []
    private let separators = [LoomTimeTextLayer(), LoomTimeTextLayer()]
    let pad = LoomTimePickerPad()
    var axFields: [LoomTimeFieldElement] = []

    var time = LoomTimeValue(hours: 0, minutes: 0) {
        didSet {
            guard time != oldValue else { return }
            if time.fields.count != oldValue.fields.count { rebuildFields() }
            if let f = focusedField, f >= time.fields.count { focusedField = time.fields.count - 1 }
            redraw()
        }
    }

    init(style: Style, names: Names) {
        self.style = style
        self.names = names
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        addSubview(pad)
        for s in separators {
            layer?.addSublayer(s)
        }
        rebuildFields()
        redraw()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func rebuildFields() {
        let count = time.fields.count
        while fieldLayers.count > count { fieldLayers.removeLast().removeFromSuperlayer() }
        while fieldLayers.count < count {
            let l = LoomTimeTextLayer()
            l.radius = 4
            l.inset = CGSize(width: 6, height: 4)
            l.centered = true
            layer?.addSublayer(l)
            fieldLayers.append(l)
        }
        axFields = (0..<count).map { LoomTimeFieldElement(picker: self, index: $0) }
        separators[1].isHidden = count < 3
    }

    #if os(Windows)
    var isFocused = false
    #else
    private var isFocused: Bool { window?.firstResponder === self }
    #endif

    func redraw() {
        let scale = window?.backingScaleFactor ?? layer?.contentsScale ?? 2
        let focused = isFocused ? focusedField : nil
        LoomCATransaction.begin()
        LoomCATransaction.setDisableActions(true)
        for (i, l) in fieldLayers.enumerated() {
            let v = time.fields[i]
            l.configure(string: v < 10 ? "0\(v)" : "\(v)", color: focused == i ? style.selected : style.text, fill: focused == i ? style.accent : nil, scale: scale)
        }
        for s in separators {
            s.configure(string: ":", color: style.separator, fill: nil, scale: scale)
        }
        layoutFields()
        LoomCATransaction.commit()
    }

    func layoutFields() {
        pad.frame = bounds
        guard fieldLayers.count >= 2 else { return }
        let size = bounds.size
        let sep = separators[0].measure()
        let hours = fieldLayers[0].measure(), minutes = fieldLayers[1].measure()
        let minutesX = fieldLayers.count < 3 ? size.width - minutes.width - 30 : ((size.width - minutes.width) / 2).rounded()
        fieldLayers[1].frame = CGRect(x: minutesX, y: ((size.height - minutes.height) / 2).rounded(), width: minutes.width, height: minutes.height)
        separators[0].frame = CGRect(x: minutesX - sep.width - 2, y: ((size.height - sep.height) / 2).rounded(), width: sep.width, height: sep.height)
        fieldLayers[0].frame = CGRect(x: minutesX - hours.width - sep.width - 5, y: ((size.height - hours.height) / 2).rounded(), width: hours.width, height: hours.height)
        separators[1].frame = CGRect(x: minutesX + minutes.width + 3, y: ((size.height - sep.height) / 2).rounded(), width: sep.width, height: sep.height)
        if fieldLayers.count > 2 {
            let seconds = fieldLayers[2].measure()
            fieldLayers[2].frame = CGRect(x: minutesX + minutes.width + sep.width + 5, y: ((size.height - seconds.height) / 2).rounded(), width: seconds.width, height: seconds.height)
        }
    }

    func field(at point: CGPoint) -> Int? {
        fieldLayers.firstIndex { $0.frame.contains(point) }
    }

    func focus(_ index: Int) {
        guard index < fieldLayers.count else { return }
        if isFocused {
            if focusedField != index {
                focusedField = index
                first = true
                redraw()
                announceFocus(index)
            }
        } else {
            focusedField = index
            if window?.makeFirstResponder(self) != true { focusedField = nil }
        }
    }

    func type(_ digit: Int, first: Bool) {
        guard let f = focusedField, f < time.fields.count else { return }
        let current = time.fields[f]
        var value = digit
        if !first, current > 0, current < 10 {
            value = min(current * 10 + digit, f == 0 ? 23 : 59)
            move(right: true)
        }
        apply(time.setting(f, value))
    }

    func move(right: Bool) {
        let count = fieldLayers.count
        guard count > 0 else { return }
        let current = focusedField ?? 0
        let next: Int
        if right {
            next = current + 1 < count ? current + 1 : 0
        } else {
            next = current > 0 ? current - 1 : count - 1
        }
        focus(next)
    }

    func apply(_ value: LoomTimeValue) {
        time = value
        onChange?(value)
    }

    func adjust(_ index: Int, up: Bool) {
        guard index < time.fields.count else { return }
        let v = time.fields[index], max = index == 0 ? 23 : 59
        apply(time.setting(index, up ? (v >= max ? 0 : v + 1) : (v <= 0 ? max : v - 1)))
    }

    var accessibilityTimeValue: String {
        time.fields.map { $0 < 10 ? "0\($0)" : "\($0)" }.joined(separator: ":")
    }

    func isFieldFocused(_ index: Int) -> Bool { isFocused && focusedField == index }

    #if os(Windows)
    lazy var accessibleGroup = LoomFieldGroupElement(self)

    public override var acceptsFirstResponder: Bool { true }

    public override func layout() {
        super.layout()
        placeFields()
    }

    public override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(newSize)
        placeFields()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { redraw() }
    }

    public override func hitTest(_ point: CGPoint) -> LoomPlatformView? {
        guard super.hitTest(point) != nil else { return nil }
        return field(at: convert(point, from: superview)) != nil ? self : pad
    }

    public override func mouseDownCanMoveWindow(at point: CGPoint) -> Bool { false }

    public override func mouseDown(with event: LoomInputEvent) {
        if let index = field(at: convert(event.locationInWindow, from: nil)) { focus(index) }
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

extension LoomTimePickerView {
    public struct Style: Equatable {
        public var text: LoomCGColor
        public var separator: LoomCGColor
        public var accent: LoomCGColor
        public var selected: LoomCGColor
    }

    public struct Names {
        public var time: String
        public var units: [String]

        public init(time: String, units: [String]) {
            self.time = time
            self.units = units
        }
    }

    static let font = LoomFont.systemFont(ofSize: 13)
}
