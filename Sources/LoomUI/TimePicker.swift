import LoomPlatform
import LoomCore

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
        if let layer = picker.backingLayer { LoomView.addShake(to: layer) }
        if !silent { LoomSound.beep() }
    }

    static func style(_ theme: LoomTheme) -> LoomTimePickerView.Style {
        LoomTimePickerView.Style(text: theme.color(nil, default: "text"), separator: theme.color(nil, default: "secondary"), accent: theme.color(nil, default: "accent"), selected: theme.color(nil, default: "accentText"))
    }
}

extension LoomTimePickerView {
    public struct Style: Equatable {
        public var text: CGColor
        public var separator: CGColor
        public var accent: CGColor
        public var selected: CGColor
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

final class LoomTimeTextLayer: CALayer {
    private(set) var string = ""
    private(set) var color: CGColor = .black
    private(set) var fill: CGColor?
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

    override func action(forKey event: String) -> CAAction? { nil }

    func configure(string: String, color: CGColor, fill: CGColor?, scale: CGFloat) {
        guard string != self.string || color != self.color || fill != self.fill || scale != contentsScale else { return }
        self.string = string
        self.color = color
        self.fill = fill
        contentsScale = scale
        setNeedsDisplay()
    }

    private struct Metrics {
        let line: CTLine
        let width: CGFloat
        let size: CGSize
        let baseline: CGFloat
    }

    private var cached: (String, Metrics)?

    private func metrics() -> Metrics {
        if let (s, m) = cached, s == string { return m }
        let font = self.font
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line))
        let lineHeight = floor(font.ascender - font.descender)
        let spacing = floor(lineHeight * 0.12)
        let m = Metrics(line: line, width: width, size: CGSize(width: ceil(width), height: ceil(lineHeight + spacing)), baseline: floor(lineHeight - spacing * 2))
        cached = (string, m)
        return m
    }

    func measure() -> CGSize {
        let s = metrics().size
        return CGSize(width: s.width + inset.width, height: s.height + inset.height)
    }

    override func draw(in ctx: CGContext) {
        let m = metrics()
        if !contentsAreFlipped() {
            ctx.translateBy(x: 0, y: bounds.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        if let fill {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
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
        CTLineDraw(m.line, ctx)
    }
}
