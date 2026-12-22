import AppKit
import LoomCore

public final class LoomSearchField: NSObject, NSTextViewDelegate {
    public enum State: Equatable {
        case none
        case focus
    }

    public struct Style {
        public var background: CGColor
        public var searchImage: CGImage
        public var clearImage: CGImage
        public var placeholder: String
        public var textColor: NSColor
        public var placeholderColor: NSColor
        public var font: NSFont
        public var cornerRadius: CGFloat
        public var imageScale: CGFloat

        public init(background: CGColor, searchImage: CGImage, clearImage: CGImage, placeholder: String, textColor: NSColor, placeholderColor: NSColor, font: NSFont = .systemFont(ofSize: 13), cornerRadius: CGFloat = 15, imageScale: CGFloat = 2) {
            self.background = background
            self.searchImage = searchImage
            self.clearImage = clearImage
            self.placeholder = placeholder
            self.textColor = textColor
            self.placeholderColor = placeholderColor
            self.font = font
            self.cornerRadius = cornerRadius
            self.imageScale = imageScale
        }
    }

    public struct Snapshot: Equatable {
        public var state: State
        public var query: String
        public var responder: Bool

        public init(state: State, query: String, responder: Bool) {
            self.state = state
            self.query = query
            self.responder = responder
        }
    }

    public private(set) var state: State = .none
    public var onState: ((State, String?, Bool) -> Void)?
    public var onText: ((String) -> Void)?
    public var onResponder: ((Bool) -> Void)?
    public var onSnapshot: ((Snapshot) -> Void)?
    public var onScroll: ((NSEvent) -> Void)?
    public var onCommand: ((Selector) -> Bool)?
    public var onCancel: (() -> Void)?
    private var selectionAnchor: Int?
    public var onWindowDeparture: (() -> Void)?
    public private(set) var snapshot = Snapshot(state: .none, query: "", responder: false)

    public var isLoading = false {
        didSet { if isLoading != oldValue { updateLoading() } }
    }

    public private(set) var isResponder = false
    public var isLeftOriented = false {
        didSet { if isLeftOriented != oldValue { layoutParts(animated: false) } }
    }

    public var style: Style {
        didSet { applyStyle() }
    }

    public var query: String { input?.string ?? "" }
    public var textInput: NSTextView { makeInput() }
    public var isEmpty: Bool { query.isEmpty && !hasTokens }
    public var hasTokens = false

    private let editorOnly: Bool
    private weak var loomPresentation: LoomView?
    private var loomImages: LoomSearchImages?
    private var loomEditor: LoomSearchEditorControl?
    private var loomFacts: Value = .null
    private var loomStateChanging = false
    private var loomEditorPolicy: LoomRuntime?

    public let layer = CALayer()
    public private(set) weak var host: NSView?
    private var installed = false

    public var frame: NSRect {
        didSet {
            guard frame != oldValue else { return }
            if frame.size != oldValue.size { layoutParts(animated: false) } else { placeParts() }
        }
    }

    public var bounds: NSRect { NSRect(origin: .zero, size: frame.size) }
    public var window: NSWindow? { loomPresentation?.window ?? host?.window ?? scroll?.window }

    public func installEditorPolicy(_ document: Document) {
        guard editorOnly else { return }
        loomEditorPolicy = LoomRuntime(document: document, trust: .app)
    }

    public func makeLoomPresentation(document: Document) -> LoomView {
        precondition(editorOnly)
        if let loomPresentation { return loomPresentation }
        let assets = LoomSearchImages()
        let presentation = LoomView(document: document, initialState: ["width": .double(frame.width), "height": .double(frame.height)], frame: frame,
                                    images: assets, trust: .app, rendersInitially: false)
        loomPresentation = presentation
        loomImages = assets
        presentation.backgroundToken = "clear"
        presentation.acceptsFocus = false
        presentation.usesAppKitAccessibility = true
        presentation.pointerTrackingRects = []
        presentation.onHostPrimaryPointer = { [weak presentation] event, point in
            guard let presentation else { return false }
            if event.type == .leftMouseDown {
                _ = presentation.handle("searchPointerDown", [.double(point.x), .double(point.y)])
            } else if event.type == .leftMouseUp {
                _ = presentation.handle("searchPointerUp", [.double(point.x), .double(point.y)])
            }
            return true
        }
        presentation.onHostScrollWheel = { [weak self] event in
            guard let onScroll = self?.onScroll else { return false }
            onScroll(event)
            return true
        }
        clearElement.setAccessibilityParent(presentation)
        _ = makeInput()
        if let scroll {
            scroll.removeFromSuperview()
            scroll.isHidden = false
            loomEditor = LoomSearchEditorControl(view: scroll) { [weak self] size in
                self?.sizeEditor(for: size)
            }
        }
        presentation.media = { [weak self] element, _ in
            element.style.image == "search.editor" ? self?.loomEditor : nil
        }
        presentation.onWindowWillChange = { [weak self] next in
            guard let self else { return }
            if let window, window !== next { onWindowDeparture?() }
            if next == nil, !routeLoomEditor(.windowDetached), isEmpty { change(state: .none, animated: false) }
        }
        presentation.onWindowChange = { [weak self] _ in self?.applyStyle() }
        presentation.hostHitTest = { [weak self, weak presentation] point, fallback in
            let hit = fallback()
            guard let self, let presentation, let hit else { return hit }
            if !showsText, let scroll, hit === scroll || hit.isDescendant(of: scroll) {
                return presentation.bounds.contains(presentation.convert(point, from: presentation.superview)) ? presentation : nil
            }
            return hit
        }
        presentation.hostAccessibilityChildren = { [weak self, weak presentation] defaults in
            guard let self, let presentation else { return defaults() }
            if !showsText {
                accessibilityField.setAccessibilityParent(presentation)
                return [accessibilityField]
            }
            let children = defaults() ?? []
            guard clearAccessibilityLabel != nil, loomClearFrame(in: presentation) != nil else { return children }
            return children + [clearElement]
        }
        presentation.onEmit = { [weak self] event, _ in
            guard let self else { return }
            if event == "searchClear" {
                requestCancel()
            } else if event == "searchFocus", !routeLoomEditor(.pointer) {
                if state != .focus {
                    change(state: .focus, animated: true)
                } else if !isResponder {
                    window?.makeFirstResponder(makeInput())
                }
            }
        }
        applyStyle()
        presentation.updateNow()
        return presentation
    }

