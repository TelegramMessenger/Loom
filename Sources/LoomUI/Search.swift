import Foundation
import LoomPlatform
import LoomGeometry

extension LoomSearchView {
    public enum State: Equatable {
        case none
        case focus
    }

    public struct Style {
        public var background: LoomCGColor
        public var searchImage: LoomCGImage
        public var clearImage: LoomCGImage
        public var placeholder: String
        public var textColor: LoomColor
        public var placeholderColor: LoomColor
        public var font: LoomFont
        public var cornerRadius: CGFloat
        public var imageScale: CGFloat

        public init(background: LoomCGColor, searchImage: LoomCGImage, clearImage: LoomCGImage, placeholder: String, textColor: LoomColor, placeholderColor: LoomColor, font: LoomFont = .systemFont(ofSize: 13), cornerRadius: CGFloat = 15, imageScale: CGFloat = 2) {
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

    public var query: String { input?.string ?? "" }

    public var isEmpty: Bool { query.isEmpty }

    static let noActions: [String: LoomCAAction] = ["position": NSNull(), "bounds": NSNull(), "opacity": NSNull(), "contents": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()]

    func applyStyle() {
        layer?.backgroundColor = style.background
        layer?.cornerRadius = style.cornerRadius
        let image = LoomSearchView.placeholderImage(style.placeholder, font: style.font, color: style.placeholderColor, scale: scale)
        placeholderSize = image.size
        placeholder.contents = image.image
        placeholder.contentsScale = scale
        icon.contents = style.searchImage
        icon.contentsScale = scale
        clear.contents = style.clearImage
        clear.contentsScale = scale
        let imageScale = max(1, style.imageScale)
        clearSize = CGSize(width: CGFloat(style.clearImage.width) / imageScale, height: CGFloat(style.clearImage.height) / imageScale)
        styleInput()
        spinnerKey = nil
        updateLoading()
        layoutParts(animated: false)
    }

    var spinnerFrame: CGRect {
        CGRect(x: bounds.width - inset - spinnerSize.width + 2, y: ((bounds.height - spinnerSize.height) / 2).rounded(), width: spinnerSize.width, height: spinnerSize.height)
    }

    var showsSpinner: Bool { isLoading && state == .focus }

    func updateLoading() {
        let loading = showsSpinner
        spinner.isHidden = !loading
        clear.isHidden = !showsText || loading
        guard loading else {
            spinner.removeAnimation(forKey: "spin")
            spinner.contents = nil
            spinnerKey = nil
            return
        }
        let color = spinnerColor
        let key = SpinnerLayer.SpinnerKey(color: ImageLayer.colorKey(color), width: spinnerSize.width, height: spinnerSize.height, scale: scale)
        if key == spinnerKey, spinner.animation(forKey: "spin") != nil { return }
        spinnerKey = key
        spinner.contentsScale = scale
        guard let frames = SpinnerLayer.frames(key, color: color) else { return }
        spinner.contents = frames[0]
        let a = LoomCAKeyframeAnimation(keyPath: "contents")
        a.values = frames
        a.calculationMode = .discrete
        a.keyTimes = (0...frames.count).map { NSNumber(value: Double($0) / Double(frames.count)) }
        a.duration = SpinnerLayer.step * Double(frames.count)
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        if #available(macOS 12.0, *) {
            a.preferredFrameRateRange = LoomCAFrameRateRange(minimum: 25, maximum: 25, preferred: 25)
        }
        spinner.add(a, forKey: "spin")
    }

    func report() {
        let query = state == .none ? "" : self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = Snapshot(state: state, query: query, responder: isResponder)
        guard next != snapshot else { return }
        snapshot = next
        onSnapshot?(next)
    }

    static func baseline(_ font: LoomFont) -> CGFloat {
        let lineHeight = LoomTextFont(font).lineHeight
        let spacing = floor(lineHeight * 0.12)
        return floor(lineHeight - spacing * 2)
    }

    static func placeholderImage(_ string: String, font: LoomFont, color: LoomColor, scale: CGFloat) -> (image: LoomCGImage?, size: CGSize) {
        let line = LoomTextLine(string, style: LoomTextStyle(font: font, ink: .color(color.cgColor)))
        let lineHeight = LoomTextFont(font).lineHeight
        let originY = baseline(font)
        let width = ceil(line.trimmedWidth)
        let text = CGSize(width: width, height: ceil(lineHeight))
        let size = CGSize(width: text.width + 4, height: text.height)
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
        line.draw(in: ctx)
        return (ctx.makeImage(), size)
    }

