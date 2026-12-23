import AppKit
import LoomCore

public final class LoomPresentationHost: NSView {
    public var followsElementFrame = false
    private(set) var loadedForeground: CALayer?
    weak var owner: LoomView?
    weak var element: Element?

    var foreground: CALayer {
        if let loadedForeground { return loadedForeground }
        let created = CALayer()
        created.zPosition = 1
        layer?.addSublayer(created)
        loadedForeground = created
        return created
    }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    public required init?(coder: NSCoder) { fatalError() }

    public override var isFlipped: Bool { true }
    public override var wantsUpdateLayer: Bool { true }
    public override func updateLayer() {}
    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let owner, let element, element.rendered else { return nil }
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        let inParent = CGPoint(x: local.x + element.frame.minX, y: local.y + element.frame.minY)
        if LoomView.foregroundHit(element, inParent) { return owner }
        if let hit = owner.resolveNativeHit(super.hitTest(point), point: point, root: self, rootHit: nil), hit !== self { return hit }
        return nil
    }
    public override func isAccessibilityElement() -> Bool { false }
}

final class LoomHostedPresentation {
    weak var element: Element?
    weak var host: LoomPresentationHost?
    weak var originalLayer: CALayer?
    var originalOffset: CGPoint = .zero

    init(element: Element, host: LoomPresentationHost) {
        self.element = element
        self.host = host
    }

    func originalFrame(in root: CALayer) -> CGRect? {
        guard let element, let originalLayer, Renderer.reaches(originalLayer, root) else { return nil }
        return originalLayer.convert(element.frame.offsetBy(dx: originalOffset.x, dy: originalOffset.y), to: root)
    }
}

extension LoomView {
    public func attachImagePlaceholder(_ layer: CALayer, to element: Element, clip options: LoomImageOptions) -> Bool {
        guard let image = element.renderObject as? ImageLayer, image.owner === element else { return false }
        image.sublayers?.first(where: { $0.name == ImageLayer.placeholderName })?.removeFromSuperlayer()
        if options.hasCorners {
            let mask = CAShapeLayer()
            mask.frame = layer.bounds
            mask.path = LoomCornerRadii(options).path(mask.bounds)
            layer.mask = mask
        }
        layer.name = ImageLayer.placeholderName
        image.addSublayer(layer)
        return true
    }

    public func setPresentationHosts(_ hosts: [(element: Element, host: LoomPresentationHost)]) {
        let previous = renderer.presentations
        var next: [ObjectIdentifier: LoomHostedPresentation] = [:]
        for (element, host) in hosts {
            host.owner = self
            host.element = element
            let id = ObjectIdentifier(element)
            if let current = previous[id], current.element === element, current.host === host {
                next[id] = current
            } else {
                next[id] = LoomHostedPresentation(element: element, host: host)
            }
        }
        let changed = previous.values.filter { value in
            guard let element = value.element else { return false }
            return next[ObjectIdentifier(element)] !== value
        } + next.values.filter { value in
            guard let element = value.element else { return false }
            return previous[ObjectIdentifier(element)] !== value
        }
        renderer.presentations = next
        guard !changed.isEmpty else { return }
        renderer.presentationRoutesChanged = true
        LoomLayer.geometryGeneration &+= 1
        for value in changed {
            value.element?.forEachDescendant { $0.touched = true }
            var current = value.element
            while let element = current {
                element.touched = true
                current = element.parent
            }
        }
        updateForReorder(animation: 0, curve: nil)
    }

    func syncPresentationHostFrames(animation: Double, curve: LoomCurve?) {
        for presentation in renderer.presentations.values {
            guard let element = presentation.element, let host = presentation.host, host.followsElementFrame, host.superview === self else { continue }
            let frame = frameInRoot(element)
            guard host.frame != frame else { continue }
            if animation > 0, let layer = host.layer {
                let curve = curve ?? LoomCurve(kind: .timing("easeOut"), duration: animation, delay: 0)
                LoomCurve.update(layer, properties: [.position, .bounds], curve: curve) { host.frame = frame }
            } else {
                host.frame = frame
            }
        }
    }

    public func layoutFrame(of element: Element) -> CGRect {
        frameInRoot(element)
    }

    public func unprojectedFrame(of element: Element) -> CGRect? {
        renderer.presentations[ObjectIdentifier(element)]?.originalFrame(in: renderer.root)
    }
}
