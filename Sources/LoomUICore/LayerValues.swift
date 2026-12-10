public struct LoomCornerMask: OptionSet, Hashable, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let layerMinXMinYCorner = LoomCornerMask(rawValue: 1)
    public static let layerMaxXMinYCorner = LoomCornerMask(rawValue: 2)
    public static let layerMinXMaxYCorner = LoomCornerMask(rawValue: 4)
    public static let layerMaxXMaxYCorner = LoomCornerMask(rawValue: 8)
}

public struct LoomEdgeAntialiasingMask: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let layerLeftEdge = LoomEdgeAntialiasingMask(rawValue: 1)
    public static let layerRightEdge = LoomEdgeAntialiasingMask(rawValue: 2)
    public static let layerBottomEdge = LoomEdgeAntialiasingMask(rawValue: 4)
    public static let layerTopEdge = LoomEdgeAntialiasingMask(rawValue: 8)
}

public struct LoomLayerContentsGravity: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let center = LoomLayerContentsGravity(rawValue: "center")
    public static let top = LoomLayerContentsGravity(rawValue: "top")
    public static let bottom = LoomLayerContentsGravity(rawValue: "bottom")
    public static let left = LoomLayerContentsGravity(rawValue: "left")
    public static let right = LoomLayerContentsGravity(rawValue: "right")
    public static let topLeft = LoomLayerContentsGravity(rawValue: "topLeft")
    public static let topRight = LoomLayerContentsGravity(rawValue: "topRight")
    public static let bottomLeft = LoomLayerContentsGravity(rawValue: "bottomLeft")
    public static let bottomRight = LoomLayerContentsGravity(rawValue: "bottomRight")
    public static let resize = LoomLayerContentsGravity(rawValue: "resize")
    public static let resizeAspect = LoomLayerContentsGravity(rawValue: "resizeAspect")
    public static let resizeAspectFill = LoomLayerContentsGravity(rawValue: "resizeAspectFill")
}

public struct LoomLayerCornerCurve: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let circular = LoomLayerCornerCurve(rawValue: "circular")
    public static let continuous = LoomLayerCornerCurve(rawValue: "continuous")
}

public struct LoomLayerContentsFilter: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let linear = LoomLayerContentsFilter(rawValue: "linear")
    public static let nearest = LoomLayerContentsFilter(rawValue: "nearest")
    public static let trilinear = LoomLayerContentsFilter(rawValue: "trilinear")
}

public struct LoomShapeLayerLineJoin: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let miter = LoomShapeLayerLineJoin(rawValue: "miter")
    public static let round = LoomShapeLayerLineJoin(rawValue: "round")
    public static let bevel = LoomShapeLayerLineJoin(rawValue: "bevel")
}

public struct LoomShapeLayerLineCap: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let butt = LoomShapeLayerLineCap(rawValue: "butt")
    public static let round = LoomShapeLayerLineCap(rawValue: "round")
    public static let square = LoomShapeLayerLineCap(rawValue: "square")
}

public struct LoomEmitterLayerEmitterShape: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let point = LoomEmitterLayerEmitterShape(rawValue: "point")
    public static let line = LoomEmitterLayerEmitterShape(rawValue: "line")
    public static let rectangle = LoomEmitterLayerEmitterShape(rawValue: "rectangle")
    public static let cuboid = LoomEmitterLayerEmitterShape(rawValue: "cuboid")
    public static let circle = LoomEmitterLayerEmitterShape(rawValue: "circle")
    public static let sphere = LoomEmitterLayerEmitterShape(rawValue: "sphere")
}

public struct LoomEmitterLayerEmitterMode: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let points = LoomEmitterLayerEmitterMode(rawValue: "points")
    public static let outline = LoomEmitterLayerEmitterMode(rawValue: "outline")
    public static let surface = LoomEmitterLayerEmitterMode(rawValue: "surface")
    public static let volume = LoomEmitterLayerEmitterMode(rawValue: "volume")
}

public struct LoomEmitterLayerRenderMode: Hashable, RawRepresentable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let unordered = LoomEmitterLayerRenderMode(rawValue: "unordered")
    public static let oldestFirst = LoomEmitterLayerRenderMode(rawValue: "oldestFirst")
    public static let oldestLast = LoomEmitterLayerRenderMode(rawValue: "oldestLast")
    public static let backToFront = LoomEmitterLayerRenderMode(rawValue: "backToFront")
    public static let additive = LoomEmitterLayerRenderMode(rawValue: "additive")
}
