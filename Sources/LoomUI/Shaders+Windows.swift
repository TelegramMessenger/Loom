#if os(Windows)
import Foundation
import LoomPlatform
import LoomCore
import LoomGeometry

public final class LoomShaders {
    static let live = 0

    public static var isAvailable: Bool { false }

    public static func compileError(_ document: Document, file: String = "screen.loom") -> (message: String, line: Int, column: Int)? { nil }

    static func contentsChanged() {}

    static func refresh() {}

    static func library(for record: LoomRecord, shaders: [LoomShaderInfo], ready: @escaping () -> Void) -> Int? { nil }
}

final class LoomShaderState {
    let source = LoomCALayer()
    var background: LoomCGColor?
    var borderWidth: CGFloat = 0
}

enum LoomLayerRedirects {
    @inline(__always)
    static func isClass(_ l: LoomCALayer, _ cls: AnyClass) -> Bool {
        ObjectIdentifier(type(of: l)) == ObjectIdentifier(cls)
    }
}

extension LoomLayer {
    var paintHost: LoomCALayer { self }

    var paintedContents: Any? { contents }

    func endShading() {}
}

extension Renderer {
    func shadedFrameInRoot(_ l: LoomCALayer, frame: CGRect) -> CGRect? { nil }

    func applyShader(_ l: LoomLayer, _ e: Element, _ style: ElementStyle) {}
}
#endif