    private enum LoomEditorEvent: String {
        case pointer
        case accessibility
        case became
        case resigned
        case editingBegan
        case editingEnded
        case windowDetached
        case cancel
    }

    private func routeLoomEditor(_ event: LoomEditorEvent) -> Bool {
        guard let policy = loomEditorPolicy else { return false }
        if policy.handle("searchEditorEvent", [.string(event.rawValue), .bool(state == .focus), .bool(!query.isEmpty),
                                               .bool(hasTokens), .bool(isResponder)]),
           case let .record(action)? = policy.value(of: "editorAction") {
            let animated = action["animated"] == .bool(true)
            switch action["name"]?.asString {
            case "activate": change(state: .focus, animated: animated)
            case "refocus": window?.makeFirstResponder(makeInput())
            case "dismiss": change(state: .none, animated: animated)
            case "clear": setString("")
            default: break
            }
        }
        return true
    }

    private func publishLoomChrome(animated: Bool) {
        guard let loomPresentation else { return }
        let value: Value = .record([
            "focused": .bool(state == .focus), "leftOriented": .bool(isLeftOriented),
            "hasText": .bool(!query.isEmpty), "hasTokens": .bool(hasTokens),
            "loading": .bool(isLoading), "clearHidden": .bool(isClearHidden),
            "tokensWidth": .double(tokensWidth), "inset": .double(inset), "leftInset": .double(leftInset),
            "placeholder": .string(loomImages?.placeholder ?? ""),
            "placeholderW": .double(placeholderSize.width), "placeholderH": .double(placeholderSize.height),
            "icon": .string(loomImages?.search ?? ""), "iconW": .double(CGFloat(style.searchImage.width) / max(1, style.imageScale)),
            "iconH": .double(CGFloat(style.searchImage.height) / max(1, style.imageScale)),
            "clear": .string(loomImages?.clear ?? ""), "clearW": .double(clearSize.width), "clearH": .double(clearSize.height),
            "background": .string(LoomSearchImages.color(style.background)), "radius": .double(style.cornerRadius),
            "spinnerColor": .string(LoomSearchImages.color(style.textColor.usingColorSpace(.sRGB)?.cgColor ?? style.textColor.cgColor)),
        ])
        guard value != loomFacts else { return }
        loomFacts = value
        input?.isHidden = !showsText
        _ = loomPresentation.handle("searchChrome", [value, .bool(animated)])
    }

    private func loomClearFrame(in view: LoomView) -> CGRect? {
        guard let element = view.element(id: "search-clear"), !element.style.hidden else { return nil }
        let frame = view.rect(of: element)
        return frame.isEmpty ? nil : frame
    }

    public var tokensWidth: CGFloat = 0 {
        didSet { if tokensWidth != oldValue { layoutParts(animated: false) } }
    }

    public var isClearHidden = false {
        didSet { if isClearHidden != oldValue { updateLoading() } }
    }

    public var clearAccessibilityLabel: String?

    public var bareInsets: NSEdgeInsets? {
        didSet {
            guard bareInsets?.left != oldValue?.left || bareInsets?.right != oldValue?.right || (bareInsets == nil) != (oldValue == nil) else { return }
            if (bareInsets == nil) != (oldValue == nil) { applyStyle() } else { layoutParts(animated: false) }
        }
    }

    var isBare: Bool { bareInsets != nil }
    private lazy var clearElement = LoomSearchClearElement(field: self)

    let inset: CGFloat = 10
    let leftInset: CGFloat = 10
    let iconSize = NSSize(width: 20, height: 20)

