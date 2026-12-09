#if os(macOS)
import LoomPlatform

extension LoomNavigationStage {
    public override var isFlipped: Bool { true }
    public override var wantsDefaultClipping: Bool { false }
}
#endif