    var holderSize: CGSize {
        CGSize(width: placeholderSize.width + textInset, height: max(21, iconSize.height))
    }

    var textInset: CGFloat { iconSize.width + inset / 2 }

    func holderFrame(_ state: State) -> CGRect {
        let size = holderSize
        let y = ((bounds.height - size.height) / 2).rounded()
        if isLeftOriented || state == .focus || !isEmpty {
            return CGRect(origin: CGPoint(x: leftInset, y: y), size: size)
        }
        return CGRect(origin: CGPoint(x: ((bounds.width - size.width) / 2).rounded(), y: y), size: size)
    }

    var clearFrame: CGRect {
        CGRect(x: bounds.width - inset - clearSize.width, y: ((bounds.height - clearSize.height) / 2).rounded(), width: clearSize.width, height: clearSize.height)
    }

    var inputFrame: CGRect {
        let h = holderFrame(state)
        return CGRect(x: textInset + 8, y: h.minY + 2, width: bounds.width - inset * 3 - clearSize.width * 2 - 5, height: h.height)
    }

    func layoutParts(animated: Bool) {
        let h = holderFrame(state)
        let iconFrame = CGRect(x: 0, y: ((h.height - iconSize.height) / 2).rounded() - 1, width: iconSize.width, height: iconSize.height)
        let imageScale = max(1, style.imageScale)
        let imageSize = CGSize(width: CGFloat(style.searchImage.width) / imageScale, height: CGFloat(style.searchImage.height) / imageScale)
        icon.frame = CGRect(x: iconFrame.minX + ((iconFrame.width - imageSize.width) / 2).rounded(), y: iconFrame.minY + ((iconFrame.height - imageSize.height) / 2).rounded(), width: imageSize.width, height: imageSize.height)
        placeholder.frame = CGRect(x: textInset, y: ((h.height - placeholderSize.height) / 2).rounded() - 1, width: placeholderSize.width, height: placeholderSize.height)
        if animated, holder.frame.origin != h.origin {
            let from = LoomPresented.position(holder)
            holder.frame = h
            let a = LoomCABasicAnimation(keyPath: "position")
            a.fromValue = NSValue(point: from)
            a.toValue = NSValue(point: h.origin)
            a.duration = 0.2
            a.timingFunction = LoomCAMediaTimingFunction(name: .easeOut)
            holder.add(a, forKey: "position")
        } else {
            holder.frame = h
        }
        clear.frame = clearFrame
        spinner.frame = spinnerFrame
        layoutInput()
    }

    public func change(state: State, animated: Bool) {
        guard state != self.state, !lock else { return }
        self.state = state
        lock = true
        if state == .focus {
            let input = makeInput()
            if scroll?.isHidden == true { scroll?.isHidden = false }
            if !becoming { window?.makeFirstResponder(input) }
            lock = false
            clear.isHidden = false
            clear.opacity = 1
            if animated { fadeClear(from: 0, to: 1) }
        } else {
            if let input, window?.firstResponder === input { window?.makeFirstResponder(nil) }
            scroll?.isHidden = true
            if let input, !input.string.isEmpty { input.string = "" }
            placeholder.isHidden = false
            clear.isHidden = true
            lock = false
            if animated { fadeClear(from: 1, to: 0) }
            clear.opacity = 0
        }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        updateLoading()
        onState?(state, state == .none ? nil : text, animated)
        report()
        layoutParts(animated: animated)
    }

    private func fadeClear(from: Float, to: Float) {
        let a = LoomCASpringAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.duration = 0.5
        a.speed = Float(0.5 / 0.3)
        a.timingFunction = LoomCAMediaTimingFunction(name: .linear)
        a.isRemovedOnCompletion = true
        clear.add(a, forKey: "opacity")
    }

    public func setString(_ string: String) {
        if string.isEmpty, input == nil { return }
        makeInput().string = string
        queryChanged()
    }

    func queryChanged() {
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

    public func cancel(_ animated: Bool) {
        change(state: .none, animated: animated)
    }

    public func cancelSearch() {
        if query.isEmpty {
            change(state: .none, animated: true)
        } else {
            setString("")
        }
    }

    public func focus(animated: Bool = true) {
        if state == .focus { cancelSearch() } else { change(state: .focus, animated: animated) }
    }
}
