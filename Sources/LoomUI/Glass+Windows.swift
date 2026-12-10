#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

extension LoomGlassTemplates {
    static let side: CGFloat = 64

    static func clone(_ key: LoomGlassKey) -> [LoomCALayer]? { nil }
}

extension LoomGlassHostView {
    static func make() -> LoomGlassHostView {
        let host = LoomGlassHostView(frame: .zero)
        host.layer?.masksToBounds = false
        host.autoresizesSubviews = false
        return host
    }
}
#endif