    lazy var holder = CALayer()
    lazy var icon = CALayer()
    lazy var placeholder = CALayer()
    lazy var clear = CALayer()
    lazy var spinner = CALayer()
    let spinnerSize = NSSize(width: 18, height: 18)
    private(set) var scroll: NSClipView?
    private(set) var input: NSTextView?
    private let editor = LoomSingleLineEditor()
    private var placeholderSize = NSSize.zero
    private var clearSize = NSSize.zero
    private var lock = false
    private var becoming = false
    private var pressedClear: Bool?
    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            input?.isEditable = isEnabled
            input?.isSelectable = isEnabled
            if !isEnabled {
                pressedClear = nil
                if let input, window?.firstResponder === input { window?.makeFirstResponder(nil) }
            }
        }
    }

    public convenience init(frame: NSRect, style: Style) {
        self.init(frame: frame, style: style, editorOnly: false)
    }

    public init(frame: NSRect, style: Style, editorOnly: Bool) {
        self.style = style
        self.editorOnly = editorOnly
        self.frame = frame
        super.init()
        guard !editorOnly else { return }
        layer.actions = LoomSearchField.layerActions
        layer.anchorPoint = .zero
        layer.bounds = bounds
        layer.masksToBounds = true
        layer.edgeAntialiasingMask = []
        layer.loomContinuousCorners = true
        for l in [holder, icon, placeholder, clear, spinner] {
            l.actions = LoomSearchField.noActions
            l.anchorPoint = .zero
            l.edgeAntialiasingMask = []
            l.masksToBounds = true
        }
        holder.addSublayer(placeholder)
        holder.addSublayer(icon)
        layer.addSublayer(holder)
        layer.addSublayer(clear)
        layer.addSublayer(spinner)
        spinner.isHidden = true
        clear.isHidden = true
        clear.opacity = 0
        applyStyle()
    }

    static let noActions: [String: CAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "contents": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()]
    static let layerActions: [String: CAAction] = noActions.merging(["cornerRadius": NSNull(), "borderWidth": NSNull(), "borderColor": NSNull(), "sublayers": NSNull(), "onOrderIn": NSNull(), "onOrderOut": NSNull()]) { $1 }

    public lazy var slot: LoomLayerSlot = {
        let slot = LoomLayerSlot(interactive: true)
        slot.view.frame = frame
        frame.origin = .zero
        slot.view.layerContentsRedrawPolicy = .never
        slot.onResize = { [weak self] size in self?.frame.size = size }
        slot.bindSearch(self)
        install(in: slot.view)
        return slot
    }()

    public func install(in view: NSView) {
        precondition(!editorOnly)
        host = view
        installed = true
        view.wantsLayer = true
        view.layer?.addSublayer(layer)
        clearElement.setAccessibilityParent(view)
        _ = makeInput()
        placeParts()
    }

    func attach(to superlayer: CALayer, in view: NSView) {
        guard host !== view || installed || layer.superlayer !== superlayer || superlayer.sublayers?.last !== layer else { return }
        host = view
        installed = false
        if layer.superlayer !== superlayer || superlayer.sublayers?.last !== layer { superlayer.addSublayer(layer) }
        placeParts()
    }

    public func detach() {
        layer.removeFromSuperlayer()
        if installed { scroll?.removeFromSuperview() }
        host = nil
    }

    public func backingPropertiesChanged() {
        applyStyle()
    }

    private func placeParts() {
        guard !editorOnly else { return }
        let origin = installed ? frame.origin : .zero
        if layer.position != origin {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.position = origin
            CATransaction.commit()
        }
        layoutInput()
    }

    public func hostRect(_ rect: NSRect) -> NSRect {
        rect.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    var scale: CGFloat { window?.loomRasterScale ?? NSScreen.main?.backingScaleFactor ?? 2 }

    private func applyStyle() {
        if editorOnly && loomPresentation == nil { return }
        let image = LoomSearchField.placeholderImage(style.placeholder, font: style.font, color: style.placeholderColor, scale: scale)
        if let loomImages {
            placeholderSize = image.size
            let imageScale = max(1, style.imageScale)
            clearSize = NSSize(width: CGFloat(style.clearImage.width) / imageScale, height: CGFloat(style.clearImage.height) / imageScale)
            loomImages.update(search: style.searchImage, clear: style.clearImage, placeholder: image.image)
            input?.textColor = style.textColor
            input?.insertionPointColor = style.textColor
            input?.setAccessibilityLabel(style.placeholder)
            input?.setAccessibilityPlaceholderValue(style.placeholder)
            publishLoomChrome(animated: false)
            return
        }
        layer.backgroundColor = isBare ? nil : style.background
        layer.cornerRadius = isBare ? 0 : style.cornerRadius
        placeholderSize = image.size
        placeholder.contents = isBare ? nil : image.image
        placeholder.contentsScale = scale
        icon.contents = isBare ? nil : style.searchImage
        icon.contentsScale = scale
        clear.contents = isBare ? nil : style.clearImage
        clear.contentsScale = scale
        let imageScale = max(1, style.imageScale)
        clearSize = NSSize(width: CGFloat(style.clearImage.width) / imageScale, height: CGFloat(style.clearImage.height) / imageScale)
        input?.textColor = style.textColor
        input?.insertionPointColor = style.textColor
        input?.setAccessibilityLabel(style.placeholder)
        input?.setAccessibilityPlaceholderValue(style.placeholder)
        spinnerKey = nil
        updateLoading()
        layoutParts(animated: false)
    }

    private var spinnerKey: SpinnerLayer.SpinnerKey?

    var spinnerFrame: NSRect {
        NSRect(x: bounds.width - inset - spinnerSize.width + 2, y: ((bounds.height - spinnerSize.height) / 2).rounded(), width: spinnerSize.width, height: spinnerSize.height)
    }

    var showsSpinner: Bool { isLoading && state == .focus && !isBare }

    private func updateLoading() {
        if editorOnly {
            if !loomStateChanging { publishLoomChrome(animated: false) }
            return
        }
        let loading = showsSpinner
        spinner.isHidden = !loading
        clear.isHidden = !showsText || loading || isClearHidden
        guard loading else {
            spinner.removeAnimation(forKey: "spin")
            spinner.contents = nil
            spinnerKey = nil
            return
        }
        let color = style.textColor.usingColorSpace(.sRGB)?.cgColor ?? style.textColor.cgColor
        let key = SpinnerLayer.SpinnerKey(color: ImageLayer.colorKey(color), width: spinnerSize.width, height: spinnerSize.height, scale: scale)
        if key == spinnerKey, spinner.animation(forKey: "spin") != nil { return }
        spinnerKey = key
        spinner.contentsScale = scale
        guard let frames = SpinnerLayer.frames(key, color: color) else { return }
        spinner.contents = frames[0]
        let a = CAKeyframeAnimation(keyPath: "contents")
        a.values = frames
        a.calculationMode = .discrete
        a.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        a.duration = SpinnerLayer.step * Double(frames.count)
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        if #available(macOS 12.0, *) {
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 25, maximum: 25, preferred: 25)
        }
        spinner.add(a, forKey: "spin")
    }

    private func report() {
        let query = state == .none ? "" : self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = Snapshot(state: state, query: query, responder: isResponder)
        guard next != snapshot else { return }
        snapshot = next
        onSnapshot?(next)
    }

    static func placeholderImage(_ string: String, font: NSFont, color: NSColor, scale: CGFloat) -> (image: CGImage?, size: NSSize) {
        let line = LoomCoreTextBackend.line(string, font: font, color: color)
        let ctFont = font as CTFont
        let lineHeight = floor(CTFontGetAscent(ctFont) + CTFontGetDescent(ctFont))
        let spacing = floor(lineHeight * 0.12)
        let originY = floor(lineHeight - spacing * 2) + LoomTextBaseline.lift(font, lineHeight: lineHeight, spacing: spacing)
        let width = ceil(LoomTypesetter.lineWidth(line))
        let text = NSSize(width: width, height: ceil(lineHeight))
        let size = NSSize(width: text.width + 4, height: text.height)
        let pw = Int((size.width * scale).rounded()), ph = Int((size.height * scale).rounded())
        guard pw > 0, ph > 0, let ctx = LoomRasterSpace.context(width: pw, height: ph) else { return (nil, size) }
        ctx.translateBy(x: 0, y: CGFloat(ph))
        ctx.scaleBy(x: scale, y: -scale)
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(scale == 1)
        ctx.setShouldSmoothFonts(scale == 1)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        let x = ((size.width - text.width) / 2).rounded()
        let y = ((size.height - text.height) / 2).rounded()
        ctx.textPosition = CGPoint(x: x, y: y + originY)
        CTLineDraw(line, ctx)
        return (ctx.makeImage(), size)
    }

    var holderSize: NSSize {
        NSSize(width: placeholderSize.width + textInset, height: max(21, iconSize.height))
    }

    var textInset: CGFloat { iconSize.width + inset / 2 + tokensWidth }

    func holderFrame(_ state: State) -> NSRect {
        let size = holderSize
        let y = ((bounds.height - size.height) / 2).rounded()
        if isLeftOriented || state == .focus || !query.isEmpty {
            return NSRect(origin: NSPoint(x: leftInset, y: y), size: size)
        }
        return NSRect(origin: NSPoint(x: ((bounds.width - size.width) / 2).rounded(), y: y), size: size)
    }

    var clearFrame: NSRect { clearFrame(scale: scale) }

    func clearFrame(scale: CGFloat) -> NSRect {
        let y = ((bounds.height - clearSize.height) / 2 * scale).rounded() / scale
        return NSRect(x: bounds.width - inset - clearSize.width, y: y, width: clearSize.width, height: clearSize.height)
    }

    var inputFrame: NSRect {
        if let bareInsets {
            let y = ((bounds.height - holderSize.height) / 2).rounded()
            return NSRect(x: bareInsets.left - 2, y: y + 2, width: max(0, bounds.width - bareInsets.left - bareInsets.right + 2), height: holderSize.height)
        }
        let h = holderFrame(state)
        return NSRect(x: h.minX + textInset - 2, y: h.minY + 2, width: bounds.width - inset * 3 - clearSize.width * 2 - 5, height: h.height)
    }

    public func setSize(_ size: NSSize, animated: Bool) {
        if editorOnly {
            guard let loomPresentation, loomPresentation.frame.size != size else { return }
            _ = loomPresentation.handle("searchResize", [.bool(animated)])
            loomPresentation.setFrameSize(size)
            return
        }
        guard animated, size != frame.size else {
            frame.size = size
            return
        }
        let bounds = layer.presentation()?.bounds ?? layer.bounds
        let position = clear.presentation()?.position ?? clear.position
        frame.size = size
        for (target, keyPath, from, to) in [(layer, "bounds", NSValue(rect: bounds), NSValue(rect: layer.bounds)), (clear, "position", NSValue(point: position), NSValue(point: clear.position))] {
            let a = CABasicAnimation(keyPath: keyPath)
            a.fromValue = from
            a.toValue = to
            a.duration = 0.2
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            target.add(a, forKey: "search.resize." + keyPath)
        }
    }

    private func layoutParts(animated: Bool) {
        if editorOnly {
            if !loomStateChanging { publishLoomChrome(animated: animated) }
            return
        }
        if layer.bounds.size != frame.size { layer.bounds = bounds }
        let h = holderFrame(state)
        let iconFrame = NSRect(x: 0, y: ((h.height - iconSize.height) / 2).rounded() - 1, width: iconSize.width, height: iconSize.height)
        let imageScale = max(1, style.imageScale)
        let imageSize = NSSize(width: CGFloat(style.searchImage.width) / imageScale, height: CGFloat(style.searchImage.height) / imageScale)
        icon.frame = NSRect(x: iconFrame.minX + ((iconFrame.width - imageSize.width) / 2).rounded(), y: iconFrame.minY + ((iconFrame.height - imageSize.height) / 2).rounded(), width: imageSize.width, height: imageSize.height)
        placeholder.frame = NSRect(x: textInset, y: ((h.height - placeholderSize.height) / 2).rounded() - 1, width: placeholderSize.width, height: placeholderSize.height)
        let moves = holder.frame.minX != h.minX
        let slides = animated && moves
        let previousX = slides ? (holder.presentation()?.frame.minX ?? holder.frame.minX) : h.minX
        holder.frame = h
        clear.frame = clearFrame
        spinner.frame = spinnerFrame
        placeParts()
        if slides {
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = previousX - h.minX
            slide.toValue = 0
            slide.duration = 0.2
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            holder.add(slide, forKey: "search.slide")
            if state == .focus { input?.layer?.add(slide, forKey: "search.slide") }
        } else if moves {
            holder.removeAnimation(forKey: "search.slide")
        }
        if moves && (!animated || state == .none) {
            input?.layer?.removeAnimation(forKey: "search.slide")
        }
    }

    private func layoutInput() {
        guard let scroll else { return }
        if !editorOnly {
            let frame = hostRect(inputFrame)
            if scroll.frame != frame { scroll.frame = frame }
        }
        sizeEditor(for: scroll.frame.size)
    }

    private func sizeEditor(for size: CGSize) {
        guard let input else { return }
        let used = usedSize(input)
        let target = NSRect(x: 0, y: 0, width: max(used.width + 10, size.width), height: used.height)
        if input.frame != target { input.frame = target }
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
        let made = LoomSearchField.makeField(frame: editorOnly ? .zero : hostRect(inputFrame), font: style.font)
        made.input.textColor = style.textColor
        made.input.insertionPointColor = style.textColor
        made.input.delegate = self
        editor.onBecome = { [weak self] in
            guard let self, !self.isResponder else { return }
            self.isResponder = true
            self.onResponder?(true)
            self.becoming = true
            if !self.routeLoomEditor(.became), self.state != .focus {
                self.change(state: .focus, animated: true)
            }
            self.becoming = false
            self.report()
        }
        editor.onResign = { [weak self] in
            guard let self, self.isResponder else { return }
            self.isResponder = false
            self.onResponder?(false)
            if !self.lock, !self.routeLoomEditor(.resigned), self.isEmpty, self.state == .focus {
                self.change(state: .none, animated: true)
            }
            self.report()
        }
        made.input.setAccessibilityRole(.textField)
        made.input.setAccessibilitySubrole(.searchField)
        made.input.setAccessibilityLabel(style.placeholder)
        made.input.setAccessibilityPlaceholderValue(style.placeholder)
        made.scroll.isHidden = !editorOnly && state != .focus
        if !editorOnly {
            editor.onBackingChange = { [weak self] in self?.applyStyle() }
            editor.onWindowWillChange = { [weak self] next in self?.windowWillChange(next) }
            if installed { host?.addSubview(made.scroll) }
        }
        editor.bind(made.input)
        scroll = made.scroll
        input = made.input
        layoutInput()
        return made.input
    }

    private static func makeField(frame: NSRect, font: NSFont) -> (scroll: NSClipView, input: NSTextView) {
        let scroll = NSClipView(frame: frame)
        scroll.drawsBackground = false
        let input = LoomSingleLineEditor.make()
        input.frame = NSRect(origin: .zero, size: scroll.frame.size)
        input.wantsLayer = true
        input.font = font
        scroll.documentView = input
        return (scroll, input)
    }

    public func change(state: State, animated: Bool) {
        guard state != self.state, !lock, isEnabled || state == .none else { return }
        self.state = state
        loomStateChanging = true
        lock = true
        if state == .focus {
            let input = makeInput()
            if scroll?.isHidden == true { scroll?.isHidden = false }
            input.isHidden = false
            if !becoming { window?.makeFirstResponder(input) }
            lock = false
            if !isEnabled, isEmpty {
                change(state: .none, animated: false)
                return
            }
            if !editorOnly {
                clear.isHidden = false
                clear.opacity = 1
                if animated { fadeClear(from: 0, to: 1) }
            }
        } else {
            if let input, window?.firstResponder === input { window?.makeFirstResponder(nil) }
            if !editorOnly { scroll?.isHidden = true }
            if let input, !input.string.isEmpty { input.string = "" }
            lock = false
            if !editorOnly {
                placeholder.isHidden = false
                clear.isHidden = true
                if animated { fadeClear(from: 1, to: 0) }
                clear.opacity = 0
            }
        }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        updateLoading()
        onState?(state, state == .none ? nil : text, animated)
        report()
        loomStateChanging = false
        layoutParts(animated: animated)
    }

    private func fadeClear(from: Float, to: Float) {
        let a = CASpringAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.duration = 0.5
        a.speed = Float(0.5 / 0.3)
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.isRemovedOnCompletion = true
        clear.add(a, forKey: "opacity")
    }

    public func setString(_ string: String) {
        if string.isEmpty, input == nil { return }
        makeInput().string = string.trimmingCharacters(in: CharacterSet(charactersIn: "\n\r"))
        textDidChange(Notification(name: NSText.didChangeNotification))
    }

    public func cancel(_ animated: Bool) {
        change(state: .none, animated: animated)
    }

    fileprivate func requestCancel() {
        if let onCancel { onCancel() } else { cancelSearch() }
    }

    public func cancelSearch() {
        if routeLoomEditor(.cancel) { return }
        if query.isEmpty {
            change(state: .none, animated: true)
        } else {
            setString("")
        }
    }

    public func focus(animated: Bool = true) {
        guard isEnabled else { return }
        if state == .focus { cancelSearch() } else { change(state: .focus, animated: animated) }
    }

    public func textView(_ textView: NSTextView, shouldChangeTextIn affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if let policy = loomEditorPolicy {
            let insertsAtStart = affectedCharRange.location == 0 && affectedCharRange.length == 0
            let hasOnlyWhitespace = replacementString.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? false
            let empty = textView.textStorage.map { $0.length == 0 } ?? textView.string.isEmpty
            guard policy.handle("searchValidateReplacement", [.bool(insertsAtStart), .bool(hasOnlyWhitespace), .bool(replacementString == "\n"), .bool(empty)]),
                  case let .bool(allowed)? = policy.value(of: "allowsReplacement") else { return false }
            return allowed
        }
        if let r = replacementString, r.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, affectedCharRange.location == 0, affectedCharRange.length == 0, textView.string.isEmpty {
            return false
        }
        return replacementString != "\n"
    }

    public func textDidChange(_ notification: Notification) {
        guard let input else { return }
        selectionAnchor = nil
        LoomSingleLineEditor.normalize(input)
        if !input.hasMarkedText(), let storage = input.textStorage {
            LoomWritingDirection.alignParagraphs(storage, around: NSRange(location: 0, length: storage.length))
        }
        let trimmed = input.string.trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
        if trimmed != input.string {
            setString(trimmed)
            return
        }
        onText?(trimmed.trimmingCharacters(in: .whitespacesAndNewlines))
        report()
        showTypedText()
    }

    private func showTypedText() {
        guard let input else { return }
        if editorOnly {
            layoutInput()
            if !loomStateChanging { publishLoomChrome(animated: false) }
            return
        }
        let hidden = !input.string.isEmpty
        if placeholder.isHidden != hidden { placeholder.isHidden = hidden }
        if state == .none {
            showUnfocusedText()
        } else {
            layoutInput()
        }
    }

    private var showsText: Bool { state == .focus || !query.isEmpty }

    private func showUnfocusedText() {
        let shown = !isEmpty
        if scroll?.isHidden != !shown { scroll?.isHidden = !shown }
        clear.opacity = shown ? 1 : 0
        updateLoading()
        layoutParts(animated: false)
    }

    public func textViewDidChangeSelection(_ notification: Notification) {
        selectionAnchor = nil
        if input?.hasMarkedText() == true { showTypedText() }
    }

    private func moveVisually(_ input: NSTextView, command: Selector) -> Bool {
        let right = command == #selector(NSResponder.moveRight(_:)) || command == #selector(NSResponder.moveRightAndModifySelection(_:))
        guard right || command == #selector(NSResponder.moveLeft(_:)) || command == #selector(NSResponder.moveLeftAndModifySelection(_:)),
              !input.hasMarkedText(), input.selectedRanges.count == 1, let storage = input.textStorage else { return false }
        let full = NSRange(location: 0, length: storage.length)
        guard let line = LoomTextKitEditor.bidiLine(storage, range: full, full: full) else { return false }
        let extending = command == #selector(NSResponder.moveLeftAndModifySelection(_:)) || command == #selector(NSResponder.moveRightAndModifySelection(_:))
        let selection = input.selectedRange()
        let forward = right != line.rightToLeftBase
        let anchor = selectionAnchor ?? (forward ? selection.location : NSMaxRange(selection))
        let head = anchor == selection.location ? NSMaxRange(selection) : selection.location
        let target: Int
        if !extending, selection.length > 0 {
            target = forward ? NSMaxRange(selection) : selection.location
        } else {
            target = line.neighbor(of: head, right: right, text: storage.string as NSString) ?? head
        }
        input.setSelectedRange(NSRange(location: extending ? min(anchor, target) : target, length: extending ? abs(target - anchor) : 0))
        selectionAnchor = extending ? anchor : nil
        input.scrollRangeToVisible(NSRange(location: target, length: 0))
        return true
    }

    public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard isEnabled else { return true }
        if let onCommand, onCommand(commandSelector) {
            return true
        }
        if #available(macOS 27.0, *), moveVisually(textView, command: commandSelector) { return true }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            setString("")
            focus()
            return true
        }
        return false
    }

    public func textDidBeginEditing(_ notification: Notification) {
        if !routeLoomEditor(.editingBegan) { change(state: .focus, animated: true) }
    }

    public func textDidEndEditing(_ notification: Notification) {
        if !routeLoomEditor(.editingEnded), isEmpty { change(state: .none, animated: true) }
    }

    private func windowWillChange(_ newWindow: NSWindow?) {
        if window !== newWindow { onWindowDeparture?() }
        if newWindow == nil, isEmpty { change(state: .none, animated: false) }
    }

    public func mouseDown(at p: NSPoint) {
        guard isEnabled, !editorOnly else { return }
        pressedClear = showsText && !showsSpinner && !isClearHidden && clearZone.contains(p)
    }

    private var clearZone: NSRect {
        guard let bareInsets else { return clear.frame.insetBy(dx: -4, dy: -4) }
        return NSRect(x: bounds.width - bareInsets.right, y: 0, width: bareInsets.right, height: bounds.height)
    }

    public func mouseUp(at p: NSPoint) {
        guard let pressedClear else { return }
        self.pressedClear = nil
        guard bounds.contains(p) else { return }
        if showsSpinner, spinner.frame.contains(p) {
            requestCancel()
        } else if pressedClear, clearZone.contains(p) {
            requestCancel()
        } else if state != .focus {
            change(state: .focus, animated: true)
        } else if !isResponder {
            window?.makeFirstResponder(makeInput())
        }
    }

    public var accessibilityShowsField: Bool { editorOnly ? !showsText : scroll?.isHidden != false }

    public func accessibilityPress() -> Bool {
        guard isEnabled else { return false }
        if !routeLoomEditor(.accessibility) { change(state: .focus, animated: true) }
        return true
    }

    public func accessibilityFocusChanged(_ focused: Bool) {
        if focused, accessibilityShowsField { _ = accessibilityPress() }
    }

    public func accessibilitySetValue(_ value: Any?) {
        guard isEnabled else { return }
        if accessibilityShowsField { _ = accessibilityPress() }
        makeInput().setAccessibilityValue((value as? NSAttributedString)?.string ?? (value as? String) ?? "")
    }

    var showsClearForAccessibility: Bool {
        isEnabled && !editorOnly && clearAccessibilityLabel != nil && (!clear.isHidden || showsSpinner)
    }

    public func accessibilityClearChildren(parent: Any) -> [Any] {
        guard showsClearForAccessibility else { return [] }
        if (clearElement.accessibilityParent() as AnyObject?) !== (parent as AnyObject) { clearElement.setAccessibilityParent(parent) }
        return [clearElement]
    }

    lazy var accessibilityField = LoomSearchAccessibility(field: self)

    func accessibilityChildren(parent: Any) -> [Any] {
        if !isEnabled || accessibilityShowsField {
            if (accessibilityField.accessibilityParent() as AnyObject?) !== (parent as AnyObject) { accessibilityField.setAccessibilityParent(parent) }
            return [accessibilityField]
        }
        return (scroll.map { [$0] } ?? []) + accessibilityClearChildren(parent: parent)
    }

    var clearScreenFrame: NSRect {
        guard let window else { return .zero }
        if editorOnly {
            guard let loomPresentation, let frame = loomClearFrame(in: loomPresentation) else { return .zero }
            return window.convertToScreen(loomPresentation.convert(frame, to: nil))
        }
        guard let host else { return .zero }
        return window.convertToScreen(host.convert(hostRect(showsSpinner ? spinner.frame : clear.frame), to: nil))
    }

    var screenFrame: NSRect {
        if let presentation = loomPresentation, let window {
            return window.convertToScreen(presentation.convert(presentation.bounds, to: nil))
        }
        guard let window, let host else { return .zero }
        return window.convertToScreen(host.convert(hostRect(bounds), to: nil))
    }
}

