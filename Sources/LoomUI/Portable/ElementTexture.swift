import Foundation
import LoomCore

@_spi(LoomDesktop) public enum LoomElementTexture {
    public static func source(_ id: String, for consumer: Element?, in root: Element) -> Element? {
        LoomInputLookup.element(id: id, in: root).flatMap { permits($0, for: consumer) ? $0 : nil }
    }

    public static func pixels(_ size: CGSize, scale: CGFloat) -> (width: Int, height: Int)? {
        guard let width = Int(exactly: ceil(size.width * scale)), let height = Int(exactly: ceil(size.height * scale)),
              LoomShaderTextureSpec.valid(width, height) else { return nil }
        return (width, height)
    }

    static func permits(_ source: Element, for consumer: Element?) -> Bool {
        let around = sequence(first: source, next: \.parent)
        return around.allSatisfy { !$0.style.preventsCapture && !$0.style.hidden && $0 !== consumer } && shows(source, to: consumer)
    }

    private static func shows(_ element: Element, to consumer: Element?) -> Bool {
        element !== consumer && !element.style.preventsCapture && element.children.allSatisfy { shows($0, to: consumer) }
    }
}
