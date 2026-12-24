public enum LoomGlassPressAnswer {
    case glass(Element)
    case outside
    case nobody
}

public enum LoomGlassTouchPlan {
    public static func isInteractive(_ e: Element) -> Bool {
        guard case let .record(backdrop) = e.style.backdrop, backdrop["material"]?.text == "glass" else { return false }
        return backdrop["interactive"]?.isTruthy == true
    }

    public static func target(_ e: Element) -> Element? {
        var next: Element? = e
        while let x = next {
            if isInteractive(x) { return x }
            next = x.parent
        }
        return ancestorPressed(e)
    }

    public static func answer(to e: Element) -> LoomGlassPressAnswer {
        guard !e.style.disabled else { return .nobody }
        guard let glass = target(e) else { return .outside }
        return glass.style.disabled ? .nobody : .glass(glass)
    }

    public static func ancestorPressed(_ e: Element) -> Element? {
        for child in e.children {
            if isInteractive(child), case let .record(backdrop) = child.style.backdrop, backdrop["ancestorPress"]?.isTruthy == true { return child }
            if child.kind.isTransparent, let found = ancestorPressed(child) { return found }
        }
        return nil
    }
}

public struct LoomGlassStretch: Equatable {
    public var scaleX: Double
    public var scaleY: Double
    public var tx: Double
    public var ty: Double

    public init(scaleX: Double, scaleY: Double, tx: Double, ty: Double) { (self.scaleX, self.scaleY, self.tx, self.ty) = (scaleX, scaleY, tx, ty) }

    public static let identity = LoomGlassStretch(scaleX: 1, scaleY: 1, tx: 0, ty: 0)
}
