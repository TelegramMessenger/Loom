#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

final class LoomVariableBlur {
    let layer = LoomCALayer()
}

extension Renderer {
    func applyVariableBlur(_ l: LoomLayer, _ e: Element) {}
}
#endif
