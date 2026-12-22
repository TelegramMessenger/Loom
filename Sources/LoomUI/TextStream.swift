import AppKit
import LoomCore

final class TextStream {
    private static let edgeWidth: CGFloat = 26
    private static let opaque = CGColor(gray: 0, alpha: 1)
    private let cover = CALayer()
    private let solid = CALayer()
    private weak var host: CALayer?
    private var outgoing: CALayer?
    private var start: CGFloat = 0

    var visiblePrefix: CGFloat {
        solid.presentation().map { $0.bounds.width - TextLayer.outset.width } ?? start
    }

    static func supports(_ box: TextBox) -> Bool {
        box.lines.count <= 1 && box.key.host == nil && box.emojis.isEmpty
            && box.images.isEmpty && box.spoilers.isEmpty && box.quotes.isEmpty
    }

    static func sharedPrefix(_ old: TextBox, _ new: TextBox, aligned: Bool) -> Int {
        guard aligned, ![old, new].contains(where: { $0.lines.first?.containsRightToLeft == true }) else { return 0 }
        return LoomStreamedText.sharedPrefix(old.string as String, new.string as String)
    }

    static func advance(in box: TextBox, to prefix: Int, bounds: CGRect, inset: Insets, align: Align) -> CGFloat {
        guard prefix > 0, let line = box.lines.first, let origin = box.origins.first else { return -TextLayer.outset.width }
        let offset = line.caret(at: prefix).primary
        let x = TextLayer.origin(box, bounds: bounds, inset: inset, align: align).x + origin.x + offset
        return min(bounds.width, max(0, x))
    }

    static func outgoing(_ image: CGImage, in frame: CGRect, prefix: CGFloat, scale: CGFloat) -> CALayer {
        let ghost = CALayer()
        ghost.frame = frame
        ghost.contents = image
        ghost.contentsScale = scale
        ghost.contentsGravity = .center
        ghost.opacity = 0
        ghost.name = "loom.stream.outgoing"
        let suffix = CALayer()
        suffix.backgroundColor = opaque
        suffix.frame = CGRect(x: prefix, y: -TextLayer.outset.height,
                              width: frame.width + TextLayer.outset.width - prefix, height: frame.height + TextLayer.outset.height * 2)
        ghost.mask = suffix
        return ghost
    }

    func run(on host: CALayer, in parent: CALayer, outgoing: CALayer?, start: CGFloat, interrupted: Bool, completion: @escaping () -> Void) {
        self.host = host
        self.outgoing = outgoing
        self.start = start
        let left = -TextLayer.outset.width
        let top = -TextLayer.outset.height
        let height = host.bounds.height - top * 2
        let end = host.bounds.width - left + Self.edgeWidth
        let wait = interrupted ? 0.0 : 0.13
        let duration = min(0.50, max(0.22, Double(end - start) / 420))
        let curve = CAMediaTimingFunction(controlPoints: 0.3, 0.1, 0.4, 1)
        let edge = CAGradientLayer()

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.name = "loom.stream.cover"
        cover.frame = CGRect(x: left, y: top, width: end - left + Self.edgeWidth, height: height)
        solid.anchorPoint = .zero
        solid.frame = CGRect(x: 0, y: 0, width: end - left, height: height)
        solid.backgroundColor = Self.opaque
        edge.anchorPoint = .zero
        edge.frame = CGRect(x: end - left, y: 0, width: Self.edgeWidth, height: height)
        edge.colors = [Self.opaque, CGColor(gray: 0, alpha: 0)]
        edge.startPoint = CGPoint(x: 0, y: 0.5)
        edge.endPoint = CGPoint(x: 1, y: 0.5)
        cover.addSublayer(solid)
        cover.addSublayer(edge)
        host.mask = cover
        if let outgoing {
            parent.insertSublayer(outgoing, below: host)
            let leave = CABasicAnimation(keyPath: "opacity")
            leave.fromValue = 1
            leave.toValue = 0
            leave.duration = 0.12
            leave.timingFunction = CAMediaTimingFunction(name: .easeOut)
            outgoing.add(leave, forKey: "loom.stream.leave")
        }
        let begin = host.convertTime(CACurrentMediaTime() + wait, from: nil)
        let grow = CABasicAnimation(keyPath: "bounds.size.width")
        grow.fromValue = start - left
        grow.toValue = end - left
        grow.duration = duration
        grow.beginTime = begin
        grow.fillMode = .backwards
        grow.timingFunction = curve
        let slide = grow.copy() as! CABasicAnimation
        slide.keyPath = "position.x"
        if !interrupted {
            let show = CABasicAnimation(keyPath: "opacity")
            show.fromValue = 0
            show.toValue = 1
            show.duration = 0.06
            show.beginTime = begin
            show.fillMode = .backwards
            edge.add(show, forKey: "loom.stream.show")
        }
        CATransaction.setCompletionBlock { [weak self] in
            self?.finish()
            completion()
        }
        solid.add(grow, forKey: "loom.stream.grow")
        edge.add(slide, forKey: "loom.stream.slide")
        CATransaction.commit()
    }

    func finish() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if host?.mask === cover { host?.mask = nil }
        outgoing?.removeFromSuperlayer()
        outgoing = nil
        CATransaction.commit()
    }
}
