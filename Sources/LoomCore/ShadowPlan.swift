import LoomGeometry

public struct LoomShadowPlan: Equatable {
    public let color: ColorRef?
    public var radius: CGFloat
    public var opacity: Float
    public var offset: CGSize
    public let usesPath: Bool

    public init?(_ shadowStyle: Value, pathDataEmpty: @autoclosure () -> Bool) {
        guard case let .record(fields) = shadowStyle else { return nil }
        let radius = fields["radius"]?.asCoordinate ?? 6
        self.radius = radius
        color = ColorRef(fields["color"] ?? .null)
        opacity = Float(fields["opacity"]?.asCoordinate ?? 0.18)
        offset = CGSize(width: fields["x"]?.asCoordinate ?? 0, height: fields["y"]?.asCoordinate ?? radius / 3)
        usesPath = pathDataEmpty() && fields["path"] != .bool(false)
    }

    public init?(_ style: ElementStyle) {
        if let styled = LoomShadowPlan(style.shadowStyle, pathDataEmpty: style.pathData.isEmpty) {
            self = styled
            return
        }
        guard style.shadow > 0 else { return nil }
        color = .rgba(0x000000ff)
        radius = style.shadow
        opacity = 0.18
        offset = CGSize(width: 0, height: style.shadow / 3)
        usesPath = true
    }
}
