#if os(macOS)
import LoomPlatform
import LoomCore

extension LoomView {
    func elementCursor(at p: CGPoint) -> LoomCursor? {
        guard let (e, _) = hit(runtime.root, p, { !$0.style.cursor.isEmpty }) else { return nil }
        return LoomCursor(named: e.style.cursor)
    }
}
#endif