extension LoomView {
    func searchField(at p: CGPoint) -> LoomSearchField? {
        guard searchFieldControls > 0, let e = hit(runtime.root, p, { $0.kind == .searchField })?.0 else { return nil }
        return (natives[ObjectIdentifier(e)] as? LoomSearchFieldControl)?.search
    }

    public func searchField(for e: Element) -> LoomSearchField? {
        (natives[ObjectIdentifier(e)] as? LoomSearchFieldControl)?.search
    }

    func searchFieldPoint(_ field: LoomSearchField, _ p: CGPoint) -> CGPoint {
        let host = field.host.map { convert(p, to: $0) } ?? p
        return CGPoint(x: host.x - field.frame.minX, y: host.y - field.frame.minY)
    }

    func searchFieldMouseDown(_ p: CGPoint) -> Bool {
        guard let field = searchField(at: p) else { return false }
        searchFieldTracking = field
        field.mouseDown(at: searchFieldPoint(field, p))
        return true
    }

    func searchFieldMouseUp(_ p: CGPoint) -> Bool {
        guard let field = searchFieldTracking else { return false }
        searchFieldTracking = nil
        field.mouseUp(at: searchFieldPoint(field, p))
        return true
    }
}

private final class LoomSearchEditorControl: LoomNativeMotionControl {
    let view: NSView
    private weak var clip: NSClipView?
    private let resize: (CGSize) -> Void
    private static let motionKey = "loom.search.editor.slide"

