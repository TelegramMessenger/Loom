#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

final class LoomCaptureMask: LoomCALayer {
    final class Request {
        weak var element: Element?
        init(element: Element) { self.element = element }
    }

    final class Placeholder: LoomCALayer {}

    static let isAvailable = false

    static func make(_ done: @escaping (LoomCaptureMask) -> Void) {}

    static func request(on layer: LoomCALayer) -> Request? { nil }

    static func setRequest(_ request: Request?, on layer: LoomCALayer) {}
}
#endif
