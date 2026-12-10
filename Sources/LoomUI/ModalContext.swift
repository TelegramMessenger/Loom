import LoomPlatform

public enum LoomModalMorphContext {
    public struct Snapshot {
        public let image: LoomCGImage
        public let screenRect: CGRect

        public init(image: LoomCGImage, screenRect: CGRect) {
            self.image = image
            self.screenRect = screenRect
        }
    }

    public static let snapshotMaxAge: CFAbsoluteTime = 0.4
    public static let ownerMaxAge: CFAbsoluteTime = 60

    public static var acceptsOwner: (LoomPlatformView) -> Bool = { _ in true }

    public private(set) static var current: (() -> LoomPlatformView?)?

    private static var pending: Snapshot?
    private static var pendingTime: CFAbsoluteTime = 0
    private static var generation = 0
    private static weak var owner: LoomPlatformView?
    private static var ownerTime: CFAbsoluteTime = 0

    public static func withSource<Result>(_ source: (() -> LoomPlatformView?)?, perform action: () throws -> Result) rethrows -> Result {
        let previous = current
        current = source
        defer { current = previous }
        return try action()
    }

    public static func register(image: LoomCGImage, screenRect: CGRect) {
        pending = Snapshot(image: image, screenRect: screenRect)
        pendingTime = CFAbsoluteTimeGetCurrent()
        generation += 1
        let registered = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + snapshotMaxAge + 0.05) {
            if generation == registered { pending = nil }
        }
    }

    public static func clear() {
        pending = nil
    }

    public static var hasSnapshot: Bool { pending != nil }

    public static func consumeSnapshot() -> Snapshot? {
        defer { pending = nil }
        guard let pending, CFAbsoluteTimeGetCurrent() - pendingTime < snapshotMaxAge, pending.screenRect.width >= 1, pending.screenRect.height >= 1 else { return nil }
        return pending
    }

    public static func registerOwner(_ view: LoomPlatformView) {
        guard acceptsOwner(view) else {
            owner = nil
            return
        }
        owner = view
        ownerTime = CFAbsoluteTimeGetCurrent()
    }

    public static func clearOwner(_ view: LoomPlatformView) {
        if owner === view { owner = nil }
    }

    public static func consumeOwner() -> LoomPlatformView? {
        defer { owner = nil }
        guard let view = owner, CFAbsoluteTimeGetCurrent() - ownerTime < ownerMaxAge, view.window != nil, view.bounds.width >= 1, view.bounds.height >= 1 else { return nil }
        return view
    }
}