    init(view: NSClipView, resize: @escaping (CGSize) -> Void) {
        self.view = view
        self.clip = view
        self.resize = resize
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        resize(element.frame.size)
    }

    func move(to frame: CGRect, curve: LoomCurve?) {
        let previousX = view.frame.minX
        view.frame = frame
        guard previousX != frame.minX, let layer = clip?.documentView?.layer else { return }
        let renderedOffset = layer.presentation()?.transform.m41 ?? 0
        layer.removeAnimation(forKey: Self.motionKey)
        guard let curve else { return }
        let offset = previousX + renderedOffset - frame.minX
        let animation = curve.animation(keyPath: "transform.translation.x", from: offset, to: 0)
        layer.add(animation, forKey: Self.motionKey)
    }
}

private final class LoomSearchImages: LoomImageSource {
    private var images: [String: CGImage] = [:]
    private var revision = 0
    private(set) var search = ""
    private(set) var clear = ""
    private(set) var placeholder = ""

    func update(search: CGImage, clear: CGImage, placeholder: CGImage?) {
        revision += 1
        self.search = "loom.search.icon.\(revision)"
        self.clear = "loom.search.clear.\(revision)"
        self.placeholder = placeholder == nil ? "" : "loom.search.placeholder.\(revision)"
        images = [self.search: search, self.clear: clear]
        images[self.placeholder] = placeholder
    }

    func handles(_ name: String) -> Bool { name.hasPrefix("loom.search.") }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        update(images[name], false)
        return nil
    }

    static func color(_ color: CGColor) -> String {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let components = color.converted(to: space, intent: .defaultIntent, options: nil)?.components,
              components.count == 4 else { return "#00000000" }
        let channels = components.map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x%02x", channels[0], channels[1], channels[2], channels[3])
    }
}

final class LoomSearchClearElement: NSAccessibilityElement {
    weak var field: LoomSearchField?

    init(field: LoomSearchField) {
        self.field = field
        super.init()
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { field?.clearAccessibilityLabel }
    override func accessibilityFrame() -> NSRect { field?.clearScreenFrame ?? .zero }
    override func isAccessibilityEnabled() -> Bool { field?.isEnabled == true }
    override func accessibilityPerformPress() -> Bool {
        guard let field, field.isEnabled else { return false }
        field.requestCancel()
        return true
    }
}

final class LoomSearchAccessibility: NSAccessibilityElement {
    weak var field: LoomSearchField?

    init(field: LoomSearchField) {
        self.field = field
        super.init()
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .textField }
    override func accessibilitySubrole() -> NSAccessibility.Subrole? { .searchField }
    override func isAccessibilityEnabled() -> Bool { field?.isEnabled == true }
    override func accessibilityValue() -> Any? { field?.query }
    override func accessibilityLabel() -> String? { field?.style.placeholder }
    override func accessibilityFrame() -> NSRect { field?.screenFrame ?? .zero }
    override func accessibilityChildren() -> [Any]? { field?.accessibilityClearChildren(parent: self) ?? [] }
    override func accessibilityPerformPress() -> Bool { field?.accessibilityPress() ?? false }

    override func setAccessibilityFocused(_ accessibilityFocused: Bool) {
        super.setAccessibilityFocused(accessibilityFocused)
        field?.accessibilityFocusChanged(accessibilityFocused)
    }

    override func setAccessibilityValue(_ accessibilityValue: Any?) {
        field?.accessibilitySetValue(accessibilityValue)
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(setAccessibilityValue(_:)) { return isAccessibilityEnabled() }
        return super.isAccessibilitySelectorAllowed(selector)
    }
}

final class LoomSingleLineEditor {
    var onBecome: (() -> Void)?
    var onResign: (() -> Void)?
    var onBackingChange: (() -> Void)?
    var onWindowWillChange: ((NSWindow?) -> Void)?
    private var attachment: NSKeyValueObservation?
    private var focus: NSKeyValueObservation?
    private var scale: NSKeyValueObservation?
    private var active = false

    func bind(_ input: NSTextView) {
        attachment = input.observe(\.window, options: [.initial, .old]) { [weak self] editor, change in
            guard let self else { return }
            if let old = change.oldValue ?? nil, old !== editor.window { onWindowWillChange?(editor.window) }
            focus = editor.window?.observe(\.firstResponder, options: [.initial]) { [weak self, weak editor] window, _ in
                self?.setActive(window.firstResponder === editor)
            }
            scale = editor.window?.observe(\.backingScaleFactor, options: [.initial]) { [weak self] _, _ in self?.onBackingChange?() }
            if editor.window == nil { setActive(false) }
        }
    }

    private func setActive(_ value: Bool) {
        guard value != active else { return }
        active = value
        if value { onBecome?() } else { onResign?() }
    }

    static func normalize(_ input: NSTextView) {
        guard !input.hasMarkedText(), input.string.contains("\n") else { return }
        let selection = input.selectedRange()
        input.string = input.string.replacingOccurrences(of: "\n", with: " ")
        input.setSelectedRange(selection)
    }

    static func make() -> NSTextView {
        let input: NSTextView
        if #available(macOS 13.0, *) {
            input = NSTextView(usingTextLayoutManager: false)
        } else {
            input = NSTextView(frame: .zero)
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
        return input
    }
}
